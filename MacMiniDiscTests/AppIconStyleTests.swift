import AppKit
import Testing
@testable import MacMiniDisc

@MainActor
@Suite("App-Symbol")
struct AppIconStyleTests {
    @Test("Wird gespeichert und beim Start wieder gelesen; ohne Eintrag gilt das dunkle")
    func savedAndRead() throws {
        let suite = "MacMiniDiscTests.AppSymbol.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        #expect(AppIconStyle.current(in: defaults) == .dark)
        for style in AppIconStyle.allCases {
            style.save(to: defaults)
            #expect(AppIconStyle.current(in: defaults) == style)
        }
        defaults.set("lila", forKey: SettingsKey.appIcon)
        #expect(AppIconStyle.current(in: defaults) == .dark)
    }

    @Test("Gleiche Reihenfolge wie die Darstellungen, ohne „System“")
    func orderedLikeAppearances() {
        let appearances = AppAppearance.allCases.filter { $0 != .system }.map(\.rawValue)
        #expect(AppIconStyle.allCases.map(\.rawValue) == appearances)
    }

    @Test("Alle Originale liegen randlos mit 1024 Pixeln im Asset-Katalog")
    func artworkExists() throws {
        for style in AppIconStyle.allCases {
            let image = try #require(style.artwork, "\(style.artworkName) fehlt")
            let pixels = image.representations.map(\.pixelsWide).max() ?? 0
            #expect(pixels == 1024, "\(style.artworkName): \(pixels) Pixel")
        }
    }

    @Test("Die Form der System-Symbole: Quadrat mit Rand und runden Ecken")
    func systemShape() {
        let shape = IconShape.system
        // macOS-Raster: 824 × 824 Pixel in 1024, mittig
        #expect(abs(shape.opaque.width - 824) <= 24)
        #expect(abs(shape.opaque.height - 824) <= 24)
        #expect(abs(shape.opaque.midX - 512) <= 8)
        let n = IconShape.pixels
        // Mitte gehört ganz zur Form, die Ecke des Quadrats nicht, der Schatten außen auch nicht
        #expect(shape.coverage[512 * n + 512] == 255)
        #expect(shape.coverage[Int(shape.opaque.minY) * n + Int(shape.opaque.minX)] < 128)
        #expect(shape.coverage[(Int(shape.opaque.maxY) + 8) * n + 512] == 0)
    }

    @Test("Dock-Bild in Symbolform: 1024 Pixel, Mitte deckend, Rand durchsichtig")
    func shapedIcon() throws {
        for style in AppIconStyle.allCases {
            let image = try #require(style.iconImage)
            let cg = try #require(image.cgImage(forProposedRect: nil, context: nil, hints: nil))
            #expect(cg.width == 1024 && cg.height == 1024)
            let rep = NSBitmapImageRep(cgImage: cg)
            #expect((rep.colorAt(x: 512, y: 512)?.alphaComponent ?? 0) > 0.99)
            #expect((rep.colorAt(x: 4, y: 512)?.alphaComponent ?? 1) < 0.01)
            #expect((rep.colorAt(x: 512, y: 4)?.alphaComponent ?? 1) < 0.01)
            // die Ecke der Form ist abgerundet, also nicht deckend
            let shape = IconShape.system.opaque
            #expect((rep.colorAt(x: Int(shape.minX) + 2, y: Int(shape.minY) + 2)?.alphaComponent ?? 1) < 0.5)
        }
    }

    @Test("Gilt sofort im Dock; „Dunkel“ zeigt wieder das Symbol aus dem Bundle")
    func applied() throws {
        defer { AppIconStyle.current().apply() }

        AppIconStyle.light.apply()
        let light = try #require(NSApp.applicationIconImage?.tiffRepresentation)
        AppIconStyle.retro.apply()
        let retro = try #require(NSApp.applicationIconImage?.tiffRepresentation)
        AppIconStyle.dark.apply()
        let dark = try #require(NSApp.applicationIconImage?.tiffRepresentation)
        #expect(light != dark)
        #expect(retro != dark)
        #expect(retro != light)
    }
}
