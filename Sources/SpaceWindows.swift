import AppKit

struct SpaceWindow: Equatable {
    let window: VisibleWindow
    var title: String

    // AXWindows can omit windows until their Space becomes active. Use AppKit's
    // ordered-in windows so hidden helpers and minimized windows don't count.
    @MainActor static func list(for pid: pid_t? = nil) -> [SpaceWindow]? {
        guard let all = NSWindow.windowNumbers(options: [.allApplications, .allSpaces]),
              let current = NSWindow.windowNumbers(options: [.allApplications]) else { return nil }
        let ids = otherIDs(all: all.map(\.uint32Value), current: current.map(\.uint32Value))
        guard !ids.isEmpty else { return [] }

        // Quartz expects raw CGWindowIDs in a CFArray without object callbacks.
        guard let numbers = CFArrayCreateMutable(nil, ids.count, nil) else { return nil }
        for id in ids { CFArrayAppendValue(numbers, UnsafeRawPointer(bitPattern: UInt(id))) }
        guard let entries = CGWindowListCreateDescriptionFromArray(numbers) as? [[String: Any]] else { return nil }
        return entries.compactMap { entry in
            guard let window = Windows.document(entry), pid == nil || window.pid == pid else { return nil }
            return SpaceWindow(window: window, title: entry[kCGWindowName as String] as? String ?? "")
        }
    }

    static func otherIDs(all: [CGWindowID], current: [CGWindowID]) -> [CGWindowID] {
        var seen = Set(current)
        return all.filter { $0 != kCGNullWindowID && seen.insert($0).inserted }
    }
}

enum WindowChoice {
    case window(AppWindow, id: CGWindowID? = nil)
    case space(SpaceWindow, here: Bool = false)

    var focused: Bool {
        if case .window(let window, _) = self { return window.focused }
        return false
    }

    @MainActor static func list(for app: NSRunningApplication) -> [WindowChoice] {
        guard let windows = Windows.list(app) else { return [] }
        guard let others = SpaceWindow.list(for: app.processIdentifier), !others.isEmpty else {
            return windows.map { .window($0) }
        }
        let screens = Windows.displays
        let display = windows.first(where: \.focused)?.frame?.display(in: screens)
            ?? Windows.visible(for: app)?.first?.display(in: screens)
            ?? NSScreen.main?.cgDirectDisplayID.map(CGDisplayBounds)
        guard let display else { return windows.map { .window($0) } }
        return merge(windows, with: others, on: display) { SpaceActivation.id(of: $0.element) }
    }

    static func merge(_ windows: [AppWindow], with others: [SpaceWindow], on display: CGRect,
                      id: (AppWindow) -> CGWindowID?) -> [WindowChoice] {
        var local = others.filter { $0.window.isVisible(on: display) }
        guard !local.isEmpty else { return windows.map { .window($0) } }

        // Some apps do publish off-Space windows via AX. Keep their titles and
        // match by ID since two maximized windows can have identical frames.
        var choices: [WindowChoice] = []
        for window in windows {
            let number = id(window)
            if let number, let index = local.firstIndex(where: { $0.window.id == number }) {
                if !window.title.isEmpty { local[index].title = window.title }
            } else {
                let onDisplay = window.frame.map { !$0.intersection(display).isEmpty } ?? false
                choices.append(.window(window, id: onDisplay ? number : nil))
            }
        }
        return choices + local.map { .space($0) }
    }
}

// During the slide, AX may expose the old desktop, neither desktop, or both.
// A quick repeat should advance from the committed selection in the same list.
struct RecentCycle {
    let windows: [WindowChoice]
    let selected: Int
    let pid: pid_t
    let time: ContinuousClock.Instant

    init?(_ choices: [WindowChoice], selected: Int, now: ContinuousClock.Instant = .now) {
        guard choices.indices.contains(selected), case .space(let target, _) = choices[selected] else { return nil }
        self.selected = selected
        time = now
        pid = target.window.pid
        windows = choices.enumerated().map { index, choice in
            switch choice {
            case .space(let item, _):
                return .space(item, here: index == selected)
            case .window(let item, let id):
                guard !item.minimized, let id, let frame = item.frame else { return choice }
                let window = VisibleWindow(pid: target.window.pid, id: id, frame: frame)
                return .space(SpaceWindow(window: window, title: item.title))
            }
        }
    }

