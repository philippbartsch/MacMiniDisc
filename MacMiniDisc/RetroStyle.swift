import SwiftUI

// Zierrat der Darstellung „Retro“: Farbstreifen, Tastenkappen, Fugen und Rillen im beigen Gehäuse.
// Farben und Flächen stehen in `Theme`. In Hell und Dunkel zeichnet nichts davon.

/// Zeigt seinen Inhalt nur in Retro; sonst bleibt die Stelle leer und nimmt keinen Platz ein.
struct RetroOnly<Content: View>: View {
    @Environment(\.themeVariant) private var variant
    @ViewBuilder var content: Content

    var body: some View {
        if variant == .retro { content }
    }
}

/// Vier Farbstreifen, wie sie in den 70ern und 80ern auf Hi-Fi-Geräten und Kassetten klebten. Sie
/// liegen da, wo das Gehäuse oben in den Inhalt übergeht. In einem Fenster im Hintergrund sind sie
/// blasser, so wie macOS dort auch die Symbolleiste zurücknimmt.
struct StripeBand: View {
    private static let lineHeight: CGFloat = 2
    static let height = lineHeight * CGFloat(Theme.stripes.count)

    @Environment(\.appearsActive) private var appearsActive

    var body: some View {
        VStack(spacing: 0) {
            ForEach(Theme.stripes, id: \.hex) { stripe in
                Rectangle().fill(stripe.color)
            }
        }
        .frame(height: Self.height)
        .opacity(appearsActive ? 1 : 0.55)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// Übergang vom Gehäuse zum Inhalt darunter: in Retro die Farbstreifen, sonst die normale
/// Trennlinie.
struct StripeDivider: View {
    @Environment(\.themeVariant) private var variant

    var body: some View {
        if variant == .retro {
            StripeBand()
        } else {
            ThemedDivider()
        }
    }
}

/// Obere Kante einer Leiste: in Retro eine Fuge im Gehäuse, eine dunkle Linie mit einer Lichtkante
/// darunter; sonst die normale Trennlinie.
struct HousingSeam: View {
    var body: some View {
        ThemedDivider(surface: .chrome)
            .overlay(alignment: .top) {
                RetroOnly {
                    Rectangle().fill(.white.opacity(0.5)).frame(height: 1).offset(y: 1)
                }
            }
            .accessibilityHidden(true)
    }
}

/// Eingefräste Rillen im Gehäuse, wie Lüftungsschlitze. Sie füllen den Platz neben den Tasten des
/// Mini-Players, an dem bei der Audio-CD der Lautstärkeregler sitzt.
struct HousingGrooves: View {
    var body: some View {
        VStack(spacing: 3) {
            ForEach(0..<4, id: \.self) { _ in
                VStack(spacing: 0) {
                    Rectangle().fill(Theme.keyEdge.color.opacity(0.4)).frame(height: 1)
                    Rectangle().fill(.white.opacity(0.55)).frame(height: 1)
                }
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// Tastenkappe in Retro, wie an einem Kassettendeck: oben heller als unten, eine Lichtkante oben und
/// darunter 1 pt Sockel. Gedrückt sinkt sie auf den Sockel.
struct KeyCap: View {
    enum Kind {
        case plain
        /// Orange, für „Übertragen“.
        case transfer
        /// Rötlich, für „Abbrechen“.
        case destructive

        var colors: Theme.KeyColors {
            switch self {
            case .plain: Theme.key
            case .transfer: Theme.transferKey
            case .destructive: Theme.destructiveKey
            }
        }
    }

    var kind: Kind = .plain
    var isPressed = false
    var isEnabled = true

    /// Um so viel rückt die Beschriftung mit der Kappe nach oben oder, gedrückt, nach unten.
    static func labelOffset(isPressed: Bool) -> CGFloat { isPressed ? 0.5 : -0.5 }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: ToolbarStyle.cornerRadius, style: .continuous)
        ZStack {
            shape.fill(Theme.keyEdge.color.opacity(isEnabled ? 0.6 : 0.3))
            shape
                .fill(LinearGradient(colors: [kind.colors.top.color, kind.colors.bottom.color],
                                     startPoint: isPressed ? .bottom : .top, endPoint: isPressed ? .top : .bottom))
                .overlay { shape.fill(.black.opacity(isPressed ? 0.08 : 0)) }
                .overlay {
                    // Lichtkante gleich innerhalb des Rands; an der gedrückten Taste fehlt sie.
                    shape.inset(by: 1)
                        .strokeBorder(LinearGradient(colors: [.white.opacity(kind == .transfer ? 0.35 : 0.9), .clear],
                                                     startPoint: .top, endPoint: .center), lineWidth: 1)
                        .opacity(isPressed ? 0 : 1)
                }
                .overlay { shape.strokeBorder(ToolbarStyle.stroke(.retro, enabled: isEnabled), lineWidth: 1) }
                .padding(isPressed ? .top : .bottom, 1)
        }
    }
}

/// Gruppiertes Formular, dessen Kästen in Retro Papier sind wie die der Seitenleiste. Die Zeilen
/// jedes Abschnitts stehen dazu in einem `PaperRows`. Sonst ein gewöhnliches gruppiertes `Form`.
///
/// Die Kästen zeichnet macOS selbst, als leichten Schatten auf dem, was darunter liegt; einfärben
/// lassen sie sich nicht (`listRowBackground` hat in einem gruppierten Formular keine Wirkung). Das
/// Papier liegt deshalb unter den Kästen, dort, wo die Zeilen jedes Abschnitts stehen.
struct PaperForm<Content: View>: View {
    /// Rand zwischen den Zeilen und der Kante ihres Kastens.
    private static var boxPadding: CGFloat { 10 }
    /// Rand zwischen Kasten und Formular.
    private static var boxInset: CGFloat { 20 }

    @ViewBuilder var content: Content

    var body: some View {
        Form { content }
            .formStyle(.grouped)
            .backgroundPreferenceValue(PaperRowBounds.self) { sections in
                GeometryReader { geometry in
                    ForEach(sections.keys.sorted(), id: \.self) { id in
                        paper(under: (sections[id] ?? []).map { geometry[$0] }, width: geometry.size.width)
                    }
                }
            }
    }

    private func paper(under rows: [CGRect], width: CGFloat) -> some View {
        let top = (rows.map(\.minY).min() ?? 0) - Self.boxPadding
        let bottom = (rows.map(\.maxY).max() ?? 0) + Self.boxPadding
        return RoundedRectangle(cornerRadius: 10, style: .continuous)
            .fill(Theme.formPaper.color)
            .frame(width: max(0, width - 2 * Self.boxInset), height: max(0, bottom - top))
            .offset(x: Self.boxInset, y: top)
    }
}

/// Die Zeilen eines Abschnitts in einem `PaperForm`; in Retro melden sie, wo sie stehen. Die
/// Abschnitte eines Formulars unterscheidet die Zeile im Quelltext.
struct PaperRows<Content: View>: View {
    private let id: Int
    private let content: Content
    @Environment(\.themeVariant) private var variant

    init(line: Int = #line, @ViewBuilder content: () -> Content) {
        id = line
        self.content = content()
    }

    var body: some View {
        Group { content }
            .anchorPreference(key: PaperRowBounds.self, value: .bounds) { variant == .retro ? [id: [$0]] : [:] }
    }
}

/// Lage der Zeilen je Abschnitt eines `PaperForm`; nur in Retro gefüllt.
private struct PaperRowBounds: PreferenceKey {
    static var defaultValue: [Int: [Anchor<CGRect>]] { [:] }

    static func reduce(value: inout [Int: [Anchor<CGRect>]], nextValue: () -> [Int: [Anchor<CGRect>]]) {
        value.merge(nextValue()) { $0 + $1 }
    }
}
