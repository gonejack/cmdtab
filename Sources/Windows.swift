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

    init?(_ element: AXUIElement, focused: AXUIElement?) throws {
        let keys = [kAXRoleAttribute, kAXSubroleAttribute, kAXMinimizedAttribute, kAXSizeAttribute,
                    kAXTitleAttribute, kAXPositionAttribute]
        var raw: CFArray?
        AXUIElementSetMessagingTimeout(element, 0.15)
        let result = AXUIElementCopyMultipleAttributeValues(element, keys as CFArray, [], &raw)
        if result == .invalidUIElement { return nil } // Closed while enumerating.
        guard result == .success, let fields = raw as? [AnyObject], fields.count == keys.count,
              let role = fields[0] as? String else { throw ReadError.unavailable }
        var size: CGSize?
        if CFGetTypeID(fields[3]) == AXValueGetTypeID() {
            var s = CGSize.zero
            if AXValueGetValue(fields[3] as! AXValue, .cgSize, &s) { size = s }
        }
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

    func raise() {
        if minimized { element.set(kAXMinimizedAttribute, kCFBooleanFalse) }
        element.set(kAXMainAttribute, kCFBooleanTrue)
        element.perform(kAXRaiseAction)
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

    static func onScreen(_ app: NSRunningApplication) -> Bool? {
        visible()?.contains { $0.pid == app.processIdentifier }
    }

    // Quartz returns front-to-back order and only windows on the currently visible Spaces.
    static func visible() -> [VisibleWindow]? {
        guard let entries = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements],
                                                       kCGNullWindowID) as? [[String: Any]] else { return nil }
        return entries.compactMap { entry in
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
    }

    static var displays: [CGRect] {
        NSScreen.screens.compactMap { screen in
            guard let id = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID
            else { return nil }
            return CGDisplayBounds(id)
        }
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