    func canResume(_ app: pid_t, now: ContinuousClock.Instant = .now) -> Bool {
        app == pid && time.duration(to: now) < .seconds(2)
    }
}

// The order is per display and includes full-screen and split-view Spaces.
// Space IDs are opaque and need not reflect their order in Mission Control.
struct SpaceRoute: Equatable {
    enum Direction: Int32 { case left = 79, right = 81 } // System symbolic hotkeys
    let display: String
    let current: UInt64
    let target: UInt64
    let steps: [UInt64]
    let direction: Direction
    let desktopHotKey: Int32?

    private static func id(_ space: [String: Any]) -> UInt64? {
        (space["ManagedSpaceID"] ?? space["id64"]) as? UInt64
    }

    static func current(on display: String, in screens: [[String: Any]]) -> UInt64? {
        let screen = screens.first { $0["Display Identifier"] as? String == display }
        guard let active = screen?["Current Space"] as? [String: Any] else { return nil }
        return id(active)
    }

    // Mission Control numbers ordinary desktops across displays. Full-screen
    // and split-view Spaces still count for arrows but have no numbered key.
    private static func desktopKey(for target: UInt64, in displays: [[String: Any]]) -> Int32? {
        var key: Int32 = 118 // Switch to Desktop 1 ... 16
        for screen in displays {
            guard let spaces = screen["Spaces"] as? [[String: Any]] else { return nil }
            for space in spaces {
                guard let type = (space["type"] as? NSNumber)?.intValue, let number = id(space) else { return nil }
                if number == target { return type == 0 && key <= 133 ? key : nil }
                if type == 0 { key += 1 }
            }
        }
        return nil
    }

    func shortcut(lookup: (Int32) -> (CGKeyCode, CGEventFlags)?) -> (code: CGKeyCode, flags: CGEventFlags, direct: Bool)? {
        guard !steps.isEmpty else { return nil }
        if let desktopHotKey, let (code, flags) = lookup(desktopHotKey) { return (code, flags, true) }
        guard let (code, flags) = lookup(direction.rawValue) else { return nil }
        return (code, flags, false)
    }

    // Full-screen windows and windows on another desktop can occupy exactly
    // the same rectangle. Only the destination desktop's stacking order matters.
    func isCovered(_ window: VisibleWindow, in ordered: [VisibleWindow],
                   locate: (VisibleWindow) -> SpaceRoute?) -> Bool {
        guard desktopHotKey != nil, !steps.isEmpty else { return false }
        return window.isCovered(in: ordered) { other in
            guard let location = locate(other) else { return false }
            return location.display == display && location.target == target
        }
    }

    init?(displays: [[String: Any]], membership: [UInt64]) {
        for screen in displays {
            guard let name = screen["Display Identifier"] as? String,
                  let active = screen["Current Space"] as? [String: Any], let current = Self.id(active),
                  let spaces = screen["Spaces"] as? [[String: Any]] else { continue }
            let ids = spaces.compactMap(Self.id)
            guard ids.count == spaces.count, let start = ids.firstIndex(of: current),
                  let end = membership.contains(current) ? start : ids.firstIndex(where: membership.contains)
            else { continue }
            display = name
            self.current = current
            target = ids[end]
            desktopHotKey = Self.desktopKey(for: ids[end], in: displays)
            direction = start < end ? .right : .left
            let delta = start < end ? 1 : -1
            steps = stride(from: start + delta, through: end, by: delta).map { ids[$0] }
            return
        }
        return nil
    }
}

