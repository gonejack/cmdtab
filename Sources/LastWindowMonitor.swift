import AppKit

extension CGRect {
    func display(in displays: [CGRect]) -> CGRect? {
        func area(_ display: CGRect) -> CGFloat {
            let overlap = intersection(display)
            return overlap.isNull ? 0 : overlap.width * overlap.height
        }
        guard let screen = displays.max(by: { area($0) < area($1) }), area(screen) > 0 else { return nil }
        return screen
    }
}

struct VisibleWindow: Equatable {
    let pid: pid_t
    let id: CGWindowID
    let frame: CGRect

    func isVisible(on screen: CGRect) -> Bool {
        !frame.intersection(screen).isEmpty
    }

    func display(in displays: [CGRect]) -> CGRect? {
        frame.display(in: displays)
    }

    // Quartz lists ordinary windows front to back. Use the frame after the
    // Space change, since the window may have moved during the transition.
    func isCovered(in visible: [VisibleWindow], by eligible: (VisibleWindow) -> Bool = { _ in true }) -> Bool {
        guard let index = visible.firstIndex(where: { $0.id == id && $0.pid == pid }) else { return false }
        let bounds = visible[index].frame
        return visible[..<index].contains { $0.pid != pid && $0.isVisible(on: bounds) && eligible($0) }
    }

    /// The original window must have disappeared, not just moved or lost focus.
    func successor(in visible: [VisibleWindow], on screen: CGRect, recent: [pid_t],
                   eligible: (pid_t) -> Bool) -> VisibleWindow? {
        guard !visible.contains(where: { $0.id == id || ($0.pid == pid && $0.isVisible(on: screen)) })
        else { return nil }
        let candidates = visible.filter { $0.isVisible(on: screen) && eligible($0.pid) }
        for pid in recent {
            if let window = candidates.first(where: { $0.pid == pid }) { return window }
        }
        return candidates.first
    }
}

struct WindowSnapshot {
    private(set) var window: VisibleWindow?
    private var lastSample: VisibleWindow?

    @discardableResult
    mutating func observe(_ front: VisibleWindow?) -> Bool {
        // Quartz reports the moving frame on the way to the Dock. A later AX notification
        // can restart the check mid-animation, so only adopt a new frame once it settles.
        let settled = front == lastSample
        if settled || front?.id != window?.id {
            window = front
        }
        lastSample = front
        return settled
    }
}

/// Observe only the active app. Keep a pre-close snapshot because the affected window's
/// bounds may no longer be available by the time a minimization notification arrives.
@MainActor
final class LastWindowMonitor: NSObject {
    private var enabled = false
    private var observer: AXObserver?
    private var source: NSRunningApplication?
    private var snapshot = WindowSnapshot()
    private var recent: [pid_t] = []
    private var pending: Task<Void, Never>?
    private let workspace = NSWorkspace.shared

    func setEnabled(_ value: Bool) {
        guard value != enabled else { return }
        enabled = value
        if value {
            let center = workspace.notificationCenter
            center.addObserver(self, selector: #selector(activated(_:)),
                               name: NSWorkspace.didActivateApplicationNotification, object: nil)
            center.addObserver(self, selector: #selector(trackFrontApp),
                               name: NSWorkspace.activeSpaceDidChangeNotification, object: nil)
            NotificationCenter.default.addObserver(self, selector: #selector(trackFrontApp),
                               name: NSApplication.didChangeScreenParametersNotification, object: nil)
            trackFrontApp()
        } else {
            workspace.notificationCenter.removeObserver(self)
            NotificationCenter.default.removeObserver(self)
            detach()
            recent.removeAll()
        }
    }

    func cancel() {
        pending?.cancel()
        pending = nil
    }

