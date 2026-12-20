import AppKit
import SwiftUI

/// Helle Darstellung mit mehr Kontrast und weniger Weiß.
///
/// macOS 26 zeichnet in Hell Fenster, Titeltabelle und Einstellungen reinweiß, und Sekundärtext
/// (Schwarz mit 50 % Deckkraft) erreicht darauf nur knapp 4:1 Kontrast. MacMiniDisc legt in Hell
/// deshalb leicht getönte Grautöne unter die Flächen, zieht kräftigere Trennlinien und setzt
/// Sekundärtext dunkler. Jede Anpassung greift nur bei `colorScheme == .light`; in Dunkel bleibt
/// alles, wie das System es zeichnet. Akzentfarbe und Auswahl kommen weiter vom System.
enum Theme {
    /// Eine Farbe als sRGB-Wert, damit Tests den Kontrast nachrechnen können.
    struct Swatch: Equatable, CustomStringConvertible {
        let hex: UInt32

        init(_ hex: UInt32) { self.hex = hex }

        var red: Double { Double((hex >> 16) & 0xFF) / 255 }
        var green: Double { Double((hex >> 8) & 0xFF) / 255 }
        var blue: Double { Double(hex & 0xFF) / 255 }

        var color: Color { Color(.sRGB, red: red, green: green, blue: blue) }

        /// Relative Leuchtdichte nach WCAG 2.x.
        var luminance: Double {
            func linear(_ c: Double) -> Double { c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4) }
            return 0.2126 * linear(red) + 0.7152 * linear(green) + 0.0722 * linear(blue)
        }

        /// Schwarz mit der Deckkraft `alpha` auf dieser Farbe, so wie Text darauf erscheint.
        func blackOverlay(_ alpha: Double) -> Swatch {
            func channel(_ c: Double) -> UInt32 { UInt32((c * (1 - alpha) * 255).rounded()) }
            return Swatch(channel(red) << 16 | channel(green) << 8 | channel(blue))
        }

        var description: String { String(format: "#%06X", hex) }
    }

    /// Flächen, die in Hell getönt werden.
    enum Surface: CaseIterable {
        /// Fensterfläche: Kopf der Disc-Ansicht, leere Zustände, Einstellungen, Dialoge.
        case window
        /// Inhaltsfläche: Titeltabelle, etwas heller als das Fenster.
        case content
        /// Abgesetzte Leiste: Warteschlange unter der Tabelle, etwas dunkler.
        case panel

        var swatch: Swatch {
            switch self {
            case .window: Swatch(0xECECEF)
            case .content: Swatch(0xF5F5F7)
            case .panel: Swatch(0xE2E2E7)
            }
        }
    }

    /// Trennlinien in Hell. Das System nimmt Schwarz mit 10 % (auf Weiß etwa #E6E6E6).
    static let separator = Swatch(0xC4C4CA)

    /// Deckkraft von Sekundär- und Tertiärtext in Hell, bezogen auf die Textfarbe.
    /// Das System nimmt 50 % und 26 % Schwarz; hier sind es 85 % × 0,75 ≈ 64 % und 85 % × 0,55 ≈ 47 %.
    static let secondaryTextOpacity = 0.75
    static let tertiaryTextOpacity = 0.55
    /// Deckkraft der Textfarbe (`labelColor`) in Hell.
    static let labelOpacity = 0.85

    /// Kontrastverhältnis nach WCAG 2.x, 1…21.
    static func contrast(_ a: Swatch, _ b: Swatch) -> Double {
        let (light, dark) = a.luminance > b.luminance ? (a.luminance, b.luminance) : (b.luminance, a.luminance)
        return (light + 0.05) / (dark + 0.05)
    }

    /// Sekundärtext in Hell, wie er auf `surface` erscheint.
    static func secondaryText(on surface: Surface) -> Swatch {
        surface.swatch.blackOverlay(labelOpacity * secondaryTextOpacity)
    }

    /// Die getönte Farbe einer Fläche, oder `nil`, wenn die Darstellung unverändert bleibt (Dunkel).
    static func tint(_ surface: Surface, for scheme: ColorScheme) -> Swatch? {
        scheme == .light ? surface.swatch : nil
    }
}