// Resolve the private read-only Space queries and window activation at runtime.
enum SpaceActivation {
    private typealias WindowID = @convention(c) (AXUIElement, UnsafeMutablePointer<CGWindowID>) -> AXError
    private typealias ProcessID = @convention(c) (pid_t, UnsafeMutablePointer<ProcessSerialNumber>) -> OSStatus
    private typealias FrontProcess = @convention(c) (UnsafeMutablePointer<ProcessSerialNumber>) -> OSStatus
    private typealias PID = @convention(c) (UnsafePointer<ProcessSerialNumber>, UnsafeMutablePointer<pid_t>) -> OSStatus
    private typealias Front = @convention(c) (UnsafePointer<ProcessSerialNumber>, CGWindowID, UInt32) -> Int32
    private typealias Post = @convention(c) (UnsafePointer<ProcessSerialNumber>, UnsafePointer<UInt8>) -> Int32
    private static let windowID = symbol("_AXUIElementGetWindow", as: WindowID.self)
    private static let processID = symbol("GetProcessForPID", as: ProcessID.self)
    private static let frontProcess = symbol("_SLPSGetFrontProcess", as: FrontProcess.self)
    private static let processPID = symbol("GetProcessPID", as: PID.self)
    private static let front = symbol("_SLPSSetFrontProcessWithOptions", as: Front.self)
    private static let post = symbol("SLPSPostEventRecordTo", as: Post.self)
    private typealias Connection = @convention(c) () -> UInt32
    private typealias Displays = @convention(c) (UInt32) -> Unmanaged<CFArray>?
    private typealias Membership = @convention(c) (UInt32, UInt32, CFArray) -> Unmanaged<CFArray>?
    private typealias Animating = @convention(c) (UInt32, CFString) -> Bool
    private typealias CurrentSpace = @convention(c) (UInt32, CFString) -> UInt64
    private typealias Enabled = @convention(c) (Int32) -> Bool
    private typealias HotKey = @convention(c) (Int32, UnsafeMutablePointer<UInt16>,
                                              UnsafeMutablePointer<UInt16>, UnsafeMutablePointer<UInt32>) -> Int32
    private static let connection = symbol("CGSMainConnectionID", as: Connection.self)?()
    private static let displays = symbol("CGSCopyManagedDisplaySpaces", as: Displays.self)
    private static let membership = symbol("CGSCopySpacesForWindows", as: Membership.self)
    private static let animating = symbol("CGSManagedDisplayIsAnimating", as: Animating.self)
    private static let current = symbol("CGSManagedDisplayGetCurrentSpace", as: CurrentSpace.self)
    private static let enabled = symbol("CGSIsSymbolicHotKeyEnabled", as: Enabled.self)
    private static let hotKey = symbol("CGSGetSymbolicHotKeyValue", as: HotKey.self)
    static let eventTag: Int64 = 0x436D64546162

    private static func symbol<T>(_ name: String, as type: T.Type) -> T? {
        let defaultHandle = UnsafeMutableRawPointer(bitPattern: -2) // Darwin RTLD_DEFAULT
        guard let address = dlsym(defaultHandle, name) else { return nil }
        return unsafeBitCast(address, to: type)
    }

    static func id(of element: AXUIElement) -> CGWindowID? {
        var id = kCGNullWindowID
        guard windowID?(element, &id) == .success, id != kCGNullWindowID else { return nil }
        return id
    }

    static func route(to window: VisibleWindow) -> SpaceRoute? {
        guard let connection,
              let spaces = membership?(connection, 7, [window.id] as CFArray)?.takeRetainedValue() as? [UInt64],
              let screens = displays?(connection)?.takeRetainedValue() as? [[String: Any]] else { return nil }
        return SpaceRoute(displays: screens, membership: spaces)
    }

    static func currentSpace(on display: String) -> UInt64? {
        guard let connection else { return nil }
        if let space = current?(connection, display as CFString), space != 0 { return space }
        guard let screens = displays?(connection)?.takeRetainedValue() as? [[String: Any]] else { return nil }
        return SpaceRoute.current(on: display, in: screens)
    }

    // NSWorkspace can still name the selected app when WindowServer has
    // already returned foreground ownership to the previous app on the Space.
    static func foregroundPID() -> pid_t? {
        var psn = ProcessSerialNumber()
        var pid: pid_t = 0
        guard frontProcess?(&psn) == noErr, processPID?(&psn, &pid) == noErr, pid > 0 else { return nil }
        return pid
    }

    static func isAnimating(_ display: String) -> Bool {
        guard let connection else { return false }
        return animating?(connection, display as CFString) == true
    }

