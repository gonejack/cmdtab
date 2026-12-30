import Foundation

/// Only visible document-sized windows count. Ignore status bars, floating tools and desktop elements.
enum WindowFilter {
    static func usable(_ size: CGSize) -> Bool {
        size.width >= 100 && size.height >= 100
    }

    static func isWindow(role: String?, subrole: String?, size: CGSize?, minimized: Bool) -> Bool {
        guard role == "AXWindow" else { return false }
        switch subrole {
        case "AXDesktop", "AXDesktopWindow", "AXFloatingWindow", "AXSystemFloatingWindow",
             "AXPictureInPictureWindow", "AXPanel", "AXTooltip", "AXPopover":
            return false
        default: break
        }
        return minimized || (size.map(usable) ?? (subrole == "AXStandardWindow"))
    }
}

/// AX includes minimized and off-Space windows. Quartz reports what's on screen now.
struct Recovery {
    enum Action: Equatable { case wait, done, restoreAll, restoreOne, raise, reopen }

    let restoreAll: Bool
    let openEmpty: Bool
    private var checkedEmpty = false
    private var triedRaise = false

    init(restoreAll: Bool, openEmpty: Bool) {
        self.restoreAll = restoreAll
        self.openEmpty = openEmpty
    }

    mutating func next(onScreen: Bool, minimized: Int, regular: Int) -> Action {
        if restoreAll && minimized > 0 { return .restoreAll }
        if onScreen { return .done }
        if minimized > 0 { return .restoreOne }
        if regular > 0 && !triedRaise {
            triedRaise = true
            return .raise
        }
        guard openEmpty else { return .done }
        if !checkedEmpty && !triedRaise {
            checkedEmpty = true
            return .wait
        }
        return .reopen
    }
}
