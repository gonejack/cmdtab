import AppKit
import OSLog

private let log = Logger(subsystem: "local.cmdtab.CmdTab", category: "Switching")

@MainActor
final class Switcher {
    struct Source {
        let app: NSRunningApplication
        let display: CGDirectDisplayID?
        let space: UInt64?
        let sizes: [WindowSizeHistory.Entry]

        @MainActor init(app: NSRunningApplication, point: CGPoint?) {
            self.app = app
            display = point.flatMap { Windows.display(at: $0) }
            space = display.flatMap { SpaceActivation.currentSpace(on: Windows.displayKey($0)) }
            // Capture before activation can hide the source or minimize its windows.
            sizes = point == nil ? [] : Windows.sizes(of: app)
        }
    }

    private var pending: Task<Void, Never>?
    private var visitTask: Task<Void, Never>?
    private let navigator = SpaceNavigator()
    var switchingPID: pid_t? { navigator.switchingPID }
    private var opened: [pid_t: ContinuousClock.Instant] = [:]
    private lazy var history = WindowSizeHistory()

    func cancel() {
        pending?.cancel()
        pending = nil
        cancelVisit()
    }

    private func cancelVisit() {
        visitTask?.cancel()
        visitTask = nil
    }

    func switched(from source: Source) {
        cancel()
        pending = Task {
            let destination = await Self.destination(from: source.app) {
                let app = NSWorkspace.shared.frontmostApplication
                return app?.activationPolicy == .regular ? app : nil
            }
            guard let app = destination, app != .current, current(app) else { return }
            if Option.moveToDisplay.enabled {
                history.record(source.sizes)
                if let display = source.display, let space = source.space {
                    followSystemSwitch(to: app, on: display, from: space)
                }
            }
            if Option.minimizePrevious.enabled, let windows = Windows.list(source.app), current(app) {
                Windows.minimize(windows, all: Option.restoreAll.enabled)
            }
            await reveal(app, on: source.display)
        }
    }

    /// Activation can precede Command-up or arrive several frames later. Never follow a
    /// second focus change into an unrelated app while waiting for the first one to settle.
    static func destination<App: Equatable>(from source: App, front: () -> App?) async -> App? {
        for _ in 0..<10 {
            guard await delay(65) else { return nil }
            guard let app = front(), app != source else { continue }
            guard await delay(55), app == front() else { return nil }
            return app
        }
        return nil
    }

    func revealCurrent(_ app: NSRunningApplication) {
        cancel()
        pending = Task { await reveal(app) }
    }

    func select(_ choice: WindowChoice, in app: NSRunningApplication) {
        cancel()
        switch choice {
        case .window(let window, _):
            window.raise()
        case .space(let target, _):
            visit(target.window, in: app)
        }
    }

    // On a native Space change WindowServer may restore the previous process
    // before that process gets a chance to order its windows to the front.
    // Keep this short watch independent of synchronous AX work on the main loop.
    private func followSystemSwitch(to app: NSRunningApplication, on display: CGDirectDisplayID,
                                    from origin: UInt64) {
        let key = Windows.displayKey(display)
        let bounds = CGDisplayBounds(display)
        let pid = app.processIdentifier
        visitTask = Task.detached(priority: .userInitiated) { [weak self] in
            let landing = await Self.nativeLanding(from: origin, current: {
                SpaceActivation.currentSpace(on: key)
            }, select: { space in
                guard let visible = Windows.visible(),
                      let target = Self.nativeTarget(for: pid, on: bounds, visible: visible,
                          active: (SpaceActivation.foregroundPID() ?? pid) == pid),
                      let route = SpaceActivation.route(to: target), route.display == key,
                      route.current == space, route.target == space else { return nil }
                return target
            })
            guard let target = landing, !Task.isCancelled else { return }
            let sent = SpaceActivation.makeKey(target)
            log.info("Reasserting window \(target.id) at native Space change, sent=\(sent)")
            await self?.finishFocus(target, sent: sent)
        }
    }

    nonisolated static func nativeTarget(for pid: pid_t, on display: CGRect, visible: [VisibleWindow],
                                         active: Bool) -> VisibleWindow? {
        guard let selected = visible.first(where: { $0.pid == pid && $0.isVisible(on: display) }),
              !active || selected.isCovered(in: visible) else { return nil }
        return selected
    }