    private static func shortcut(_ key: Int32) -> (CGKeyCode, CGEventFlags)? {
        var character: UInt16 = 0, code: UInt16 = 0, flags: UInt32 = 0
        guard enabled?(key) == true, hotKey?(key, &character, &code, &flags) == 0,
              code != UInt16.max else { return nil }
        return (code, CGEventFlags(rawValue: UInt64(flags)))
    }

    static func isSingleStep(_ route: SpaceRoute) -> Bool {
        route.steps.count == 1 || route.shortcut(lookup: shortcut)?.direct == true
    }

    // Mission Control needs explicit modifier transitions. The symbolic hotkey
    // omits the numeric-pad flag that macOS adds to physical arrow events.
    static func keyEvents(code: CGKeyCode, flags: CGEventFlags) -> [CGEvent]? {
        let modifiers: [(CGEventFlags, CGKeyCode)] = [
            (.maskControl, 59), (.maskAlternate, 58), (.maskShift, 56), (.maskCommand, 55)
        ]
        let held = modifiers.filter { flags.contains($0.0) }
        var sequence: [(CGKeyCode, Bool, CGEventFlags)] = []
        var active: CGEventFlags = []
        for (flag, key) in held {
            active.insert(flag)
            sequence.append((key, true, active))
        }
        let keyFlags = (123...126).contains(code) ? flags.union([.maskSecondaryFn, .maskNumericPad]) : flags
        sequence.append((code, true, keyFlags))
        sequence.append((code, false, keyFlags))
        for (flag, key) in held.reversed() {
            active.remove(flag)
            sequence.append((key, false, active))
        }

        guard let source = CGEventSource(stateID: .hidSystemState) else { return nil }
        var events: [CGEvent] = []
        for (key, down, flags) in sequence {
            guard let event = CGEvent(keyboardEventSource: source, virtualKey: key, keyDown: down) else { return nil }
            event.flags = flags
            event.setIntegerValueField(.eventSourceUserData, value: eventTag)
            events.append(event)
        }
        return events
    }

    // Only relative shortcuts need the pointer on the destination display.
    @MainActor static func step(_ route: SpaceRoute) async -> Bool {
        guard let (code, flags, direct) = route.shortcut(lookup: shortcut), CGPreflightPostEventAccess(),
              let events = keyEvents(code: code, flags: flags),
              let origin = CGEvent(source: nil)?.location else { return false }
        var temporary: CGPoint?
        if !direct, NSScreen.screensHaveSeparateSpaces, NSScreen.screens.count > 1 {
            guard let screen = NSScreen.screens.compactMap(\.cgDirectDisplayID)
                .first(where: { Windows.displayKey($0) == route.display }) else { return false }
            let bounds = CGDisplayBounds(screen)
            if !bounds.contains(origin) {
                let center = CGPoint(x: bounds.midX, y: bounds.midY)
                guard CGWarpMouseCursorPosition(center) == .success else { return false }
                temporary = center
            }
        }
        defer {
            if let temporary, CGEvent(source: nil)?.location == temporary {
                CGWarpMouseCursorPosition(origin)
            }
        }
        for event in events {
            if let temporary { event.location = temporary }
            event.post(tap: .cghidEventTap)
        }
        if temporary != nil { try? await Task.sleep(for: .milliseconds(90)) }
        return !Task.isCancelled
    }

    // A process can be frontmost with its key window on a different display.
    // Send a complete down/up pair to one window only, outside its content.
    // Keep both coordinate pairs finite for apps that convert them to integers.
    static func keyWindowRecord(_ id: CGWindowID) -> [UInt8] {
        var bytes = [UInt8](repeating: 0, count: 0x100)
        bytes[4] = 0xf8 // SkyLight event record length
        bytes[0x3a] = 0x10
        bytes.withUnsafeMutableBytes { buffer in
            buffer.storeBytes(of: id, toByteOffset: 0x3c, as: CGWindowID.self)
            for offset in stride(from: 0x10, through: 0x28, by: 8) {
                buffer.storeBytes(of: -1_000_000.0, toByteOffset: offset, as: Double.self)
            }
        }
        return bytes
    }

