@preconcurrency import ApplicationServices
import AppKit

enum Access {
    static func allowed(for id: String? = nil, prompt: Bool = false) -> Bool {
        AXIsProcessTrustedWithOptions(options(for: id, prompt: prompt) as CFDictionary)
    }

    static func options(for id: String?, prompt: Bool) -> [String: Any] {
        var options: [String: Any] = [
            kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: prompt
        ]
        if #available(macOS 27.3, *) {
            options[kAXTrustedCheckOptionTargetBundleIdentifier as String] =
                id ?? (kAXTrustedCheckTargetAllApplications as String)
        }
        return options
    }
}

extension AXUIElement {
    static func application(_ app: NSRunningApplication) -> AXUIElement {
        let element = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(element, 0.18)
        return element
    }

    func value(_ key: String) -> CFTypeRef? {
        var raw: CFTypeRef?
        guard AXUIElementCopyAttributeValue(self, key as CFString, &raw) == .success else { return nil }
        return raw
    }

    func child(_ key: String) -> AXUIElement? {
        guard let raw = value(key), CFGetTypeID(raw) == AXUIElementGetTypeID() else { return nil }
        return (raw as! AXUIElement)
    }

    @discardableResult
    func perform(_ action: String = kAXPressAction) -> Bool {
        AXUIElementPerformAction(self, action as CFString) == .success
    }

    @discardableResult
    func set(_ name: String, _ value: CFTypeRef) -> Bool {
        AXUIElementSetAttributeValue(self, name as CFString, value) == .success
    }
}

struct AppWindow {
    private enum ReadError: Error { case unavailable }
    let element: AXUIElement
    let title: String
    let frame: CGRect?
    let minimized: Bool
    let focused: Bool
}

extension AppWindow {
    init?(_ element: AXUIElement, focused: AXUIElement?) throws {
        let keys = [kAXRoleAttribute, kAXSubroleAttribute, kAXMinimizedAttribute, kAXSizeAttribute,
                    kAXTitleAttribute, kAXPositionAttribute]
        var raw: CFArray?
        AXUIElementSetMessagingTimeout(element, 0.15)
        let result = AXUIElementCopyMultipleAttributeValues(element, keys as CFArray, [], &raw)
        if result == .invalidUIElement { return nil } // Closed while enumerating.
        guard result == .success, let fields = raw as? [AnyObject], fields.count == keys.count,
              let role = fields[0] as? String else { throw ReadError.unavailable }
        let size = Self.readSize(fields[3])
        minimized = fields[2] as? Bool ?? false
        guard WindowFilter.isWindow(role: role, subrole: fields[1] as? String,
                                    size: size, minimized: minimized) else { return nil }
        var origin = CGPoint.zero
        if let size, CFGetTypeID(fields[5]) == AXValueGetTypeID(),
           AXValueGetValue(fields[5] as! AXValue, .cgPoint, &origin) {
            frame = CGRect(origin: origin, size: size)
        } else {
            frame = nil
        }
        self.element = element
        title = fields[4] as? String ?? ""
        self.focused = focused.map { CFEqual(element, $0) } ?? false
    }

    func minimize() {
        if !element.set(kAXMinimizedAttribute, kCFBooleanTrue) {
            element.child(kAXMinimizeButtonAttribute)?.perform()
        }
    }

    func matches(_ target: VisibleWindow) -> Bool {
        guard !minimized, let frame else { return false }
        return abs(frame.minX - target.frame.minX) < 2 && abs(frame.minY - target.frame.minY) < 2
            && abs(frame.width - target.frame.width) < 2 && abs(frame.height - target.frame.height) < 2
    }

    private static func readSize(_ value: CFTypeRef?) -> CGSize? {
        guard let value, CFGetTypeID(value) == AXValueGetTypeID() else { return nil }
        var size = CGSize.zero
        return AXValueGetValue(value as! AXValue, .cgSize, &size) ? size : nil
    }

    private func setPosition(_ point: CGPoint) -> Bool {
        var origin = point
        guard let position = AXValueCreate(.cgPoint, &origin) else { return false }
        return element.set(kAXPositionAttribute, position)
    }

