import Foundation

/// Texts made in code follow the language chosen in the app at once. `String(localized:)` keeps the language the app was
/// started with until the next launch, so code uses `String(app:)`; SwiftUI's own texts follow the locale of the view.
enum AppStrings {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var state: (code: String, bundle: Bundle, locale: Locale) = ("", .main, .current)

    /// The language on screen ("fa", "en" …): one the app has texts for.
    static var language: String { now.code }

    static var now: (code: String, bundle: Bundle, locale: Locale) {
        lock.lock()
        defer { lock.unlock() }
        return state
    }

    /// Languages written from right to left, among those of the app.
    static func isRTL(_ code: String) -> Bool { code == "fa" }

    /// Whether a language was pinned when the app started, and the texts the system chose then.
    static let atLaunch = (pinned: UserDefaults.standard.string(forKey: "nameh.pinnedLanguage") != nil,
                           code: Bundle.main.preferredLocalizations.first ?? "en")

    /// The language of the texts when the app follows the system.
    static var systemLanguage: String {
        // The system's choice for the app was made with the pinned language: it is made again without it.
        guard atLaunch.pinned else { return atLaunch.code }
        return Bundle.preferredLocalizations(from: Bundle.main.localizations, forPreferences: Locale.preferredLanguages).first ?? "en"
    }

    /// The texts of one language.
    static func bundle(_ code: String) -> Bundle {
        Bundle.main.path(forResource: code, ofType: "lproj").flatMap(Bundle.init(path:)) ?? .main
    }

    static func use(_ code: String, locale: Locale) {
        let texts = bundle(code)
        lock.lock()
        defer { lock.unlock() }
        state = (code, texts, locale)
    }
}

extension String {
    /// A text in the app's language, now.
    init(app key: String.LocalizationValue) {
        let now = AppStrings.now
        self.init(localized: key, table: nil, bundle: now.bundle, locale: now.locale, comment: nil)
    }
}
