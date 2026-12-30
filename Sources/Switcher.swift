import AppKit
import OSLog

private let log = Logger(subsystem: "local.cmdtab.CmdTab", category: "Switching")

@MainActor
final class Switcher {
    struct Source {
        let app: NSRunningApplication
        let display: CGDirectDisplayID?
        let sizes: [WindowSizeHistory.Entry]

        @MainActor init(app: NSRunningApplication, point: CGPoint?) {
            self.app = app
            display = point.flatMap { Windows.display(at: $0) }
            // Capture before activation can hide the source or minimize its windows.
            sizes = point == nil ? [] : Windows.sizes(of: app)
        }
    }

    private var pending: Task<Void, Never>?
    private var opened: [pid_t: ContinuousClock.Instant] = [:]
    private lazy var history = WindowSizeHistory()

    func cancel() {
        pending?.cancel()
        pending = nil
    }

    func switched(from source: Source) {
        cancel()
        pending = Task {
            let destination = await Self.destination(from: source.app) {
                let app = NSWorkspace.shared.frontmostApplication
                return app?.activationPolicy == .regular ? app : nil
            }
            guard let app = destination, app != .current, current(app) else { return }
            if Option.moveToDisplay.enabled { history.record(source.sizes) }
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
            switch action {
            case .done:
                if let display, Option.moveToDisplay.enabled {
                    Windows.moveIfNeeded(windows, visible: onScreen, to: display, history: history)
                }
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
