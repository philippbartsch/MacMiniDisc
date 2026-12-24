import AppKit
import SwiftUI
import Testing
@testable import MacMiniDisc

@Suite("Hell und Retro")
struct ThemeTests {
    /// Eine Fläche, die in Hell oder Retro getönt ist.
    struct Tinted: CustomTestStringConvertible {
        let variant: Theme.Variant
        let surface: Theme.Surface
        let swatch: Theme.Swatch

        var testDescription: String { "\(variant) \(surface) \(swatch)" }

        static let all: [Tinted] = Theme.Variant.allCases.flatMap { variant in
            Theme.Surface.allCases.compactMap { surface in
                surface.swatch(in: variant).map { Tinted(variant: variant, surface: surface, swatch: $0) }
            }
        }
    }

    private func retro(_ surface: Theme.Surface) throws -> Theme.Swatch {
        try #require(surface.swatch(in: .retro))
    }

    @Test("Kontrast nach WCAG: Schwarz auf Weiß 21:1, gleiche Farben 1:1")
    func contrastFormula() {
        let black = Theme.Swatch(0x000000), white = Theme.Swatch(0xFFFFFF)
        #expect(abs(Theme.contrast(black, white) - 21) < 0.01)
        #expect(Theme.contrast(white, black) == Theme.contrast(black, white))
        #expect(Theme.contrast(white, white) == 1)
        #expect(white.blackOverlay(0.5) == Theme.Swatch(0x808080))
    }

    @Test("Retro gilt nur, wenn es gewählt ist, und nie in Dunkel")
    func variant() {
        #expect(Theme.Variant(colorScheme: .light, usesRetro: false) == .light)
        #expect(Theme.Variant(colorScheme: .light, usesRetro: true) == .retro)
        #expect(Theme.Variant(colorScheme: .dark, usesRetro: false) == .dark)
        #expect(Theme.Variant(colorScheme: .dark, usesRetro: true) == .dark)

        var environment = EnvironmentValues()
        environment.colorScheme = .light
        #expect(environment.themeVariant == .light)
        environment.usesRetroTheme = true
        #expect(environment.themeVariant == .retro)
        environment.colorScheme = .dark
        #expect(environment.themeVariant == .dark)
    }

    // MARK: Hell und Dunkel

    @Test("Hell behält die Farben aus 0.6.0")
    func lightPalette() {
        #expect(Theme.Surface.window.swatch(in: .light) == Theme.Swatch(0xECECEF))
        #expect(Theme.Surface.content.swatch(in: .light) == Theme.Swatch(0xF5F5F7))
        #expect(Theme.Surface.panel.swatch(in: .light) == Theme.Swatch(0xE2E2E7))
        #expect(Theme.Surface.chrome.swatch(in: .light) == nil)
        for surface in Theme.Surface.allCases {
            #expect(Theme.line(on: surface, in: .light) == Theme.Swatch(0xC4C4CA))
        }
    }

    @Test("Dunkel wird nicht getönt")
    func darkPalette() {
        for surface in Theme.Surface.allCases {
            #expect(surface.swatch(in: .dark) == nil)
            #expect(Theme.line(on: surface, in: .dark) == nil)
        }
    }

    @Test("In Hell und Dunkel gelten die Farben des Systems", arguments: [Theme.Variant.light, .dark])
    func systemColors(variant: Theme.Variant) {
        #expect(Theme.accentColor(in: variant) == .accentColor)
        #expect(Theme.color(.transfer, in: variant) == .accentColor)
        #expect(Theme.color(.warning, in: variant) == .orange)
        #expect(Theme.color(.caution, in: variant) == .orange)
        #expect(Theme.color(.failure, in: variant) == .red)
        #expect(Theme.color(.success, in: variant) == .green)
    }

    // MARK: Lesbarkeit

