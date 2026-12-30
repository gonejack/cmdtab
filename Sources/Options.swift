import Foundation

enum Option: String, CaseIterable {
    case restoreAll, openEmpty, moveToDisplay, minimizePrevious, focusNext, windowSwitcher, minimizeHotkey
    case menuBar, paused

    var initial: Bool {
        switch self {
        case .restoreAll, .openEmpty, .windowSwitcher, .minimizeHotkey, .menuBar: true
        default: false
        }
    }

    var enabled: Bool {
        get { UserDefaults.standard.bool(forKey: rawValue) }
        nonmutating set { UserDefaults.standard.set(newValue, forKey: rawValue) }
    }

    static func register() {
        UserDefaults.standard.register(defaults: Dictionary(uniqueKeysWithValues: allCases.map { ($0.rawValue, $0.initial) }))
    }
}
