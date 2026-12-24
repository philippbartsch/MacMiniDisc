import AppKit
import SwiftUI

/// Farben der drei Darstellungen Hell, Retro und Dunkel (`Theme.Variant`).
///
/// - **Hell:** mehr Kontrast und weniger Weiß. macOS 26 zeichnet in Hell Fenster, Titeltabelle und
///   Einstellungen reinweiß, und Sekundärtext (Schwarz mit 50 % Deckkraft) erreicht darauf nur knapp
///   4:1 Kontrast. MacMiniDisc legt deshalb leicht getönte Grautöne unter die Flächen, zieht
///   kräftigere Trennlinien und setzt Sekundärtext dunkler. Akzentfarbe und Auswahl kommen vom System.
/// - **Retro:** ein Gerät der 80er. Seitenleiste, Symbolleiste und Fußleisten sind das beige Gehäuse,
///   Titellisten und Kästen das helle Papier darin. Petrol steht für Auswahl und Bedienelemente
///   (`accent`), Orange für alles, was auf die MiniDisc geht (`Role.transfer`). Streifen,
///   Tastenkappen und Rillen zeichnet `RetroStyle.swift`.
/// - **Dunkel:** alles, wie das System es zeichnet.
///
/// Für macOS ist Retro eine helle Darstellung: `colorScheme` ist `.light` wie in Hell. Was sich
/// zwischen Hell und Retro unterscheidet, fragt deshalb `EnvironmentValues.themeVariant` ab.
enum Theme {
    /// Darstellung, in der eine Ansicht gerade zeichnet.
    enum Variant: CaseIterable {
        case light, retro, dark

        /// `usesRetro`: In den Einstellungen ist „Retro“ gewählt. In Dunkel zählt es nicht, etwa
        /// auf dem dunklen Cover im Kopf der Audio-CD.
        init(colorScheme: ColorScheme, usesRetro: Bool) {
            self = colorScheme == .dark ? .dark : usesRetro ? .retro : .light
        }
    }

    /// Eine Farbe als sRGB-Wert, damit Tests den Kontrast nachrechnen können.
    struct Swatch: Equatable, CustomStringConvertible {
        let hex: UInt32

        init(_ hex: UInt32) { self.hex = hex }

        var red: Double { Double((hex >> 16) & 0xFF) / 255 }
        var green: Double { Double((hex >> 8) & 0xFF) / 255 }
        var blue: Double { Double(hex & 0xFF) / 255 }

        var color: Color { Color(.sRGB, red: red, green: green, blue: blue) }
        var cgColor: CGColor { CGColor(srgbRed: red, green: green, blue: blue, alpha: 1) }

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

    /// Flächen, die in Hell und Retro getönt werden.
    enum Surface: CaseIterable {
        /// Fensterfläche: Kopf der Disc-Ansicht, leere Zustände, Einstellungen, Dialoge.
        case window
        /// Inhaltsfläche: Titeltabelle und Listen, am hellsten; in Retro Papier.
        case content
        /// Abgesetzte Leiste: Übertragungsleiste unter der Tabelle, Fuß des Playlist-Planers, am
        /// dunkelsten. In Dunkel das Leistenmaterial des Systems.
        case panel
        /// Gehäuse, nur in Retro getönt: Seitenleiste mit Mini-Player, Symbolleiste, Bedienfeld des
        /// Playlist-Planers. In Hell und Dunkel zeichnet sie das System.
        case chrome

        /// Die getönte Farbe der Fläche, oder `nil`, wenn das System sie zeichnet.
        func swatch(in variant: Variant) -> Swatch? {
            switch (variant, self) {
            case (.light, .window): Swatch(0xECECEF)
            case (.light, .content): Swatch(0xF5F5F7)
            case (.light, .panel): Swatch(0xE2E2E7)
            case (.light, .chrome): nil
            case (.retro, .window): Swatch(0xF1E9D9)
            case (.retro, .content): Swatch(0xFBF7ED)
            case (.retro, .panel), (.retro, .chrome): Swatch(0xD9CCB4)
            case (.dark, _): nil
            }
        }
    }

