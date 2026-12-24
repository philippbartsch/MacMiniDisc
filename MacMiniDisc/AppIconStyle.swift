import AppKit

/// Welches App-Symbol MacMiniDisc im Dock zeigt: Klarglas (hell), Retro, das beige Gehäuse in den
/// Farben der Darstellung „Retro“, oder Rauchglas (dunkel). Die Einstellungen zeigen sie in dieser
/// Reihenfolge, wie die Darstellungen in `AppAppearance`.
///
/// Rauchglas ist das Symbol im App-Bundle (`AppIcon.icon`) und gilt überall, wo macOS das Symbol
/// selbst zeichnet: im Finder und im Dock, solange die App nicht läuft. Klarglas und Retro setzt die
/// App beim Start und beim Umschalten selbst ins Dock.
enum AppIconStyle: String, CaseIterable, Identifiable {
    case light
    case retro
    case dark

    var id: Self { self }

    var label: String {
        switch self {
        case .light: String(localized: "Hell")
        case .retro: String(localized: "Retro")
        case .dark: String(localized: "Dunkel")
        }
    }

    /// Name des randlosen Originals im Asset-Katalog, 1024 × 1024 Pixel.
    var artworkName: String {
        switch self {
        case .light: "AppIconHell"
        case .retro: "AppIconRetro"
        case .dark: "AppIconDunkel"
        }
    }

    /// Das randlose Original, ohne Form und Schatten.
    var artwork: NSImage? { NSImage(named: artworkName) }

    /// Das Symbol in der Form der System-Symbole, wie es das Dock zeigt.
    @MainActor
    var iconImage: NSImage? {
        if let cached = Self.iconCache[self] { return cached }
        guard let artwork, let image = IconShape.system.apply(to: artwork) else { return nil }
        Self.iconCache[self] = image
        return image
    }

    @MainActor private static var iconCache: [AppIconStyle: NSImage] = [:]

    /// Das gespeicherte Symbol; ohne gültigen Eintrag das dunkle.
    static func current(in defaults: UserDefaults = .standard) -> AppIconStyle {
        defaults.string(forKey: SettingsKey.appIcon).flatMap(AppIconStyle.init) ?? .dark
    }

    /// Speichert die Auswahl, so wie es die Einstellungen über `@AppStorage` tun.
    func save(to defaults: UserDefaults = .standard) {
        defaults.set(rawValue, forKey: SettingsKey.appIcon)
    }

    /// Zeigt das Symbol sofort im Dock. Für das dunkle gilt wieder das Symbol aus dem Bundle.
    @MainActor
    func apply() {
        NSApp.applicationIconImage = self == .dark ? nil : iconImage
        // Läuft gerade eine Übertragung, zeichnet das Dock den Fortschritt über das Symbol.
        NSApp.dockTile.display()
    }
}

/// Form und Schatten der App-Symbole von macOS, abgenommen von einem Symbol des Systems.
///
/// Ein Bild, das die App zur Laufzeit ins Dock setzt, bringt macOS nicht selbst in Form. Damit
/// Klarglas und Retro genauso groß und rund im Dock stehen wie die anderen Apps, legt `apply(to:)`
/// das randlose Bild in die Form eines System-Symbols, mit dessen Schatten.
struct IconShape {
    /// Kantenlänge in Pixeln, in der gerechnet wird.
    static let pixels = 1024
    /// Stärkster Schatten außerhalb der Form (Deckkraft 0…255); darüber beginnt die Kante.
    static let shadowAlpha = 48

    /// Wie weit jedes Pixel zur Form gehört, 0…255, Zeile für Zeile von oben.
    let coverage: [UInt8]
    /// Ganz deckender Bereich in Pixeln, von oben links gezählt.
    let opaque: CGRect
    /// Maske der Form für `CGContext.clip(to:mask:)`.
    private let mask: CGImage
    /// Das Vorbild in Schwarz: außen sein Schatten, innen deckend.
    private let shadow: CGImage

