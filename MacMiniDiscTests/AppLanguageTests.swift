import Foundation
import Testing
@testable import MacMiniDisc

@Suite("Sprache der App")
final class AppLanguageTests {
    let name = "local.macminidisc.tests.\(UUID().uuidString)"
    let defaults: UserDefaults

    init() {
        defaults = UserDefaults(suiteName: name)!
    }

    deinit {
        UserDefaults.standard.removePersistentDomain(forName: name)
        let file = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Preferences/\(name).plist")
        try? FileManager.default.removeItem(at: file)
    }

    @Test("Deutsch und Englisch schreiben AppleLanguages, System entfernt den Eintrag")
    func saveAndRead() {
        #expect(AppLanguage.current(in: defaults, domain: name) == .system)
        AppLanguage.english.save(to: defaults)
        #expect(defaults.persistentDomain(forName: name)?["AppleLanguages"] as? [String] == ["en"])
        #expect(AppLanguage.current(in: defaults, domain: name) == .english)
        AppLanguage.german.save(to: defaults)
        #expect(defaults.persistentDomain(forName: name)?["AppleLanguages"] as? [String] == ["de"])
        #expect(AppLanguage.current(in: defaults, domain: name) == .german)
        AppLanguage.system.save(to: defaults)
        #expect(defaults.persistentDomain(forName: name)?["AppleLanguages"] == nil)
        #expect(AppLanguage.current(in: defaults, domain: name) == .system)
    }

    @Test("Die Einstellung pro App aus den Systemeinstellungen wird erkannt")
    func systemSettingsPerApp() {
        defaults.set(["en-US"], forKey: "AppleLanguages")
        #expect(AppLanguage.current(in: defaults, domain: name) == .english)
        defaults.set(["fr"], forKey: "AppleLanguages")
        #expect(AppLanguage.current(in: defaults, domain: name) == .system)
    }

    @Test("Welche Sprache nach dem Start gilt")
    func resolved() {
        let available = ["de", "en"]
        #expect(AppLanguage.german.resolvedLocalization(available: available, systemLanguages: ["en-US", "de-DE"]) == "de")
        #expect(AppLanguage.english.resolvedLocalization(available: available, systemLanguages: ["de-DE"]) == "en")
        #expect(AppLanguage.system.resolvedLocalization(available: available, systemLanguages: ["en-US", "de-DE"]) == "en")
        #expect(AppLanguage.system.resolvedLocalization(available: available, systemLanguages: ["fr-FR", "de-DE"]) == "de")
        // Die App hat beide Sprachen.
        #expect(Set(Bundle.main.localizations).isSuperset(of: ["de", "en"]))
    }
}
