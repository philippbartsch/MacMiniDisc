import SwiftUI
import Testing
@testable import MacMiniDisc

@Suite("Helle Darstellung")
struct ThemeTests {
    @Test("Kontrast nach WCAG: Schwarz auf Weiß 21:1, gleiche Farben 1:1")
    func contrastFormula() {
        let black = Theme.Swatch(0x000000), white = Theme.Swatch(0xFFFFFF)
        #expect(abs(Theme.contrast(black, white) - 21) < 0.01)
        #expect(Theme.contrast(white, black) == Theme.contrast(black, white))
        #expect(Theme.contrast(white, white) == 1)
        #expect(white.blackOverlay(0.5) == Theme.Swatch(0x808080))
    }

    @Test("Sekundärtext erreicht auf jeder Fläche mindestens 4,5:1 (WCAG AA), Tertiärtext 3:1",
          arguments: Theme.Surface.allCases)
    func textContrast(surface: Theme.Surface) {
        let background = surface.swatch
        let secondary = Theme.contrast(Theme.secondaryText(on: surface), background)
        #expect(secondary >= 4.5, "Sekundärtext auf \(background): \(secondary)")
        // Der Sekundärtext des Systems (Schwarz 50 %) bliebe darunter.
        #expect(Theme.contrast(background.blackOverlay(0.5), background) < 4.5)

        let tertiary = background.blackOverlay(Theme.labelOpacity * Theme.tertiaryTextOpacity)
        #expect(Theme.contrast(tertiary, background) >= 3, "Tertiärtext auf \(background)")
    }

    @Test("Flächen sind getönt statt weiß: Tabelle am hellsten, Warteschlange am dunkelsten")
    func surfaces() {
        let white = Theme.Swatch(0xFFFFFF)
        for surface in Theme.Surface.allCases {
            #expect(surface.swatch.luminance < white.luminance * 0.95, "\(surface.swatch) ist fast weiß")
            #expect(surface.swatch.luminance > 0.6, "\(surface.swatch) ist zu dunkel für Hell")
        }
        #expect(Theme.Surface.content.swatch.luminance > Theme.Surface.window.swatch.luminance)
        #expect(Theme.Surface.window.swatch.luminance > Theme.Surface.panel.swatch.luminance)
    }

    @Test("Trennlinien heben sich stärker ab als die des Systems (Schwarz 10 %)",
          arguments: Theme.Surface.allCases)
    func separators(surface: Theme.Surface) {
        let background = surface.swatch
        #expect(Theme.contrast(Theme.separator, background) > Theme.contrast(background.blackOverlay(0.1), background))
    }

    @Test("Nur Hell wird getönt; Dunkel bleibt, wie das System es zeichnet")
    func onlyLight() {
        for surface in Theme.Surface.allCases {
            #expect(Theme.tint(surface, for: .light) == surface.swatch)
            #expect(Theme.tint(surface, for: .dark) == nil)
        }
    }
}