    @Test("Sekundärtext erreicht auf jeder Fläche mindestens 4,5:1 (WCAG AA), Tertiärtext 3:1", arguments: Tinted.all)
    func textContrast(tinted: Tinted) {
        let background = tinted.swatch
        let secondary = Theme.contrast(Theme.secondaryText(on: background), background)
        #expect(secondary >= 4.5, "Sekundärtext auf \(background): \(secondary)")
        // Der Sekundärtext des Systems (Schwarz 50 %) bliebe darunter.
        #expect(Theme.contrast(background.blackOverlay(0.5), background) < 4.5)

        let tertiary = background.blackOverlay(Theme.labelOpacity * Theme.tertiaryTextOpacity)
        #expect(Theme.contrast(tertiary, background) >= 3, "Tertiärtext auf \(background)")
    }

    @Test("Flächen sind getönt statt weiß: Inhalt am hellsten, Leisten am dunkelsten",
          arguments: [Theme.Variant.light, .retro])
    func surfaces(variant: Theme.Variant) throws {
        let white = Theme.Swatch(0xFFFFFF)
        for surface in Theme.Surface.allCases {
            guard let swatch = surface.swatch(in: variant) else { continue }
            #expect(swatch.luminance < white.luminance * 0.95, "\(swatch) ist fast weiß")
            #expect(swatch.luminance > 0.6, "\(swatch) ist zu dunkel für eine helle Darstellung")
        }
        let content = try #require(Theme.Surface.content.swatch(in: variant))
        let window = try #require(Theme.Surface.window.swatch(in: variant))
        let panel = try #require(Theme.Surface.panel.swatch(in: variant))
        #expect(content.luminance > window.luminance)
        #expect(window.luminance > panel.luminance)
    }

    @Test("Trennlinien heben sich stärker ab als die des Systems (Schwarz 10 %)", arguments: Tinted.all)
    func separators(tinted: Tinted) throws {
        let line = try #require(Theme.line(on: tinted.surface, in: tinted.variant))
        #expect(Theme.contrast(line, tinted.swatch) > Theme.contrast(tinted.swatch.blackOverlay(0.1), tinted.swatch))
    }

    // MARK: Retro

    @Test("Alle Flächen in Retro sind beige: mehr Rot als Grün, mehr Grün als Blau", arguments: Theme.Surface.allCases)
    func beige(surface: Theme.Surface) throws {
        let swatch = try retro(surface)
        #expect(swatch.red > swatch.green)
        #expect(swatch.green > swatch.blue)
    }

    @Test("Seitenleiste und Leisten heben sich in Retro deutlich vom Inhalt ab, auch ohne die Kante dazwischen")
    func housing() throws {
        let chrome = try retro(.chrome)
        #expect(try retro(.panel) == chrome)
        // In Hell sind es zwischen Fenster und Tabelle 1,09:1.
        #expect(try Theme.contrast(chrome, retro(.content)) > 1.4)
        #expect(try Theme.contrast(chrome, retro(.window)) > 1.25)
        // Die Kante selbst ist auf beiden Seiten gut zu sehen.
        #expect(try Theme.contrast(Theme.edge, retro(.content)) >= 3)
        #expect(Theme.contrast(Theme.edge, chrome) >= 2)
    }

    @Test("Farben mit Bedeutung sind in Retro auf Papier als Text lesbar (4,5:1), überall als Symbol (3:1)",
          arguments: Theme.Role.allCases)
    func roles(role: Theme.Role) throws {
        #expect(Theme.color(role, in: .retro) == role.retro.color)
        #expect(try Theme.contrast(role.retro, retro(.content)) >= 4.5, "\(role)")
        for surface in Theme.Surface.allCases {
            #expect(try Theme.contrast(role.retro, retro(surface)) >= 3, "\(role) auf \(surface)")
        }
    }

    @Test("Warnung und Hinweis sind in Retro auf den Leisten auch als kleiner Text lesbar",
          arguments: [Theme.Role.warning, .failure, .caution, .success])
    func rolesOnHousing(role: Theme.Role) throws {
        #expect(try Theme.contrast(role.retro, retro(.panel)) >= 4.5, "\(role)")
    }