    func move(to placement: WindowPlacement, from sourceArea: CGSize, remembered: CGSize?) -> Bool {
        guard let frame, var size = placement.size(for: frame.size, from: sourceArea, remembered: remembered)
        else { return false }
        // Move first so the source display doesn't constrain a window that needs to grow.
        guard setPosition(placement.origin(for: size)) else { return false }
        guard size != frame.size, let value = AXValueCreate(.cgSize, &size) else { return true }
        let resized = element.set(kAXSizeAttribute, value)
        // Fixed-size windows and apps with resize increments can reject or adjust the request.
        let actual = Self.readSize(element.value(kAXSizeAttribute)) ?? (resized ? size : frame.size)
        if actual != size { _ = setPosition(placement.origin(for: actual)) }
        return true
    }

    func raise() {
        if minimized { element.set(kAXMinimizedAttribute, kCFBooleanFalse) }
        element.set(kAXMainAttribute, kCFBooleanTrue)
        element.perform(kAXRaiseAction)
    }
}

struct WindowPlacement {
    private let workArea: CGRect

    init(bounds: CGRect, frame: CGRect, visibleFrame: CGRect) {
        // AppKit counts up from the bottom, while Quartz and AX count down from the top.
        workArea = CGRect(x: bounds.minX + visibleFrame.minX - frame.minX,
                          y: bounds.minY + frame.maxY - visibleFrame.maxY,
                          width: visibleFrame.width, height: visibleFrame.height)
    }

    enum Target: Equatable {
        case otherSpace(VisibleWindow)
        case move(VisibleWindow)
    }

    // Only move a window after confirming there is no local window on any Space.
    static func target(on display: CGRect, visible: [VisibleWindow],
                       otherSpaces: () -> [SpaceWindow]?) -> Target? {
        guard !visible.contains(where: { $0.isVisible(on: display) }),
              let others = otherSpaces() else { return nil }
        if let local = others.first(where: { $0.window.isVisible(on: display) }) {
            return .otherSpace(local.window)
        }
        return visible.first.map(Target.move)
    }

    // Maximized windows on different Spaces can have identical frames. Only
    // fall back to the focused geometry match when its ID is unavailable.
    static func match(_ target: VisibleWindow, in windows: [AppWindow],
                      id: (AppWindow) -> CGWindowID?) -> AppWindow? {
        var fallback: AppWindow?
        for window in windows where window.matches(target) {
            if let number = id(window) {
                if number == target.id { return window }
            } else if fallback == nil || window.focused {
                fallback = window
            }
        }
        return fallback
    }

    func size(for size: CGSize, from sourceArea: CGSize, remembered: CGSize? = nil) -> CGSize? {
        guard !workArea.isEmpty else { return nil }
        if let remembered, WindowFilter.usable(remembered) {
            return CGSize(width: min(workArea.width, remembered.width), height: min(workArea.height, remembered.height))
        }
        guard sourceArea.width > 0, sourceArea.height > 0 else { return nil }
        // Preserve each axis's share of the usable display, independent of pixel density.
        return CGSize(width: min(workArea.width, (size.width * workArea.width / sourceArea.width).rounded()),
                      height: min(workArea.height, (size.height * workArea.height / sourceArea.height).rounded()))
    }

    func origin(for size: CGSize) -> CGPoint {
        // Keep the title bar reachable even when the window is larger than this display.
        CGPoint(x: max(workArea.minX, (workArea.midX - size.width / 2).rounded()),
                y: max(workArea.minY, (workArea.midY - size.height / 2).rounded()))
    }
}

@MainActor
enum Windows {
    /// A permission failure or timeout is not an empty window list.
    static func list(_ app: NSRunningApplication) -> [AppWindow]? {
        guard Access.allowed(for: app.bundleIdentifier) else { return nil }
        let root = AXUIElement.application(app)
        var raw: CFTypeRef?
        let result = AXUIElementCopyAttributeValue(root, kAXWindowsAttribute as CFString, &raw)
        if result == .noValue || result == .attributeUnsupported { return [] }
        guard result == .success, let windows = raw as? [AXUIElement] else { return nil }
        let focused = root.child(kAXFocusedWindowAttribute)
        return try? windows.compactMap { try AppWindow($0, focused: focused) }
    }