    // Do not wait for the animation flag to clear. The foreground handoff
    // can precede that flag, or lag the Space ID by a frame.
    nonisolated(nonsending) static func nativeLanding(from origin: UInt64, to expected: UInt64? = nil,
                                                     current: () -> UInt64?,
                                                     entering: () async -> Bool = { false },
                                                     select: (UInt64) -> VisibleWindow?) async -> VisibleWindow? {
        let deadline = ContinuousClock.now + .milliseconds(680)
        var landing: UInt64?
        var staged = false
        // Watch closely through the first few frames. Keep two slower checks
        // for late surfaces or a delayed foreground change after the slide.
        var retries = [6, 6, 6, 6, 6, 6, 6, 50, 100].makeIterator()
        while !Task.isCancelled && .now < deadline {
            var interval = 6
            if let space = current() {
                if let landing, landing != space { return nil }
                if expected != nil, space == origin, !staged {
                    staged = await entering()
                }
                if space != origin && (expected == nil || expected == space) {
                    landing = space
                    if let target = select(space) { return target }
                    guard let next = retries.next() else { return nil }
                    interval = next
                }
            }
            do { try await Task.sleep(for: .milliseconds(interval)) } catch { return nil }
        }
        return nil
    }

    // An explicit ⌘Tab visit already knows the exact window. Watch its own
    // Space, skipping intermediate desktops and the app's other displays.
    @concurrent private static func focusOnArrival(_ target: VisibleWindow, route: SpaceRoute?) async -> Bool? {
        guard let route else { return nil }
        let direct = SpaceActivation.isSingleStep(route)
        var selectedEarly = false
        let landing = await nativeLanding(from: route.current, to: route.target, current: {
            SpaceActivation.currentSpace(on: route.display)
        }, entering: {
            // WindowServer makes the incoming surfaces available at the
            // start of the slide, well before it changes the current Space.
            guard direct, SpaceActivation.isOnScreen(target),
                  let actual = SpaceActivation.route(to: target), actual == route,
                  SpaceActivation.foregroundPID() == target.pid, !Task.isCancelled else { return false }
            selectedEarly = SpaceActivation.makeKey(target)
            log.info("Incoming window \(target.id) visible before Space change, sent=\(selectedEarly)")
            _ = await SpaceActivation.checkFocus(target, repair: true)
            return true
        }, select: { space in
            guard let actual = SpaceActivation.route(to: target),
                  actual.display == route.display, actual.current == space, actual.target == space,
                  SpaceActivation.isOnScreen(target) else { return nil }
            return target
        })
        guard let landing, !Task.isCancelled else { return nil }
        let stillActive = selectedEarly && SpaceActivation.foregroundPID() == landing.pid
        let sent = stillActive || SpaceActivation.makeKey(landing)
        // Reorder here as well. Waiting for the main loop to finish navigation
        // lets the previous app cover the destination for several frames.
        _ = await SpaceActivation.checkFocus(landing, repair: true)
        log.info("Selected window \(landing.id) during desktop transition, sent=\(sent)")
        return sent
    }

    // A move onto a full-screen display can put the window on an inactive
    // desktop. WindowServer may still report its old display for a few frames.
    static func routeAfterMove(to display: String, read: () -> SpaceRoute?) async -> SpaceRoute? {
        let deadline = ContinuousClock.now + .milliseconds(300)
        while !Task.isCancelled && .now < deadline {
            if let route = read(), route.display == display {
                return route.steps.isEmpty ? nil : route
            }
            guard await delay(16) else { return nil }
        }
        return nil
    }

    private func visit(_ target: VisibleWindow, in app: NSRunningApplication, windows: [AppWindow]? = nil,
                       from route: SpaceRoute? = nil) {
        guard current(app) || switchingPID == target.pid else { return }
        cancelVisit()
        visitTask = Task {
            guard !Task.isCancelled, !app.isTerminated, !app.isHidden, app.processIdentifier == target.pid else { return }
            let incoming = route ?? (windows == nil ? nil : SpaceActivation.route(to: target))
            let desktop = incoming.flatMap { $0.desktopHotKey != nil && !$0.steps.isEmpty ? $0 : nil }
            if let desktop, let windows {
                if SpaceActivation.prepareForSwitch(target, route: desktop, windows: windows) {
                    log.info("Raised window \(target.id) on its inactive desktop")
                }
            }
            async let earlyFocus = Self.focusOnArrival(target, route: desktop)
            // The system can activate a different app on each intermediate desktop.
            // A new key or mouse press cancels this task through InputMonitor.
            let arrived = await navigator.navigate(for: target.pid, from: route,
                read: { SpaceActivation.route(to: target) },
                animating: SpaceActivation.isAnimating, step: SpaceActivation.step)
            guard !Task.isCancelled, !app.isTerminated else { return }
            guard arrived else {
                let position = SpaceActivation.route(to: target)
                log.warning("Window \(target.id) of PID \(target.pid) still on Space \(position?.target ?? 0), current Space \(position?.current ?? 0)")
                return
            }
            if let sent = await earlyFocus {
                await finishFocus(target, sent: sent)
            } else {
                await focusAfterSwitch(target, in: app)
            }
        }
    }