    static func sendKeyWindowEvents(_ id: CGWindowID, post: (inout [UInt8]) -> Bool) -> Bool {
        var record = keyWindowRecord(id)
        record[8] = 1
        guard post(&record) else { return false }
        record[8] = 2
        return post(&record)
    }

    private static func surface(_ window: VisibleWindow) -> [String: Any]? {
        guard let entries = CGWindowListCopyWindowInfo(.optionIncludingWindow, window.id) as? [[String: Any]],
              let entry = entries.first, entry[kCGWindowOwnerPID as String] as? pid_t == window.pid
        else { return nil }
        return entry
    }

    static func isOnScreen(_ window: VisibleWindow) -> Bool {
        surface(window)?[kCGWindowIsOnscreen as String] as? Bool == true
    }

    // AXWindows can omit a window after leaving its desktop. Keep a bounded
    // set of previously verified handles, never titles or window contents.
    // NSCache supports concurrent lookups from the Space and AX workers.
    nonisolated(unsafe) private static let recentElements: NSCache<NSNumber, AXUIElement> = {
        let cache = NSCache<NSNumber, AXUIElement>()
        cache.countLimit = 32
        return cache
    }()

    private static func cachedElement(_ target: VisibleWindow) -> AXUIElement? {
        let key = NSNumber(value: target.id)
        guard let element = recentElements.object(forKey: key) else { return nil }
        var pid: pid_t = 0
        guard AXUIElementGetPid(element, &pid) == .success, pid == target.pid,
              id(of: element) == target.id else {
            recentElements.removeObject(forKey: key)
            return nil
        }
        return element
    }

    // Give the target the top position before Mission Control shows the
    // incoming desktop. An off-Space key event alone cannot change z-order.
    @MainActor static func prepareForSwitch(_ target: VisibleWindow, route: SpaceRoute,
                                            windows: [AppWindow]) -> Bool {
        guard !Task.isCancelled, !isAnimating(route.display), foregroundPID() == target.pid,
              Self.route(to: target) == route, let ordered = SpaceWindow.list()?.map(\.window),
              route.isCovered(target, in: ordered, locate: Self.route(to:)) else { return false }
        let exact = windows.first { !$0.minimized && id(of: $0.element) == target.id }
        guard let element = exact?.element ?? cachedElement(target),
              element.value(kAXMinimizedAttribute) as? Bool != true else { return false }
        return element.perform(kAXRaiseAction)
    }

    static func makeKey(_ window: VisibleWindow) -> Bool {
        var psn = ProcessSerialNumber()
        let userGenerated: UInt32 = 0x200
        guard isOnScreen(window), processID?(window.pid, &psn) == noErr, !Task.isCancelled,
              front?(&psn, window.id, userGenerated) == 0, let post else { return false }
        return sendKeyWindowEvents(window.id) { post(&psn, &$0) == 0 }
    }

    // Apps can block AX while rebuilding their windows after a Space change.
    // Keep the keyboard tap responsive and avoid reading every title and frame.
    @concurrent static func checkFocus(_ target: VisibleWindow, repair: Bool) async -> Bool {
        let root = AXUIElementCreateApplication(target.pid)
        AXUIElementSetMessagingTimeout(root, 0.05)
        func matches(_ element: AXUIElement) -> Bool {
            AXUIElementSetMessagingTimeout(element, 0.05)
            guard id(of: element) == target.id else { return false }
            recentElements.setObject(element, forKey: NSNumber(value: target.id))
            return true
        }
        if let focused = root.child(kAXFocusedWindowAttribute), matches(focused) {
            // Having keyboard focus doesn't put the window above Finder.
            if repair && !Task.isCancelled { focused.perform(kAXRaiseAction) }
            return true
        }
        guard repair, !Task.isCancelled,
              let window = cachedElement(target) ?? (root.value(kAXWindowsAttribute) as? [AXUIElement])?
                  .first(where: { !Task.isCancelled && matches($0) }),
              !Task.isCancelled else { return false }
        window.set(kAXMainAttribute, kCFBooleanTrue)
        if !Task.isCancelled { window.perform(kAXRaiseAction) }
        return false
    }
}
