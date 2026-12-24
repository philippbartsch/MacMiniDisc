import AppKit

/// Darstellung der App: wie das System, immer hell oder immer dunkel. Gilt für alle Fenster
/// der App, auch Dialoge und das Über-Fenster.
enum AppAppearance: String, CaseIterable, Identifiable {
    case system
    case light
    /// Beiges Gehäuse und cremefarbenes Papier; für macOS eine helle Darstellung.
    case retro
    case dark

    var id: Self { self }

    var label: String {
        switch self {
        case .system: String(localized: "System")
        case .light: String(localized: "Hell")
        case .retro: String(localized: "Retro")
        case .dark: String(localized: "Dunkel")
        }
    }

    /// Ob die Fenster die Farben und den Zierrat von „Retro“ nehmen (`Theme.Variant`). „System“
    /// wechselt nur zwischen Hell und Dunkel.
    var usesRetroTheme: Bool { self == .retro }

    /// `nil` folgt der Einstellung des Systems.
    var nsAppearance: NSAppearance? {
        switch self {
        case .system: nil
        case .light, .retro: NSAppearance(named: .aqua)
        case .dark: NSAppearance(named: .darkAqua)
        }
    }

    /// Die gespeicherte Darstellung; ohne gültigen Eintrag „System“.
    static func current(in defaults: UserDefaults = .standard) -> AppAppearance {
        defaults.string(forKey: SettingsKey.appearance).flatMap(AppAppearance.init) ?? .system
    }

    /// Speichert die Darstellung, so wie es die Einstellungen über `@AppStorage` tun.
    func save(to defaults: UserDefaults = .standard) {
        defaults.set(rawValue, forKey: SettingsKey.appearance)
    }

    /// Wendet die Darstellung sofort auf alle Fenster an.
    @MainActor
    func apply() {
        NSApp.appearance = nsAppearance
    }
}