    /// Farben mit fester Bedeutung. In Retro aus der eigenen Palette und dunkel genug für kleinen
    /// Text, in Hell und Dunkel die Systemfarben.
    enum Role: CaseIterable {
        /// Was auf die MiniDisc geht: Warteschlange, „Übertragen“, Fortschritt, schraffierter Platz.
        case transfer
        /// Geht so nicht: passt nicht auf die Disc, fehlgeschlagen.
        case warning
        /// Fehler und Abbrechen; in Hell und Dunkel rot statt orange.
        case failure
        /// Noch nicht so weit oder nur ein Hinweis: CD fehlt, Datei fehlt, Lautheit begrenzt.
        case caution
        /// Fertig: übertragen, eingelesen, gesichert.
        case success

        /// Die Farbe in Retro.
        var retro: Swatch {
            switch self {
            case .transfer: Swatch(0xBF4A14)
            case .warning, .failure: Swatch(0xA81E2D)
            case .caution: Swatch(0x7A4D00)
            case .success: Swatch(0x1F6330)
            }
        }

        /// Die Farbe des Systems für Hell und Dunkel.
        var system: Color {
            switch self {
            case .transfer: .accentColor
            case .warning, .caution: .orange
            case .failure: .red
            case .success: .green
            }
        }
    }

    /// Petrol für Auswahl und Bedienelemente in Retro. `themedRoot()` setzt es als Tönung jedes
    /// Fensters; was die Akzentfarbe selbst zeichnet, nimmt `ShapeStyle.themedAccent`.
    static let accent = Swatch(0x1D6A70)
    /// Auswahl in Tabellen und Listen ohne Fokus in Retro (`themedSelection()`).
    static let inactiveSelection = Swatch(0xE2D8C3)

    /// Kante des Gehäuses in Retro: zwischen Seitenleiste, Leisten und Inhalt.
    static let edge = Swatch(0x8F8060)

    /// Trennlinie auf dieser Fläche, oder `nil` für die des Systems (Schwarz mit 10 %, auf Weiß
    /// etwa #E6E6E6).
    static func line(on surface: Surface, in variant: Variant) -> Swatch? {
        switch (variant, surface) {
        case (.light, _): Swatch(0xC4C4CA)
        case (.retro, .chrome), (.retro, .panel): edge
        case (.retro, .window), (.retro, .content): Swatch(0xCFC2A7)
        case (.dark, _): nil
        }
    }

    // Zierrat, nur in Retro (`RetroStyle.swift`).

    /// Streifen unter der Symbolleiste, von oben nach unten.
    static let stripes = [Swatch(0xE3A72F), Swatch(0xDB6B27), Swatch(0xB23A1E), Swatch(0x1D6A70)]

    /// Verlauf einer Tastenkappe von oben nach unten.
    struct KeyColors: Equatable {
        let top: Swatch
        let bottom: Swatch
    }

    static let key = KeyColors(top: Swatch(0xFCF8EE), bottom: Swatch(0xE8DDC6))
    static let transferKey = KeyColors(top: Swatch(0xD35821), bottom: Swatch(0xBD4612))
    static let destructiveKey = KeyColors(top: Swatch(0xFAE9E0), bottom: Swatch(0xEFCDC0))
    /// Rand und Sockel der Tasten, Rahmen der Kästen, Rillen: dunkles Braun, halb durchsichtig.
    static let keyEdge = Swatch(0x4B3A19)
    /// Papier unter den Kästen eines Formulars. macOS legt noch 3 % Schwarz darüber; zusammen kommt
    /// ungefähr der Ton von `Surface.content` heraus.
    static let formPaper = Swatch(0xFFFBF1)
    /// Blende um das Punktmatrix-Display.
    static let bezel = Swatch(0x2B251B)

    /// Deckkraft von Sekundär- und Tertiärtext in Hell und Retro, bezogen auf die Textfarbe.
    /// Das System nimmt 50 % und 26 % Schwarz; hier sind es 85 % × 0,75 ≈ 64 % und 85 % × 0,55 ≈ 47 %.
    static let secondaryTextOpacity = 0.75
    static let tertiaryTextOpacity = 0.55
    /// Deckkraft der Textfarbe (`labelColor`) in Hell und Retro.
    static let labelOpacity = 0.85

