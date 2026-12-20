import SwiftUI

/// Technischer Look für Bedienelemente der Symbolleiste: kleiner Eckenradius, feiner Rahmen,
/// Schrift in fester Breite. Ersetzt die runden Glaskapseln, die macOS 26 sonst zeichnet.
/// Das Glas hinter dem Element schaltet `ToolbarItem(...).sharedBackgroundVisibility(.hidden)` ab.
/// Auch die Knöpfe im Kopf der Warteschlange nutzen ihn, damit sie dieselben Ecken haben.
enum ToolbarStyle {
    static let cornerRadius: CGFloat = 4
    static let height: CGFloat = 24
    static let horizontalPadding: CGFloat = 8
    /// Mindestbreite, damit Knöpfe nur mit Symbol fast quadratisch sind.
    static let minWidth: CGFloat = 30

    /// Rahmenfarbe; auch für das aufgeklappte Dropdown.
    static func stroke(_ colorScheme: ColorScheme, enabled: Bool = true) -> Color {
        let base = colorScheme == .dark ? Color.white : Color.black
        return base.opacity(enabled ? 0.22 : 0.10)
    }
}

/// Rahmen und Fläche eines Elements im technischen Look.
struct ToolbarBox: View {
    var isPressed = false
    var isEnabled = true
    var isProminent = false
    var isDestructive = false
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: ToolbarStyle.cornerRadius, style: .continuous)
        if isProminent {
            shape
                .fill(Color.accentColor.opacity(isPressed ? 0.75 : 1))
                .overlay { shape.strokeBorder(Color.black.opacity(0.15), lineWidth: 1) }
        } else if isDestructive {
            // Leicht transparentes Rot: Der Hintergrund scheint durch.
            let base = colorScheme == .dark ? 0.22 : 0.14
            shape
                .fill(Color.red.opacity(isPressed ? base + 0.14 : base))
                .overlay { shape.strokeBorder(Color.red.opacity(isEnabled ? 0.5 : 0.25), lineWidth: 1) }
        } else {
            shape
                .fill(fill)
                .overlay { shape.strokeBorder(ToolbarStyle.stroke(colorScheme, enabled: isEnabled), lineWidth: 1) }
        }
    }

    private var fill: Color {
        let base = colorScheme == .dark ? Color.white : Color.black
        return base.opacity(isPressed ? 0.14 : 0.05)
    }
}

/// Knopf im technischen Look. `isActive` zeichnet ihn gedrückt, solange etwa sein Dropdown offen ist.
/// `isProminent` füllt ihn mit der Akzentfarbe, für die Hauptaktion („Übertragen“).
/// `isDestructive` färbt ihn leicht transparent rot, für „Abbrechen“.
struct ToolbarButtonStyle: ButtonStyle {
    var isActive = false
    var isProminent = false
    var isDestructive = false
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13))
            .foregroundStyle(isProminent ? AnyShapeStyle(.white) : isDestructive ? AnyShapeStyle(.red) : AnyShapeStyle(.primary))
            .padding(.horizontal, ToolbarStyle.horizontalPadding)
            .frame(minWidth: ToolbarStyle.minWidth, minHeight: ToolbarStyle.height, maxHeight: ToolbarStyle.height)
            .background {
                ToolbarBox(isPressed: configuration.isPressed || isActive, isEnabled: isEnabled,
                           isProminent: isProminent, isDestructive: isDestructive)
            }
            .contentShape(Rectangle())
            .opacity(isEnabled ? 1 : 0.45)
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
