import AppKit

@MainActor
final class InputMonitor {
    private let switcher = Switcher()
    private let lastWindow = LastWindowMonitor()
    private let panel = WindowPanel()
    private var tap: CFMachPort?
    private var source: CFRunLoopSource?
    private var previous: Switcher.Source?
    private var cycleApp: NSRunningApplication?
    private var cycleWindows: [WindowChoice] = []
    private var recentCycle: RecentCycle?
    private var selection = 0

    var running: Bool {
        guard let tap else { return false }
        return CGEvent.tapIsEnabled(tap: tap)
    }

    func start() {
        guard !running else {
            updateFocusPreference()
            return
        }
        stop()
        let events: [CGEventType] = [.flagsChanged, .keyDown, .leftMouseDown, .rightMouseDown, .otherMouseDown]
        let mask = events.reduce(CGEventMask(0)) { $0 | (1 << $1.rawValue) }
        let callback: CGEventTapCallBack = { _, type, event, context in
            guard let context else { return Unmanaged.passUnretained(event) }
            if type == .keyDown || type == .flagsChanged || type == .leftMouseDown,
               event.getIntegerValueField(.eventSourceUserData) == SpaceActivation.eventTag
                || event.getIntegerValueField(.eventSourceUnixProcessID) == Int64(getpid()) {
                return Unmanaged.passUnretained(event)
            }
            let monitor = Unmanaged<InputMonitor>.fromOpaque(context).takeUnretainedValue()
            let code = type == .keyDown ? event.getIntegerValueField(.keyboardEventKeycode) : 0
            let flags = event.flags
            // This source is installed only on CFRunLoopGetMain(). Keep all AX queries out of the tap.
            let consume = MainActor.assumeIsolated { monitor.route(type, code: code, flags: flags) }
            return consume ? nil : Unmanaged.passUnretained(event)
        }
        guard let tap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap,
                                          options: .defaultTap, eventsOfInterest: mask, callback: callback,
                                          userInfo: Unmanaged.passUnretained(self).toOpaque()),
              let source = CFMachPortCreateRunLoopSource(nil, tap, 0) else { return }
        self.tap = tap
        self.source = source
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        updateFocusPreference()
    }

    func updateFocusPreference() {
        lastWindow.setEnabled(running && Option.focusNext.enabled)
    }

    func stop() {
        lastWindow.setEnabled(false)
        if let tap { CFMachPortInvalidate(tap) }
        if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
        tap = nil
        source = nil
        cancel()
    }

    private func cancel() {
        previous = nil
        cycleApp = nil
        cycleWindows = []
        recentCycle = nil
        panel.hide()
        switcher.cancel()
        lastWindow.cancel()
    }

    private func enqueue(_ work: @escaping @MainActor (InputMonitor) -> Void) {
        DispatchQueue.main.async { [weak self] in
            guard let self, running else { return }
            work(self)
        }
    }

    private func route(_ type: CGEventType, code: Int64, flags: CGEventFlags) -> Bool {
        let command = flags.contains(.maskCommand)
        let shift = flags.contains(.maskShift)
        if type != .flagsChanged && !(type == .keyDown && command && code == 50) {
            recentCycle = nil
        }
        // Pressing Command in preparation for the next shortcut can overlap
        // the slide. Wait for an actual key or mouse press to interrupt it.
        if type != .flagsChanged { switcher.cancel() }
        switch type {
        case .tapDisabledByTimeout, .tapDisabledByUserInput:
            cancel()
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
        case .flagsChanged where !command:
            enqueue { monitor in
                if let previous = monitor.previous {
                    monitor.previous = nil
                    monitor.switcher.switched(from: previous)
                }
                monitor.endCycle(commit: true)
            }
        case .keyDown:
            if code == 53 {
                let handled = cycleApp != nil
                enqueue { $0.cancel() }
                return handled
            }
            guard command, !flags.contains(.maskControl), code == 48 || code == 50 || code == 46 || code == 13
            else { return false }
            if code == 50, previous == nil, !flags.contains(.maskAlternate) {
                let custom = Option.windowSwitcher.enabled
                // Mission Control may briefly make another app frontmost on
                // the way to our window. Keep an uninterrupted cycle together.
                let owner = custom ? continuingCycleApp() : nil
                guard let app = owner ?? NSWorkspace.shared.frontmostApplication, app != .current else { return false }
                enqueue { $0.cycle(app: app, reverse: shift, custom: custom) }
                return custom
            }
            guard let app = NSWorkspace.shared.frontmostApplication else { return false }
            if code == 48 { // System ⌘Tab, including reverse and repeated steps.
                let point = Option.moveToDisplay.enabled ? NSEvent.mouseLocation : nil
                enqueue { monitor in
                    monitor.endCycle(commit: false)
                    monitor.lastWindow.cancel()
                    monitor.switcher.cancel()
                    if monitor.previous == nil {
                        monitor.previous = Switcher.Source(app: app, point: point)
                    }
                }
            } else if code == 46, shift, !flags.contains(.maskAlternate), Option.minimizeHotkey.enabled {
                enqueue { monitor in
                    monitor.cancel()
                    if app == NSWorkspace.shared.frontmostApplication, let windows = Windows.list(app) {
                        monitor.lastWindow.willDismissWindow(in: app)
                        Windows.minimize(windows, all: true)
                    }
                }
                return true
            } else if (code == 13 || code == 46) && Option.focusNext.enabled {
                // Observe ⌘W and ⌘M without consuming the application's shortcut.
                enqueue { monitor in
                    monitor.switcher.cancel()
                    monitor.lastWindow.willDismissWindow(in: app)
                }
            }
        default: break
        }
        return false
    }

    private func continuingCycleApp() -> NSRunningApplication? {
        guard let pid = switcher.switchingPID else { return nil }
        if cycleApp?.processIdentifier == pid { return cycleApp }
        guard recentCycle?.canResume(pid) == true else { return nil }
        return NSRunningApplication(processIdentifier: pid)
    }

    private func cycle(app: NSRunningApplication, reverse: Bool, custom: Bool) {
        switcher.cancel()
        lastWindow.cancel()
        if cycleApp != app {
            endCycle(commit: false)
            cycleApp = app
            if custom, let recentCycle, recentCycle.canResume(app.processIdentifier) {
                cycleWindows = recentCycle.windows
                selection = recentCycle.selected
            } else {
                if custom { cycleWindows = WindowChoice.list(for: app) }
                selection = cycleWindows.firstIndex(where: \.focused) ?? (reverse ? 0 : -1)
            }
            recentCycle = nil
        }
        let count = cycleWindows.count
        guard count > 0 else { return }
        selection = (selection + (reverse ? -1 : 1) + count) % count
        panel.show(app: app, windows: cycleWindows, selected: selection) { [weak self] index in
            self?.selection = index
            self?.endCycle(commit: true)
        }
    }

    private func endCycle(commit: Bool) {
        guard let app = cycleApp else { return }
        defer {
            panel.hide()
            cycleApp = nil
            cycleWindows = []
        }
        guard commit else { return }
        if app != NSWorkspace.shared.frontmostApplication {
            guard switcher.switchingPID == app.processIdentifier,
                  cycleWindows.indices.contains(selection), case .space = cycleWindows[selection] else { return }
        }
        if cycleWindows.indices.contains(selection) {
            recentCycle = RecentCycle(cycleWindows, selected: selection)
            switcher.select(cycleWindows[selection], in: app)
        } else {
            switcher.revealCurrent(app)
        }
    }
}
