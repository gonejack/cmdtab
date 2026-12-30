import Foundation

enum AppLanguage: String, CaseIterable {
    case system
    case chinese = "zh-Hans"
    case english = "en"

    static var current: Self {
        get { UserDefaults.standard.string(forKey: "language").flatMap(Self.init(rawValue:)) ?? .system }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: "language") }
    }

    func resolved(preferences: [String] = Locale.preferredLanguages) -> Self {
        guard self == .system else { return self }
        for language in preferences {
            switch Locale.Language(identifier: language).languageCode?.identifier {
            case "zh": return .chinese
            case "en": return .english
            default: continue
            }
        }
        return .english
    }
}

struct Strings {
    private let bundle: Bundle

    init(_ language: AppLanguage) {
        let code = language.resolved().rawValue
        let directory = Bundle.main.url(forResource: code, withExtension: "lproj")
        bundle = directory.flatMap(Bundle.init(url:)) ?? .main
    }

    subscript(_ key: String) -> String {
        bundle.localizedString(forKey: key, value: nil, table: nil)
    }

    func windowCount(_ count: Int) -> String {
        count == 1 ? self["oneWindow"] : String(format: self["windowCount"], count)
    }
}
