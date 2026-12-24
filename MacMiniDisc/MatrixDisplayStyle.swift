import SwiftUI

/// Wie das Punktmatrix-Display im Mini-Player aussieht, gewählt unter Einstellungen > Darstellung.
/// Die Stile folgen MiniDisc-Geräten der 90er. „Automatisch“ nimmt in Hell und Retro das LCD und
/// in Dunkel die Leuchtanzeige; „Aus“ zeigt Titel und Zeit wie früher als normalen Text.
enum MatrixDisplayStyle: String, CaseIterable, Identifiable {
    case automatic
    case lcd
    case backlit
    case blue
    case vfd
    case led
    case off

    var id: Self { self }

    var label: String {
        switch self {
        case .automatic: String(localized: "Automatisch")
        case .lcd: "LCD"
        case .backlit: String(localized: "LCD mit Licht")
        case .blue: String(localized: "Blaues LCD")
        case .vfd: "VFD"
        case .led: String(localized: "Rote LED")
        case .off: String(localized: "Aus")
        }
    }

    /// Ein Satz zum Stil für die Einstellungen.
    var detail: String {
        switch self {
        case .automatic: String(localized: "In Hell und Retro ein graugrünes LCD, in Dunkel eine türkis leuchtende Anzeige (VFD).")
        case .lcd: String(localized: "Graugrünes LCD wie an tragbaren Recordern.")
        case .backlit: String(localized: "Bernsteinfarben beleuchtetes LCD wie an Kabelfernbedienungen.")
        case .blue: String(localized: "Blau beleuchtetes LCD mit hellen Punkten wie an späteren Portables und Autoradios.")
        case .vfd: String(localized: "Türkis leuchtende Anzeige (VFD) wie an MiniDisc-Decks.")
        case .led: String(localized: "Rot leuchtende LED-Punkte hinter getöntem Glas wie an Hi-Fi-Bausteinen.")
        case .off: String(localized: "Titel und Zeit als normaler Text, ohne Display.")
        }
    }

    /// Der Stil, der bei dieser Darstellung gezeichnet wird; `nil` heißt: kein Display.
    func look(for colorScheme: ColorScheme) -> MatrixDisplayLook? {
        switch self {
        case .automatic: colorScheme == .dark ? .vfd : .lcd
        case .lcd: .lcd
        case .backlit: .backlit
        case .blue: .blue
        case .vfd: .vfd
        case .led: .led
        case .off: nil
        }
    }

    /// Der gespeicherte Stil; ohne gültigen Eintrag „Automatisch“.
    static func current(in defaults: UserDefaults = .standard) -> MatrixDisplayStyle {
        defaults.string(forKey: SettingsKey.matrixDisplay).flatMap(MatrixDisplayStyle.init) ?? .automatic
    }
}

/// Ein gezeichneter Stil des Displays.
enum MatrixDisplayLook: CaseIterable {
    /// Reflektierendes LCD wie an tragbaren Recordern: dunkle Punkte auf graugrünem Grund.
    case lcd
    /// Hinterleuchtetes LCD wie an Kabelfernbedienungen: dunkle Punkte auf Bernstein.
    case backlit
    /// Negativ-LCD mit blauer Beleuchtung: helle Punkte auf Blau, das Licht scheint durch die Punkte.
    case blue
    /// Vakuum-Fluoreszenzanzeige wie an Heimdecks: türkis leuchtende Punkte auf Schwarz.
    case vfd
    /// LED-Punktmatrix hinter getöntem Glas: runde, rot leuchtende Punkte auf fast Schwarz.
    case led

    var palette: MatrixDisplayPalette {
        switch self {
        case .lcd:
            MatrixDisplayPalette(top: .init(0xA9B494), bottom: .init(0x97A383), lit: .init(0x1D261B),
                                 ghostOpacity: 0.08, shadowOpacity: 0.2, glows: false, backlight: nil, roundDots: false)
        case .backlit:
            MatrixDisplayPalette(top: .init(0xF2B356), bottom: .init(0xD98E2E), lit: .init(0x2A1503),
                                 ghostOpacity: 0.1, shadowOpacity: 0.16, glows: false, backlight: .init(0xFFD78C),
                                 roundDots: false)
        case .blue:
            MatrixDisplayPalette(top: .init(0x1B3F94), bottom: .init(0x112C70), lit: .init(0xE6F2FF),
                                 ghostOpacity: 0.07, shadowOpacity: 0, glows: false, backlight: .init(0x5C8BEB),
                                 roundDots: false)
        case .vfd:
            MatrixDisplayPalette(top: .init(0x0B1413), bottom: .init(0x070D0C), lit: .init(0x7CF6DA),
                                 ghostOpacity: 0.1, shadowOpacity: 0, glows: true, backlight: nil, roundDots: false)
        case .led:
            MatrixDisplayPalette(top: .init(0x1C0707), bottom: .init(0x100404), lit: .init(0xFF5A45),
                                 ghostOpacity: 0.12, shadowOpacity: 0, glows: true, backlight: nil, roundDots: true)
        }
    }
}

/// Farben eines Display-Stils. Als `Theme.Swatch`, damit Tests den Kontrast nachrechnen können.
struct MatrixDisplayPalette: Equatable {
    /// Grund oben und unten, ein leichter Verlauf.
    let top: Theme.Swatch
    let bottom: Theme.Swatch
    /// Leuchtende Punkte, Symbole und Balken.
    let lit: Theme.Swatch
    /// Deckkraft der unbeleuchteten Punkte, in der Farbe `lit`: Sie schimmern durch wie bei echten Anzeigen.
    let ghostOpacity: Double
    /// Schatten der Punkte auf dem Reflektor hinter dem Flüssigkristall; 0 heißt keiner.
    let shadowOpacity: Double
    /// Weicher Schein um leuchtende Punkte wie bei einer Leuchtanzeige.
    let glows: Bool
    /// Aufhellung in der Mitte wie von einer Hintergrundbeleuchtung.
    let backlight: Theme.Swatch?
    /// Runde Punkte wie bei LEDs statt eckiger.
    let roundDots: Bool
}
