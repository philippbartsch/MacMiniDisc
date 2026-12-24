import AppKit
import SwiftUI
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

    @Test("„Retro“ steht zwischen Hell und Dunkel und wird unter diesem Namen gespeichert")
    func retro() throws {
        #expect(AppAppearance.allCases == [.system, .light, .retro, .dark])
        let suite = "MacMiniDiscTests.Darstellung.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set("retro", forKey: SettingsKey.appearance)
        #expect(AppAppearance.current(in: defaults) == .retro)
    }

    @Test("Jede Wahl führt zur passenden Darstellung; „System“ wechselt nur zwischen Hell und Dunkel")
    func variants() {
        // Was das System vorgibt, zählt nur ohne eigene Darstellung der App.
        func variant(_ appearance: AppAppearance, system: ColorScheme) -> Theme.Variant {
            let scheme: ColorScheme = switch appearance.nsAppearance?.name {
            case .aqua: .light
            case .darkAqua: .dark
            default: system
            }
            return Theme.Variant(colorScheme: scheme, usesRetro: appearance.usesRetroTheme)
        }
        #expect(variant(.system, system: .light) == .light)
        #expect(variant(.system, system: .dark) == .dark)
        for system in [ColorScheme.light, .dark] {
            #expect(variant(.light, system: system) == .light)
            #expect(variant(.retro, system: system) == .retro)
            #expect(variant(.dark, system: system) == .dark)
        }
    }

    @Test("Gilt sofort für die App")
    func applied() {
        let before = NSApp.appearance
        defer { NSApp.appearance = before }

        AppAppearance.dark.apply()
        #expect(NSApp.appearance?.name == .darkAqua)
        AppAppearance.light.apply()
        #expect(NSApp.appearance?.name == .aqua)
        AppAppearance.retro.apply()
        #expect(NSApp.appearance?.name == .aqua)
        AppAppearance.system.apply()
        #expect(NSApp.appearance == nil)
    }
}