    private func focusAfterSwitch(_ target: VisibleWindow, in app: NSRunningApplication) async {
        // Wait for the target surface, then select the window even if a
        // sibling on another display already owns the front process.
        for _ in 0..<12 {
            if SpaceActivation.isOnScreen(target) { break }
            guard await Self.delay(16) else { return }
        }
        guard !Task.isCancelled, !app.isHidden, !app.isTerminated else { return }
        await finishFocus(target, sent: SpaceActivation.makeKey(target))
    }

    private func finishFocus(_ target: VisibleWindow, sent: Bool) async {
        guard !Task.isCancelled, let app = NSRunningApplication(processIdentifier: target.pid),
              !app.isHidden, !app.isTerminated else { return }
        if !sent {
            guard SpaceActivation.isOnScreen(target) else { return }
            if !current(app) { app.activate() }
        }
        let focused = await Self.confirmFocus(
            active: { current(app) && SpaceActivation.isOnScreen(target) },
            check: { await SpaceActivation.checkFocus(target, repair: $0) },
            covered: { Windows.visible().map { target.isCovered(in: $0) } ?? false },
            retry: { SpaceActivation.makeKey(target) })
        guard current(app) else { return }
        if focused {
            log.notice("Focused window \(target.id) on its Space for PID \(target.pid)")
        } else {
            log.warning("Could not confirm focus and stacking order for window \(target.id) of PID \(target.pid), sent=\(sent)")
        }
    }

    // Some apps restore the previously focused window just after activation.
    // Check again once the app settles, even if focus was correct at first.
    static func confirmFocus(active: () -> Bool, check: (_ repair: Bool) async -> Bool,
                             covered: () -> Bool, retry: () -> Bool) async -> Bool {
        guard !Task.isCancelled else { return false }
        _ = await check(true)
        guard await delay(80), active() else { return false }
        let focused = await check(false)
        guard !Task.isCancelled, active() else { return false }
        let obscured = covered()
        if focused && !obscured { return true }
        if !focused { _ = retry() }
        // Finder can be ordered in after the first raise. Raise only the
        // selected window again, without sending another click if it is key.
        if obscured { _ = await check(true) }
        guard await delay(80), active(), await check(false) else { return false }
        return !covered()
    }

    /// Activate only the final destination, leaving the old app immediately behind it in ⌘Tab.
    static func focus(_ target: VisibleWindow, replacing source: NSRunningApplication, on display: CGRect) {
        guard let app = NSRunningApplication(processIdentifier: target.pid), app != source else { return }
        let window = Windows.list(app)?.first { $0.matches(target) }
        // AX queries can take time. Check both ends again before changing focus.
        guard !Task.isCancelled, Option.focusNext.enabled, !Option.paused.enabled,
              !app.isHidden, !app.isTerminated, !source.isHidden,
              let visible = Windows.visible(), visible.contains(target),
              !visible.contains(where: { $0.pid == source.processIdentifier && $0.isVisible(on: display) }),
              NSWorkspace.shared.frontmostApplication == source else { return }
        window?.raise()
        if !app.activate(), Access.allowed(for: app.bundleIdentifier) {
            AXUIElement.application(app).set(kAXFrontmostAttribute, kCFBooleanTrue)
        }
    }

    private func current(_ app: NSRunningApplication) -> Bool {
        !Task.isCancelled && !app.isTerminated && app == NSWorkspace.shared.frontmostApplication
    }

    private static func delay(_ ms: Int) async -> Bool {
        do {
            try await Task.sleep(for: .milliseconds(ms))
            return true
        } catch { return false }
    }

