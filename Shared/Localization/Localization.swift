import Foundation

/// The language the app shows. English strings in the code are the keys;
/// translations live in `<language>.lproj/Localizable.strings`.
///
/// The iPhone app has a picker in Settings. The Watch app and complications
/// follow the Watch's own language.
enum AppLanguage: String, CaseIterable, Identifiable {
    case system
    case english = "en"
    case simplifiedChinese = "zh-Hans"

    var id: String { rawValue }

    static let storageKey = "appLanguage"

    static var current: AppLanguage {
        AppLanguage(rawValue: store?.string(forKey: storageKey) ?? "") ?? .system
    }

    /// Widgets cannot see the app's own settings, so they read the copy that
    /// `shareWithWidgets` leaves in the App Group.
    private static let store = Bundle.main.bundlePath.hasSuffix(".appex")
        ? UserDefaults(suiteName: AppGroup.id) : UserDefaults.standard

    func shareWithWidgets() {
        UserDefaults(suiteName: AppGroup.id)?.set(self == .system ? nil : rawValue, forKey: Self.storageKey)
    }

    /// Each language is named in itself, so it can be found whatever is showing.
    var displayName: String {
        switch self {
        case .system: tr("Same as iPhone")
        case .english: "English"
        case .simplifiedChinese: "简体中文"
        }
    }

    var locale: Locale {
        self == .system ? .autoupdatingCurrent : Locale(identifier: rawValue)
    }

    /// Also tells the system, so the Health permission sheet text and date
    /// formats follow the choice from the next launch on.
    func apply() {
        let defaults = UserDefaults.standard
        if self == .system {
            defaults.removeObject(forKey: Self.storageKey)
            defaults.removeObject(forKey: "AppleLanguages")
        } else {
            defaults.set(rawValue, forKey: Self.storageKey)
            defaults.set([rawValue], forKey: "AppleLanguages")
        }
        shareWithWidgets()
    }
}

enum L10n {
    /// `tr` is called from any thread, so the cache is only touched under the lock.
    private static let lock = NSLock()
    private static var bundles: [String: Bundle] = [:]

    static var locale: Locale { AppLanguage.current.locale }

    /// Whether the app is showing Chinese, whatever region the phone is set to.
    static var isChinese: Bool {
        switch AppLanguage.current {
        case .simplifiedChinese: true
        case .english: false
        case .system: Bundle.main.preferredLocalizations.first?.hasPrefix("zh") ?? false
        }
    }

    /// The strings bundle for the chosen language, or nil for English, where
    /// the key already is the text.
    static var bundle: Bundle? {
        switch AppLanguage.current {
        case .system:
            return Bundle.main
        case .english:
            return nil
        case let language:
            return lock.withLock { () -> Bundle? in
                if let cached = bundles[language.rawValue] { return cached }
                guard let path = Bundle.main.path(forResource: language.rawValue, ofType: "lproj"),
                      let bundle = Bundle(path: path) else { return nil }
                bundles[language.rawValue] = bundle
                return bundle
            }
        }
    }
}

/// Translates an English string. Placeholders are always `%@` (pass numbers
/// already formatted as text); translations may reorder them as `%1$@`, `%2$@`.
func tr(_ key: String, _ arguments: String...) -> String {
    let format = L10n.bundle?.localizedString(forKey: key, value: key, table: nil) ?? key
    guard !arguments.isEmpty else { return format }
    return String(format: format, arguments: arguments)
}