    static func visible(for app: NSRunningApplication) -> [VisibleWindow]? {
        visible()?.filter { $0.pid == app.processIdentifier }
    }

    // Quartz returns front-to-back order and only windows on the currently visible Spaces.
    nonisolated static func visible() -> [VisibleWindow]? {
        guard let entries = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements],
                                                       kCGNullWindowID) as? [[String: Any]] else { return nil }
        return entries.compactMap { document($0) }
    }

    nonisolated static func document(_ entry: [String: Any]) -> VisibleWindow? {
        guard let pid = entry[kCGWindowOwnerPID as String] as? pid_t,
              let id = entry[kCGWindowNumber as String] as? CGWindowID,
              entry[kCGWindowLayer as String] as? Int == 0,
              (entry[kCGWindowAlpha as String] as? CGFloat ?? 1) > 0.05,
              let bounds = entry[kCGWindowBounds as String] as? [String: CGFloat],
              let x = bounds["X"], let y = bounds["Y"],
              let width = bounds["Width"], let height = bounds["Height"] else { return nil }
        let frame = CGRect(x: x, y: y, width: width, height: height)
        guard WindowFilter.usable(frame.size) else { return nil }
        return VisibleWindow(pid: pid, id: id, frame: frame)
    }

    static var displays: [CGRect] {
        NSScreen.screens.compactMap(\.cgDirectDisplayID).map(CGDisplayBounds)
    }

    static func display(at point: CGPoint) -> CGDirectDisplayID? {
        let screens = NSScreen.screens
        guard screens.count > 1 else { return nil }
        return screens.first { $0.frame.contains(point) }?.cgDirectDisplayID
    }

    static func displayKey(_ id: CGDirectDisplayID) -> String {
        guard let uuid = CGDisplayCreateUUIDFromDisplayID(id)?.takeRetainedValue() else { return String(id) }
        return CFUUIDCreateString(nil, uuid) as String
    }

    static func sizes(of app: NSRunningApplication) -> [WindowSizeHistory.Entry] {
        guard let windows = visible(for: app), !windows.isEmpty else { return [] }
        let screens = NSScreen.screens.compactMap(\.cgDirectDisplayID)
        return WindowSizeHistory.snapshot(windows, displays: screens.map { (displayKey($0), CGDisplayBounds($0)) })
    }

    static func move(_ target: VisibleWindow, in windows: [AppWindow], to id: CGDirectDisplayID,
                     history: WindowSizeHistory) -> Bool {
        let screens = NSScreen.screens
        guard let screen = screens.first(where: { $0.cgDirectDisplayID == id }),
              let sourceBounds = target.display(in: displays),
              let source = screens.first(where: { $0.cgDirectDisplayID.map(CGDisplayBounds) == sourceBounds })
        else { return false }
        let bounds = CGDisplayBounds(id)
        let placement = WindowPlacement(bounds: bounds, frame: screen.frame, visibleFrame: screen.visibleFrame)
        guard let window = WindowPlacement.match(target, in: windows, id: { SpaceActivation.id(of: $0.element) }),
              window.element.value("AXFullScreen") as? Bool != true,
              let visible = visible(), visible.contains(target),
              !visible.contains(where: { $0.pid == target.pid && $0.isVisible(on: bounds) }),
              NSWorkspace.shared.frontmostApplication?.processIdentifier == target.pid else { return false }
        return window.move(to: placement, from: source.visibleFrame.size,
                           remembered: history.size(for: target, on: displayKey(id)))
    }

    static func minimize(_ windows: [AppWindow], all: Bool) {
        let visible = windows.filter { !$0.minimized }
        if all {
            for window in visible { window.minimize() }
        } else {
            (visible.first(where: \.focused) ?? visible.first)?.minimize()
        }
    }
}