    /// Kontrastverhältnis nach WCAG 2.x, 1…21.
    static func contrast(_ a: Swatch, _ b: Swatch) -> Double {
        let (light, dark) = a.luminance > b.luminance ? (a.luminance, b.luminance) : (b.luminance, a.luminance)
        return (light + 0.05) / (dark + 0.05)
    }

    /// Sekundärtext in Hell und Retro, wie er auf der Farbe `background` erscheint.
    static func secondaryText(on background: Swatch) -> Swatch {
        background.blackOverlay(labelOpacity * secondaryTextOpacity)
    }

    /// Farbe einer Rolle, wo ein Stil nicht reicht (etwa im `Canvas`); sonst `RoleStyle`.
    static func color(_ role: Role, in variant: Variant) -> Color {
        variant == .retro ? role.retro.color : role.system
    }

    /// Farbe für Auswahl und Bedienelemente, wo ein Stil nicht reicht; sonst `themedAccent`.
    static func accentColor(in variant: Variant) -> Color {
        variant == .retro ? accent.color : .accentColor
    }
}

extension EnvironmentValues {
    /// In den Einstellungen ist „Retro“ gewählt; `themedRoot()` setzt es für jedes Fenster.
    @Entry var usesRetroTheme = false

    /// Darstellung, in der die Ansicht gerade zeichnet.
    var themeVariant: Theme.Variant {
        Theme.Variant(colorScheme: colorScheme, usesRetro: usesRetroTheme)
    }
}

extension View {
    /// An der Wurzel jedes Fensters: gibt die Auswahl „Retro“ aus den Einstellungen weiter und tönt
    /// dann die Bedienelemente des Systems petrol. Sheets, Popover und Symbolleiste erben beides.
    func themedRoot() -> some View {
        modifier(ThemedRoot())
    }
}

private struct ThemedRoot: ViewModifier {
    @AppStorage(SettingsKey.appearance) private var appearance: AppAppearance = .system

    func body(content: Content) -> some View {
        content
            .environment(\.usesRetroTheme, appearance.usesRetroTheme)
            .tint(appearance.usesRetroTheme ? Theme.accent.color : nil)
    }
}

/// Hintergrund einer Fläche: in Hell und Retro der getönte Ton. Wo das System zeichnet, nichts bzw.
/// für abgesetzte Leisten das Leistenmaterial.
struct SurfaceStyle: ShapeStyle {
    let surface: Theme.Surface

    func resolve(in environment: EnvironmentValues) -> AnyShapeStyle {
        if let tint = surface.swatch(in: environment.themeVariant) {
            return AnyShapeStyle(tint.color)
        }
        return surface == .panel ? AnyShapeStyle(.bar) : AnyShapeStyle(Color.clear)
    }
}

/// Sekundär- und Tertiärtext, der in Hell und Retro dunkler ist. Er bleibt an die Textfarbe gebunden,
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
    /// Wie `.secondary`, in Hell und Retro mit mehr Kontrast.
    static var readableSecondary: ReadableTextStyle {
        ReadableTextStyle(opacity: Theme.secondaryTextOpacity, system: .secondary)
    }

    /// Wie `.tertiary`, in Hell und Retro mit mehr Kontrast.
    static var readableTertiary: ReadableTextStyle {
        ReadableTextStyle(opacity: Theme.tertiaryTextOpacity, system: .tertiary)
    }
}

/// Farbe mit fester Bedeutung (`Theme.Role`): in Retro aus der eigenen Palette, sonst vom System.
struct RoleStyle: ShapeStyle {
    let role: Theme.Role

    func resolve(in environment: EnvironmentValues) -> AnyShapeStyle {
        if environment.themeVariant == .retro { return AnyShapeStyle(role.retro.color) }
        // `.tint` statt der festen Akzentfarbe: In einer ausgewählten Zeile wird es so wie gewohnt hell.
        return role == .transfer ? AnyShapeStyle(.tint) : AnyShapeStyle(role.system)
    }
}

extension ShapeStyle where Self == RoleStyle {
    static var transferTint: RoleStyle { RoleStyle(role: .transfer) }
    static var warningTint: RoleStyle { RoleStyle(role: .warning) }
    static var failureTint: RoleStyle { RoleStyle(role: .failure) }
    static var cautionTint: RoleStyle { RoleStyle(role: .caution) }
    static var successTint: RoleStyle { RoleStyle(role: .success) }
}