    /// Abgenommen vom Symbol der Notizen-App; fehlt sie, ein abgerundetes Quadrat im Raster von
    /// macOS (824 × 824 Pixel mit 100 Pixeln Rand).
    @MainActor static let system: IconShape = {
        let notes = "/System/Applications/Notes.app"
        if FileManager.default.fileExists(atPath: notes),
           let shape = IconShape(template: NSWorkspace.shared.icon(forFile: notes)) {
            return shape
        }
        let fallback = NSImage(size: NSSize(width: pixels, height: pixels), flipped: false) { rect in
            NSColor.black.setFill()
            NSBezierPath(roundedRect: rect.insetBy(dx: 100, dy: 100), xRadius: 185, yRadius: 185).fill()
            return true
        }
        return IconShape(template: fallback)!
    }()

    init?(template: NSImage) {
        let n = Self.pixels
        guard let context = Self.context() else { return nil }
        Self.draw(template, in: CGRect(x: 0, y: 0, width: n, height: n), on: context)
        // Schwarz mit der Deckkraft des Vorbilds
        context.setBlendMode(.sourceIn)
        context.setFillColor(.black)
        context.fill(CGRect(x: 0, y: 0, width: n, height: n))
        guard let shadow = context.makeImage(), let data = context.data else { return nil }

        let rgba = data.bindMemory(to: UInt8.self, capacity: n * n * 4)
        func alpha(_ x: Int, _ y: Int) -> UInt8 { rgba[(y * n + x) * 4 + 3] }
        // Die Form ist symmetrisch: ihr deckender Bereich reicht so weit wie die Mittelzeile und -spalte.
        let row = (0..<n).filter { alpha($0, n / 2) == 255 }
        let column = (0..<n).filter { alpha(n / 2, $0) == 255 }
        guard let minX = row.first, let maxX = row.last, let minY = column.first, let maxY = column.last else { return nil }

        let edge = 255 - Self.shadowAlpha
        let table = (0...255).map { UInt8(max(0, $0 - Self.shadowAlpha) * 255 / edge) }
        var coverage = [UInt8](repeating: 0, count: n * n)
        coverage.withUnsafeMutableBufferPointer { out in
            for i in 0..<(n * n) { out[i] = table[Int(rgba[i * 4 + 3])] }
        }
        guard maxX > minX, maxY > minY,
              let provider = CGDataProvider(data: Data(coverage) as CFData),
              let mask = CGImage(
                  width: n, height: n, bitsPerComponent: 8, bitsPerPixel: 8, bytesPerRow: n,
                  space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.none.rawValue),
                  provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent
              )
        else { return nil }
        self.coverage = coverage
        self.opaque = CGRect(x: minX, y: minY, width: maxX - minX + 1, height: maxY - minY + 1)
        self.mask = mask
        self.shadow = shadow
    }

    /// Legt `artwork` in die Form: Innen das Bild, an der Kante weich überblendet, außen der
    /// Schatten des Vorbilds.
    func apply(to artwork: NSImage) -> NSImage? {
        let n = Self.pixels
        let full = CGRect(x: 0, y: 0, width: n, height: n)
        guard let context = Self.context() else { return nil }
        context.draw(shadow, in: full)
        context.clip(to: full, mask: mask)
        // `opaque` zählt von oben, Core Graphics von unten
        let target = CGRect(x: opaque.minX, y: CGFloat(n) - opaque.maxY, width: opaque.width, height: opaque.height)
        Self.draw(artwork, in: target, on: context)
        guard let image = context.makeImage() else { return nil }
        return NSImage(cgImage: image, size: NSSize(width: 512, height: 512))
    }

    private static func context() -> CGContext? {
        let context = CGContext(
            data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: pixels * 4,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )
        context?.interpolationQuality = .high
        return context
    }

    private static func draw(_ image: NSImage, in rect: CGRect, on context: CGContext) {
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        image.draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1)
        NSGraphicsContext.restoreGraphicsState()
    }
}
