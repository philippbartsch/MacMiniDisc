import Foundation

/// Sprache der App: wie das System, Deutsch oder Englisch. macOS liest die Sprache einer App
/// beim Start aus `AppleLanguages` in ihren Einstellungen; denselben Eintrag schreibt auch
/// „Systemeinstellungen > Allgemein > Sprache & Region > Apps“. „System“ entfernt ihn, dann gilt
/// die Sprachreihenfolge von macOS. Eine neue Sprache gilt ab dem nächsten Start.
enum AppLanguage: String, CaseIterable, Identifiable {
    case system
    case german = "de"
    case english = "en"

    static let key = "AppleLanguages"

    var id: Self { self }

    /// Sprachnamen stehen in ihrer eigenen Sprache, „System“ in der Sprache der App.
    var label: String {
        switch self {
        case .system: String(localized: "System")
        case .german: "Deutsch"
        case .english: "English"
        }
    }

    /// Die Wahl, die in den Einstellungen der App steht (nicht der globale Wert).
    static func current(in defaults: UserDefaults = .standard, domain: String = appDomain) -> AppLanguage {
        guard let languages = defaults.persistentDomain(forName: domain)?[key] as? [String],
              let first = languages.first else { return .system }
        if first.hasPrefix("de") { return .german }
        if first.hasPrefix("en") { return .english }
        return .system
    }

    /// Speichert die Wahl; „System“ entfernt den Eintrag.
    func save(to defaults: UserDefaults = .standard) {
        switch self {
        case .system: defaults.removeObject(forKey: Self.key)
        case .german, .english: defaults.set([rawValue], forKey: Self.key)
        }
    }

    /// Die Lokalisierung, in der die App mit dieser Wahl startet.
    func resolvedLocalization(
        available: [String] = Bundle.main.localizations.filter { $0 != "Base" },
        systemLanguages: [String] = AppLanguage.systemLanguages
    ) -> String? {
        let preferences = self == .system ? systemLanguages : [rawValue]
        return Bundle.preferredLocalizations(from: available, forPreferences: preferences).first
    }

    /// Die Sprachreihenfolge von macOS, ohne die Wahl der App.
    static var systemLanguages: [String] {
        CFPreferencesCopyValue(key as CFString, kCFPreferencesAnyApplication, kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
            as? [String] ?? Locale.preferredLanguages
    }

    /// Die Lokalisierung, in der die App gerade läuft.
    static var running: String? { Bundle.main.preferredLocalizations.first }

    static var appDomain: String { Bundle.main.bundleIdentifier ?? "local.macminidisc.MacMiniDisc" }
}