/// Hintergrund einer Fläche: in Hell der getönte Grauton, in Dunkel der bisherige Stil
/// (nichts für Fenster und Tabelle, das Leistenmaterial für die Warteschlange).
struct SurfaceStyle: ShapeStyle {
    let surface: Theme.Surface

    func resolve(in environment: EnvironmentValues) -> AnyShapeStyle {
        if let tint = Theme.tint(surface, for: environment.colorScheme) {
            return AnyShapeStyle(tint.color)
        }
        return surface == .panel ? AnyShapeStyle(.bar) : AnyShapeStyle(Color.clear)
    }
}

/// Sekundär- und Tertiärtext, der in Hell dunkler ist. Er bleibt an die Textfarbe gebunden,
/// deshalb wird er in einer ausgewählten Zeile wie gewohnt hell.
struct ReadableTextStyle: ShapeStyle {
    let opacity: Double
    let system: HierarchicalShapeStyle

    func resolve(in environment: EnvironmentValues) -> AnyShapeStyle {
        environment.colorScheme == .light
            ? AnyShapeStyle(HierarchicalShapeStyle.primary.opacity(opacity))
            : AnyShapeStyle(system)
    }
}

extension ShapeStyle where Self == ReadableTextStyle {
    /// Wie `.secondary`, in Hell mit mehr Kontrast.
    static var readableSecondary: ReadableTextStyle {
        ReadableTextStyle(opacity: Theme.secondaryTextOpacity, system: .secondary)
    }

    /// Wie `.tertiary`, in Hell mit mehr Kontrast.
    static var readableTertiary: ReadableTextStyle {
        ReadableTextStyle(opacity: Theme.tertiaryTextOpacity, system: .tertiary)
    }
}

/// Trennlinie, die in Hell kräftiger ist; in Dunkel die normale `Divider`.
struct ThemedDivider: View {
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        Divider()
            .overlay(Theme.tint(.window, for: colorScheme) == nil ? Color.clear : Theme.separator.color)
    }
}

extension View {
    /// Legt in Hell die getönte Fläche darunter (auch unter Symbolleiste und Fensterränder).
    func themedBackground(_ surface: Theme.Surface) -> some View {
        background(SurfaceStyle(surface: surface))
    }

    /// Tabelle oder Formular ohne weiße Grundfläche: in Hell liegt die getönte Fläche darunter.
    /// Eine Tabelle zeigt dann statt Streifen Trennlinien zwischen den Zeilen, denn die weißen
    /// Streifen des Systems lassen sich nicht tönen. In Dunkel bleibt beides unverändert.
    func themedScrollBackground(_ surface: Theme.Surface) -> some View {
        modifier(ThemedScrollBackground(surface: surface))
    }
}

extension View {
    /// Zeilen eines Formulars in Hell auf der helleren Inhaltsfläche, damit sie sich vom
    /// getönten Fenster abheben. In Dunkel der Standard des Systems.
    func themedRowBackground() -> some View {
        modifier(ThemedRowBackground())
    }

    /// Symbolleiste des Fensters in Hell im Ton der Fensterfläche statt weiß.
    func themedToolbarBackground() -> some View {
        background { ToolbarTint() }
    }
}

private struct ThemedRowBackground: ViewModifier {
    @Environment(\.colorScheme) private var colorScheme

    func body(content: Content) -> some View {
        content.listRowBackground(Theme.tint(.content, for: colorScheme)?.color)
    }
}

/// Unsichtbar; setzt die Hintergrundfarbe der Symbolleiste nur in Hell. In Dunkel setzt sie
/// gar nichts, damit die Symbolleiste genau so bleibt, wie das System sie zeichnet.
private struct ToolbarTint: View {
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        if let tint = Theme.tint(.window, for: colorScheme) {
            Color.clear
                .toolbarBackground(tint.color, for: .windowToolbar)
                .toolbarBackgroundVisibility(.visible, for: .windowToolbar)
        } else {
            Color.clear
        }
    }
}

private struct ThemedScrollBackground: ViewModifier {
    let surface: Theme.Surface
    @Environment(\.colorScheme) private var colorScheme

    func body(content: Content) -> some View {
        let tinted = Theme.tint(surface, for: colorScheme) != nil
        content
            .scrollContentBackground(tinted ? .hidden : .automatic)
            .alternatingRowBackgrounds(tinted ? .disabled : .automatic)
            .background(SurfaceStyle(surface: surface))
    }
}