    private func reveal(_ app: NSRunningApplication, on display: CGDirectDisplayID? = nil) async {
        let pid = app.processIdentifier
        opened = opened.filter { $0.value.duration(to: .now) < .seconds(2) }
        var policy = Recovery(restoreAll: Option.restoreAll.enabled,
                              openEmpty: Option.openEmpty.enabled && opened[pid] == nil)
        var failures = 0
        var restored = false
        while current(app) {
            guard let windows = Windows.list(app), let onScreen = Windows.visible(for: app) else {
                failures += 1
                guard failures < 3, await Self.delay(150) else {
                    log.warning("Window query unavailable for PID \(pid)")
                    return
                }
                continue
            }
            guard current(app) else { return }
            let visible = !onScreen.isEmpty
            let minimized = windows.filter(\.minimized)
            // After restoring, only consider placement. Never reopen during a Dock animation.
            let action = restored ? .done : policy.next(onScreen: visible, minimized: minimized.count,
                                                        regular: windows.count - minimized.count)
            log.debug("PID \(pid) onScreen=\(visible) minimized=\(minimized.count) regular=\(windows.count - minimized.count) action=\(String(describing: action), privacy: .public)")
            // Check other Spaces after any Dock animation and before raising an
            // arbitrary AX window, reopening the app, or moving a remote window.
            if action != .restoreAll, action != .restoreOne, let display, Option.moveToDisplay.enabled,
               let target = WindowPlacement.target(on: CGDisplayBounds(display), visible: onScreen,
                                                   otherSpaces: { SpaceWindow.list(for: pid) }) {
                guard current(app) else { return }
                switch target {
                case .otherSpace(let window):
                    visit(window, in: app, windows: windows)
                case .move(let window):
                    guard Windows.move(window, in: windows, to: display, history: history) else { return }
                    let key = Windows.displayKey(display)
                    guard let route = await Self.routeAfterMove(to: key, read: { SpaceActivation.route(to: window) })
                    else { return }
                    visit(window, in: app, windows: windows, from: route)
                }
                return
            }
            switch action {
            case .done:
                return
            case .restoreAll, .restoreOne:
                let targets = action == .restoreOne ? Array(minimized.prefix(1)) : minimized
                for window in targets.reversed() where current(app) {
                    window.element.set(kAXMinimizedAttribute, kCFBooleanFalse)
                }
                if !visible, current(app) { targets.first?.element.perform(kAXRaiseAction) }
                guard display != nil, await Self.delay(350) else { return }
                restored = true
            case .wait:
                guard await Self.delay(140) else { return }
            case .raise:
                windows.first(where: { !$0.minimized })?.raise()
                guard await Self.delay(320) else { return }
            case .reopen:
                guard Option.openEmpty.enabled, let url = app.bundleURL, current(app) else { return }
                do {
                    try Self.openCommand(for: url).run()
                    opened[pid] = .now
                } catch {
                    log.error("Could not run open for PID \(pid): \(error.localizedDescription)")
                }
                return
            }
        }
    }

    // Pass the exact .app path as one argument. No shell expansion, keystrokes or second instance.
    static func openCommand(for url: URL) -> Process {
        let command = Process()
        command.executableURL = URL(filePath: "/usr/bin/open")
        command.arguments = ["-a", url.path(percentEncoded: false)]
        command.terminationHandler = { process in
            if process.terminationStatus != 0 {
                log.error("open -a exited with status \(process.terminationStatus)")
            }
        }
        return command
    }
}

/// Cancelling an old selection cannot retract a Mission Control shortcut.
/// Keep its origin until WindowServer has actually changed desktops, including
/// the gap in which isAnimating is false but the current Space is still stale.
@MainActor
final class SpaceNavigator {
    private struct Transition {
        let pid: pid_t
        let display: String
        let origin: UInt64
        let deadline = ContinuousClock.now + .milliseconds(1600)
    }
    private var transition: Transition?
    var switchingPID: pid_t? {
        guard let transition, .now < transition.deadline else { return nil }
        return transition.pid
    }

    func navigate(for pid: pid_t, from origin: SpaceRoute? = nil, read: () -> SpaceRoute?, animating: (String) -> Bool,
                  step: (SpaceRoute) async -> Bool) async -> Bool {
        guard !Task.isCancelled else { return false }
        var first = origin ?? read()
        // Window membership may be unavailable for a few frames mid-slide.
        while first == nil && switchingPID == pid {
            do { try await Task.sleep(for: .milliseconds(16)) } catch { return false }
            first = read()
        }
        guard let initial = first else { return false }

        func settled() async -> SpaceRoute? {
            let deadline = ContinuousClock.now + .milliseconds(1600)
            while !Task.isCancelled && .now < deadline {
                if !animating(initial.display), let route = read() {
                    guard route.display == initial.display, route.target == initial.target else { return nil }
                    guard let pending = transition, pending.display == route.display else { return route }
                    if route.current != pending.origin || .now >= pending.deadline {
                        transition = nil
                        return route
                    }
                }
                do { try await Task.sleep(for: .milliseconds(16)) } catch { return nil }
            }
            return nil
        }

        guard var route = await settled() else { return false }
        for next in route.steps {
            guard !Task.isCancelled, route.steps.first == next else { return false }
            log.info("Switching from Space \(route.current) toward \(route.target)")
            transition = Transition(pid: pid, display: route.display, origin: route.current)
            let sent = await step(route)
            guard !Task.isCancelled else { return false }
            guard sent else {
                transition = nil
                log.warning("Mission Control shortcut unavailable for Space \(next)")
                return false
            }
            guard let after = await settled() else { return false }
            if after.current == route.target { return true }
            guard after.current == next else { return false }
            route = after
        }
        return route.current == route.target
    }
}
