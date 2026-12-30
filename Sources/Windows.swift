@preconcurrency import ApplicationServices
import AppKit

enum Access {
    static func allowed(for id: String? = nil, prompt: Bool = false) -> Bool {
        let options: [String: Any] = [
            kAXTrustedCheckOptionTargetBundleIdentifier as String: id ?? (kAXTrustedCheckTargetAllApplications as String),
            kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: prompt
        ]
        return AXIsProcessTrustedWithOptions(options as CFDictionary)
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
    let minimized: Bool
    let focused: Bool

    init?(_ element: AXUIElement, focused: AXUIElement?) throws {
        let keys = [kAXRoleAttribute, kAXSubroleAttribute, kAXMinimizedAttribute, kAXSizeAttribute, kAXTitleAttribute]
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
        guard let entries = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements],
                                                       kCGNullWindowID) as? [[String: Any]] else { return nil }
        return entries.contains { entry in
            guard entry[kCGWindowOwnerPID as String] as? pid_t == app.processIdentifier,
                  entry[kCGWindowLayer as String] as? Int == 0,
                  (entry[kCGWindowAlpha as String] as? CGFloat ?? 1) > 0.05,
                  let bounds = entry[kCGWindowBounds as String] as? [String: CGFloat],
                  let width = bounds["Width"], let height = bounds["Height"] else { return false }
            return WindowFilter.usable(CGSize(width: width, height: height))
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
