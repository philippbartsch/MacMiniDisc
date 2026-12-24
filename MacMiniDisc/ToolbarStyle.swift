import SwiftUI

/// Technischer Look für Bedienelemente der Symbolleiste: kleiner Eckenradius, feiner Rahmen,
/// Schrift in fester Breite. Ersetzt die runden Glaskapseln, die macOS 26 sonst zeichnet. In Retro
/// sind es Tastenkappen (`KeyCap`), sonst flache Kästen.
/// Das Glas hinter dem Element schaltet `ToolbarItem(...).sharedBackgroundVisibility(.hidden)` ab.
/// Auch die Knöpfe im Kopf der Warteschlange nutzen ihn, damit sie dieselben Ecken haben.
enum ToolbarStyle {
    static let cornerRadius: CGFloat = 4
    static let height: CGFloat = 24
    static let horizontalPadding: CGFloat = 8
    /// Mindestbreite, damit Knöpfe nur mit Symbol fast quadratisch sind.
    static let minWidth: CGFloat = 30

    /// Rahmenfarbe; auch für die Kästen der Seitenleiste und das aufgeklappte Dropdown.
    static func stroke(_ variant: Theme.Variant, enabled: Bool = true) -> Color {
        switch variant {
        case .light: Color.black.opacity(enabled ? 0.22 : 0.10)
        case .retro: Theme.keyEdge.color.opacity(enabled ? 0.45 : 0.25)
        case .dark: Color.white.opacity(enabled ? 0.22 : 0.10)
        }
    }
}

/// Rahmen und Fläche eines Elements im technischen Look.
struct ToolbarBox: View {
    var isPressed = false
    var isEnabled = true
    var isProminent = false
    var isDestructive = false
    @Environment(\.themeVariant) private var variant

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: ToolbarStyle.cornerRadius, style: .continuous)
        if variant == .retro {
            // Die Hauptaktion leuchtet erst orange, wenn sie geht; vorher ist sie eine Taste wie die anderen.
            KeyCap(kind: isProminent && isEnabled ? .transfer : isDestructive ? .destructive : .plain,
                   isPressed: isPressed, isEnabled: isEnabled)
        } else if isProminent {
            shape
                .fill(Color.accentColor.opacity(isPressed ? 0.75 : 1))
                .overlay { shape.strokeBorder(Color.black.opacity(0.15), lineWidth: 1) }
        } else if isDestructive {
            // Leicht transparentes Rot: Der Hintergrund scheint durch.
            let base = variant == .dark ? 0.22 : 0.14
            shape
                .fill(Color.red.opacity(isPressed ? base + 0.14 : base))
                .overlay { shape.strokeBorder(Color.red.opacity(isEnabled ? 0.5 : 0.25), lineWidth: 1) }
        } else {
            shape
                .fill(fill)
                .overlay { shape.strokeBorder(ToolbarStyle.stroke(variant, enabled: isEnabled), lineWidth: 1) }
        }
    }

    private var fill: Color {
        let base = variant == .dark ? Color.white : Color.black
        return base.opacity(isPressed ? 0.14 : 0.05)
    }
}

/// Knopf im technischen Look. `isActive` zeichnet ihn gedrückt, solange etwa sein Dropdown offen ist.
/// `isProminent` füllt ihn mit der Akzentfarbe, in Retro orange, für die Hauptaktion („Übertragen“).
/// `isDestructive` färbt ihn leicht transparent rot, für „Abbrechen“.
struct ToolbarButtonStyle: ButtonStyle {
    var isActive = false
    var isProminent = false
    var isDestructive = false
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.themeVariant) private var variant

    func makeBody(configuration: Configuration) -> some View {
        let isPressed = configuration.isPressed || isActive
        let isKey = variant == .retro
        configuration.label
            .font(.system(size: 13))
            .foregroundStyle(labelStyle)
            // Eine Taste, die gerade nicht geht, behält ihre Kappe; nur die Beschriftung wird blass.
            .opacity(isKey && !isEnabled ? 0.45 : 1)
            .offset(y: isKey ? KeyCap.labelOffset(isPressed: isPressed) : 0)
            .padding(.horizontal, ToolbarStyle.horizontalPadding)
            .frame(minWidth: ToolbarStyle.minWidth, minHeight: ToolbarStyle.height, maxHeight: ToolbarStyle.height)
            .background {
                ToolbarBox(isPressed: isPressed, isEnabled: isEnabled,
                           isProminent: isProminent, isDestructive: isDestructive)
            }
            .contentShape(Rectangle())
            .opacity(isKey || isEnabled ? 1 : 0.45)
    }

    private var labelStyle: AnyShapeStyle {
        if isDestructive { return AnyShapeStyle(.failureTint) }
        // In Retro ist die Hauptaktion nur orange, solange sie geht (siehe `ToolbarBox`).
        let isFilled = isProminent && (variant != .retro || isEnabled)
        return isFilled ? AnyShapeStyle(.white) : AnyShapeStyle(.primary)
    }
}

/// Inhalt eines Auswahlknopfs im technischen Look: Wert in fester Breite, daneben ein kleiner Pfeil.
/// `reserve` nennt alle möglichen Werte; der Knopf ist so breit wie der längste und springt beim
/// Umschalten nicht.
struct ToolbarMenuLabel: View {
    let title: String
    var reserve: [String] = []

    var body: some View {
        HStack(spacing: 6) {
            ZStack(alignment: .leading) {
                ForEach(reserve, id: \.self) { Text($0).hidden() }
                Text(title)
            }
            .font(.system(size: 12, weight: .semibold, design: .monospaced))
            Image(systemName: "chevron.down")
                .font(.system(size: 8, weight: .bold))
                .foregroundStyle(.secondary)
        }
    }
}