/// Akzentfarbe für selbst gezeichnete Elemente: in Retro petrol, sonst die des Systems.
struct AccentStyle: ShapeStyle {
    func resolve(in environment: EnvironmentValues) -> Color {
        Theme.accentColor(in: environment.themeVariant)
    }
}

extension ShapeStyle where Self == AccentStyle {
    static var themedAccent: AccentStyle { AccentStyle() }
}

/// Trennlinie, die in Hell kräftiger und in Retro warm getönt ist; in Dunkel die normale `Divider`.
struct ThemedDivider: View {
    /// Fläche, auf der die Linie liegt.
    var surface: Theme.Surface = .content
    @Environment(\.themeVariant) private var variant

    var body: some View {
        Divider()
            .overlay(Theme.line(on: surface, in: variant)?.color ?? Color.clear)
    }
}

extension View {
    /// Legt in Hell und Retro die getönte Fläche darunter (auch unter Symbolleiste und Fensterränder).
    func themedBackground(_ surface: Theme.Surface) -> some View {
        background(SurfaceStyle(surface: surface))
    }

    /// Tabelle oder Formular ohne weiße Grundfläche: in Hell und Retro liegt die getönte Fläche darunter.
    /// Eine Tabelle zeigt dann statt Streifen Trennlinien zwischen den Zeilen, denn die weißen
    /// Streifen des Systems lassen sich nicht tönen. In Dunkel bleibt beides unverändert.
    func themedScrollBackground(_ surface: Theme.Surface) -> some View {
        modifier(ThemedScrollBackground(surface: surface))
    }
}

extension View {
    /// Fortschrittsbalken und `.tint` darunter in Retro in der Farbe der Rolle statt petrol. In Hell
    /// und Dunkel bleibt die Tönung des Systems.
    func themedTint(_ role: Theme.Role) -> some View {
        modifier(ThemedTint(role: role))
    }

    /// Link in Retro petrol statt im Blau des Systems; die Tönung des Fensters übernimmt er nicht.
    func themedLink() -> some View {
        modifier(ThemedLink())
    }

    /// Knopf oder Menü ohne die petrol Tönung aus `themedRoot()`, also in der Textfarbe wie in Hell.
    func untinted() -> some View {
        tint(nil as Color?)
    }

    /// Symbolleiste (oder Titelleiste) des Fensters in Hell im Ton der Fensterfläche statt weiß, in
    /// Retro im Ton des Gehäuses. `retroOnly`: In Hell bleibt sie, wie das System sie zeichnet.
    func themedToolbarBackground(retroOnly: Bool = false) -> some View {
        background { ToolbarTint(retroOnly: retroOnly) }
    }
}

private struct ThemedTint: ViewModifier {
    let role: Theme.Role
    @Environment(\.themeVariant) private var variant

    func body(content: Content) -> some View {
        content.tint(variant == .retro ? role.retro.color : nil)
    }
}

private struct ThemedLink: ViewModifier {
    @Environment(\.themeVariant) private var variant
    @Environment(\.isEnabled) private var isEnabled

    func body(content: Content) -> some View {
        if variant == .retro {
            content.foregroundStyle(Theme.accent.color.opacity(isEnabled ? 1 : 0.45))
        } else {
            content
        }
    }
}

/// Unsichtbar; setzt die Hintergrundfarbe der Symbolleiste nur in Hell und Retro. In Dunkel setzt
/// sie gar nichts, damit die Symbolleiste genau so bleibt, wie das System sie zeichnet.
private struct ToolbarTint: View {
    let retroOnly: Bool
    @Environment(\.themeVariant) private var variant

    private var tint: Theme.Swatch? {
        if variant == .retro { return Theme.Surface.chrome.swatch(in: .retro) }
        return retroOnly ? nil : Theme.Surface.window.swatch(in: variant)
    }

    var body: some View {
        if let tint {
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
    @Environment(\.themeVariant) private var variant

    func body(content: Content) -> some View {
        let tinted = surface.swatch(in: variant) != nil
        content
            .scrollContentBackground(tinted ? .hidden : .automatic)
            .alternatingRowBackgrounds(tinted ? .disabled : .automatic)
            .background(SurfaceStyle(surface: surface))
    }
}