    private func detach() {
        cancel()
        if let observer {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes)
        }
        observer = nil
        source = nil
        snapshot = WindowSnapshot()
    }

    @objc private func activated(_ note: Notification) {
        // frontmostApplication can still refer to the old process inside this notification.
        track(note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)
    }

    @objc private func trackFrontApp() {
        track(workspace.frontmostApplication)
    }

    private func track(_ app: NSRunningApplication?) {
        // Switching between two full-screen windows of one process only
        // changes the snapshot. Re-registering AX notifications can block
        // the input tap while that process handles the Space transition.
        let reuse = app == source && observer != nil
        if reuse {
            cancel()
            snapshot = WindowSnapshot()
        } else {
            detach()
        }
        guard enabled, let app, app.activationPolicy == .regular,
              app != .current else { return }
        source = app
        let pid = app.processIdentifier
        recent.removeAll { $0 == pid || NSRunningApplication(processIdentifier: $0) == nil }
        recent.insert(pid, at: 0)
        snapshot.observe(Windows.visible()?.first { $0.pid == pid })
        // The app may already have a window on another display while a new one is opening.
        // Refresh after activation without treating it as a dismissal.
        check(after: .activation)

        guard !reuse, Access.allowed(for: app.bundleIdentifier) else { return }
        var created: AXObserver?
        let callback: AXObserverCallback = { _, _, event, context in
            guard let context else { return }
            let monitor = Unmanaged<LastWindowMonitor>.fromOpaque(context).takeUnretainedValue()
            let minimized = event as String == kAXWindowMiniaturizedNotification
            MainActor.assumeIsolated { monitor.check(after: minimized ? .dismissal : .windowChange) }
        }
        guard AXObserverCreate(pid, callback, &created) == .success, let created else { return }
        observer = created
        let root = AXUIElement.application(app)
        let context = Unmanaged.passUnretained(self).toOpaque()
        for event in [kAXWindowMiniaturizedNotification, kAXFocusedWindowChangedNotification,
                      kAXMainWindowChangedNotification, kAXWindowCreatedNotification,
                      kAXWindowDeminiaturizedNotification, kAXWindowMovedNotification, kAXWindowResizedNotification] {
            let result = AXObserverAddNotification(created, root, event as CFString, context)
            if result == .cannotComplete || result == .apiDisabled { break }
        }
        CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(created), .commonModes)
    }

    // Also cover apps that omit AX notifications for ⌘W or ⌘M.
    func willDismissWindow(in app: NSRunningApplication) {
        guard enabled, app == workspace.frontmostApplication else { return }
        if source != app { trackFrontApp() }
        if let visible = Windows.visible(),
           snapshot.window == nil || visible.contains(where: { $0.id == snapshot.window?.id }) {
            snapshot.observe(visible.first { $0.pid == app.processIdentifier })
        }
        check(after: .dismissal)
    }

    private enum Event { case activation, windowChange, dismissal }

    private func check(after event: Event) {
        guard let app = source else { return }
        cancel()
        let before = event == .activation ? nil : snapshot.window
        let bounds = before?.display(in: Windows.displays)
        pending = Task {
            let pid = app.processIdentifier
            let delays: [Int]
            if before == nil { delays = [180, 300, 400] }
            else if event == .dismissal { delays = [100, 120, 200, 250] }
            else { delays = [120, 200, 180] }
            for delay in delays {
                do { try await Task.sleep(for: .milliseconds(delay)) } catch { return }
                guard app == workspace.frontmostApplication, !app.isHidden, !app.isTerminated,
                      let visible = Windows.visible() else { return }
                let front = visible.first { $0.pid == pid }
                let settled = snapshot.observe(front)
                guard let before, let bounds else {
                    if front != nil && settled { return }
                    continue
                }
                if visible.contains(where: { $0.id == before.id }) { continue }
                let target = before.successor(in: visible, on: bounds, recent: recent) { candidate in
                    guard let app = NSRunningApplication(processIdentifier: candidate) else { return false }
                    return app != .current && app.activationPolicy == .regular && !app.isHidden && !app.isTerminated
                }
                if let target { Switcher.focus(target, replacing: app, on: bounds) }
                return
            }
        }
    }
}