    @Test("Beschriftung der Tasten: dunkel auf heller Kappe, weiß auf „Übertragen“")
    func keys() {
        let white = Theme.Swatch(0xFFFFFF)
        for cap in [Theme.key.top, Theme.key.bottom] {
            #expect(Theme.contrast(cap.blackOverlay(Theme.labelOpacity), cap) >= 7)
        }
        for cap in [Theme.destructiveKey.top, Theme.destructiveKey.bottom] {
            #expect(Theme.contrast(Theme.Role.failure.retro, cap) >= 4.5)
        }
        // Verlauf: oben etwas heller, unten dunkler; in der Mitte liegt der Text.
        #expect(Theme.contrast(white, Theme.transferKey.top) >= 4)
        #expect(Theme.contrast(white, Theme.transferKey.bottom) >= 5)
    }

    @Test("Petrol: weißer Text auf der Auswahl ist lesbar, die Auswahl hebt sich vom Papier ab")
    func accent() throws {
        #expect(Theme.accentColor(in: .retro) == Theme.accent.color)
        #expect(Theme.contrast(Theme.Swatch(0xFFFFFF), Theme.accent) >= 4.5)
        #expect(try Theme.contrast(Theme.accent, retro(.content)) >= 4.5)
    }

    @Test("Auswahl ohne Fokus: Text und Sekundärtext bleiben lesbar, die Zeile hebt sich vom Papier ab")
    func inactiveSelection() throws {
        let selection = Theme.inactiveSelection
        #expect(Theme.contrast(selection.blackOverlay(Theme.labelOpacity), selection) >= 7)
        #expect(Theme.contrast(Theme.secondaryText(on: selection), selection) >= 4.5)
        // Auf Weiß erreicht die graue Auswahl des Systems (#DCDCDC) 1,37:1.
        #expect(try Theme.contrast(selection, retro(.content)) >= 1.25)
    }
}

@MainActor
@Suite("Auswahl in Tabellen und Listen in Retro")
struct RetroSelectionTests {
    private struct Probe: View {
        let usesRetro: Bool
        @State private var selection: Set<Int> = [1, 2]

        var body: some View {
            List(selection: $selection) {
                ForEach(0..<4, id: \.self) { Text(verbatim: "Titel \($0)") }
            }
            .themedSelection()
            .environment(\.usesRetroTheme, usesRetro)
        }
    }

    private func fills(in window: NSWindow) -> [Bool] {
        func tables(_ view: NSView) -> [NSTableView] {
            (view as? NSTableView).map { [$0] } ?? view.subviews.flatMap(tables)
        }
        guard let table = window.contentView.map(tables)?.first else { return [] }
        return (0..<table.numberOfRows).compactMap { row in
            table.rowView(atRow: row, makeIfNecessary: false).flatMap(RowSelectionFill.existing).map { !$0.isHidden }
        }
    }

    /// Das Fenster kommt nie auf den Bildschirm.
    @Test("Petrol liegt nur in Retro unter den ausgewählten Zeilen und verschwindet beim Umschalten")
    func fillsFollowSelection() async throws {
        let host = NSHostingView(rootView: Probe(usesRetro: true))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 300, height: 300), styleMask: [.titled],
                              backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: .aqua)
        window.contentView = host

        func settle(until done: () -> Bool) async throws {
            for _ in 0..<100 where !done() {
                host.layoutSubtreeIfNeeded()
                try await Task.sleep(for: .milliseconds(20))
            }
        }
        try await settle { fills(in: window) == [false, true, true, false] }
        #expect(fills(in: window) == [false, true, true, false])

        host.rootView = Probe(usesRetro: false)
        try await settle { fills(in: window).isEmpty }
        #expect(fills(in: window).isEmpty)
    }
}
