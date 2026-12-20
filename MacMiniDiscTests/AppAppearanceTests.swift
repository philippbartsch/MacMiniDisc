import AppKit
import Testing
@testable import MacMiniDisc

@MainActor
@Suite("Darstellung")
struct AppAppearanceTests {
    @Test("Wird gespeichert und beim Start wieder gelesen; ohne Eintrag gilt „System“")
    func savedAndRead() throws {
        let suite = "MacMiniDiscTests.Darstellung.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        #expect(AppAppearance.current(in: defaults) == .system)
        for appearance in AppAppearance.allCases {
            appearance.save(to: defaults)
            #expect(AppAppearance.current(in: defaults) == appearance)
        }
        defaults.set("lila", forKey: SettingsKey.appearance)
        #expect(AppAppearance.current(in: defaults) == .system)
    }

    @Test("Gilt sofort für die App")
    func applied() {
        let before = NSApp.appearance
        defer { NSApp.appearance = before }

        AppAppearance.dark.apply()
        #expect(NSApp.appearance?.name == .darkAqua)
        AppAppearance.light.apply()
        #expect(NSApp.appearance?.name == .aqua)
        AppAppearance.system.apply()
        #expect(NSApp.appearance == nil)
    }
}
