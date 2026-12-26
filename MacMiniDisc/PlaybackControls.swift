import NetMDKit
import SwiftUI

/// Was der Mini-Player über die Wiedergabe zeigt.
struct NowPlaying: Equatable {
    /// Name des Titels, „Titel 3“ ohne Namen, sonst der Zustand.
    let title: String
    /// Die Quelle vorn: „MiniDisc · Titel 2 · 1:05 / 3:54“, ohne Titel nur „MiniDisc“.
    let detail: String
    /// Position im Titel, 0…1, wenn bekannt.
    let progress: Double?

    /// - Parameters:
    ///   - track: Titel, der spielt oder pausiert ist (ab 0), sonst `nil`.
    ///   - elapsed: Position im Titel in Sekunden.
    ///   - duration: Länge des Titels in Sekunden.
    static func make(track: Int?, title: String?, elapsed: Int?, duration: Double?, isPaused: Bool,
                     hasDisc: Bool) -> NowPlaying {
        let source = String(localized: "MiniDisc")
        guard let track else {
            return NowPlaying(title: hasDisc ? String(localized: "Gestoppt") : String(localized: "Keine Disc"),
                              detail: source, progress: nil)
        }
        let name = (title ?? "").isEmpty ? String(localized: "Titel \(track + 1)") : title ?? ""
        var parts = [source, String(localized: "Titel \(track + 1)")]
        var progress: Double?
        if let elapsed {
            if let duration, duration > 0 {
                parts.append("\(formatDuration(Double(elapsed))) / \(formatDuration(duration))")
                progress = min(max(Double(elapsed) / duration, 0), 1)
            } else {
                parts.append(formatDuration(Double(elapsed)))
            }
        }
        if isPaused { parts.append(String(localized: "Pause")) }
        return NowPlaying(title: name, detail: parts.joined(separator: " · "), progress: progress)
    }

    /// Die Audio-CD: „Audio-CD · Titel 3 · 1:05 / 4:11“, im Stopp „Audio-CD · 10 Titel · 46:25“.
    static func cd(_ cd: MatrixDisplayContent.Input.CDPlayback) -> NowPlaying {
        let source = String(localized: "Audio-CD")
        guard let track = cd.track, cd.state != .stopped else {
            return NowPlaying(title: cd.album.isEmpty ? source : cd.album,
                              detail: [source, CDSummary.count(cd.trackCount), formatDuration(Double(cd.totalSeconds))]
                                  .joined(separator: " · "),
                              progress: nil)
        }
        var parts = [source, String(localized: "Titel \(track)"),
                     "\(formatDuration(Double(cd.elapsed))) / \(formatDuration(Double(cd.duration)))"]
        if cd.state == .paused { parts.append(String(localized: "Pause")) }
        return NowPlaying(title: cd.title.isEmpty ? String(localized: "Titel \(track)") : cd.title,
                          detail: parts.joined(separator: " · "),
                          progress: cd.duration > 0 ? min(max(Double(cd.elapsed) / Double(cd.duration), 0), 1) : nil)
    }
}

/// Kleiner Abspielknopf vorn in einer Titelzeile (MiniDisc- und CD-Seite): spielt den Titel,
/// beim laufenden Titel Pause.
struct TrackPlayButton: View {
    /// Nummer des Titels, wie die Tabelle sie zeigt (ab 1).
    let number: Int
    /// Dieser Titel spielt gerade.
    let isPlaying: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            // Ohne Kreis, dafür so groß, dass es sich vom Pfeil zum Aufklappen einer Gruppe abhebt.
            Image(systemName: isPlaying ? "pause.fill" : "play.fill")
                .font(.system(size: 12))
                .frame(width: 16, height: 16)
                .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .foregroundStyle(isPlaying ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
        .help(isPlaying ? String(localized: "Pause") : String(localized: "Titel \(number) abspielen"))
        .accessibilityLabel(isPlaying ? String(localized: "Pause") : String(localized: "Titel \(number) abspielen"))
    }
}

/// Mini-Player unten in der Seitenleiste: das Punktmatrix-Display (oder, wenn es aus ist, Titel
/// und Zeit als Text), darunter Zurück, Abspielen oder Pause, Stopp und Weiter, bei der Audio-CD
/// in derselben Zeile auch die Lautstärke. Die Zeit kommt
/// aus der Statusabfrage, die während der Wiedergabe jede Sekunde läuft und während einer
/// Übertragung ruht.
///
/// Liegt eine Audio-CD im Laufwerk, bedient er wahlweise die CD (`AppModel.playbackSource`): Das
/// Display zeigt dann „CD“ statt „MD“ und beginnt die erste Zeile mit „CD“, als Text steht
/// „Audio-CD“ vorn. Der Rechtsklick aufs Display wählt die Quelle auch von Hand.
struct MiniPlayer: View {
    @Environment(AppModel.self) private var model
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.themeVariant) private var variant
    @AppStorage(SettingsKey.matrixDisplay) private var displayStyle: MatrixDisplayStyle = .automatic
    /// Was das Display zeigt; ein Klick darauf schaltet weiter.
    @State private var displayPage = MatrixDisplayContent.Page.elapsed
    /// Wann die letzte Statusabfrage kam. Ab da zählt das Display die Zeit selbst weiter.
    @State private var statusDate = Date()

    var body: some View {
        let look = displayStyle.look(for: colorScheme)
        let hasKeys = variant == .retro
        // Die Tasten in Retro sind 3 pt höher als die Symbole sonst. Die Abstände darum sind
        // entsprechend knapper, damit der Mini-Player immer gleich hoch ist und der Seitenleiste
        // gleich viel Platz lässt (`WindowLayout.minHeight`).
        VStack(alignment: .leading, spacing: hasKeys ? 6 : 8) {
            Group {
                if let look {
                    MatrixDisplay(input: displayInput, statusDate: statusDate, look: look, hint: displayHint) {
                        displayPage = displayPage.next
                    }
                } else {
                    textInfo
                }
            }
            .contextMenu { displayStyleMenu }
            controls
        }
        .padding(.horizontal, look == nil ? 14 : 10)
        .padding(.top, hasKeys ? 9 : 10)
        .padding(.bottom, 10)
        .background(alignment: .top) {
            HousingSeam()
        }
        // Deckt in Retro ab, was in der Seitenleiste darunter durchscrollt.
        .themedBackground(.chrome)
        .onChange(of: model.deviceStatus) {
            statusDate = .now
        }
    }

    private var displayHint: String {
        let input = displayInput
        let click = input.transfer != nil && input.cd == nil
            ? String(localized: "Ein Klick aufs Display wechselt zwischen Fortschritt, Restzeit und Disc-Titel.")
            : String(localized: "Ein Klick aufs Display wechselt zwischen Zeit, Restzeit und Disc-Titel.")
        return click + " " + String(localized: "Ein Rechtsklick wählt den Stil des Displays.")
    }

    /// Rechtsklick aufs Display oder, wenn es aus ist, auf Titel und Zeit: mit Audio-CD die Quelle,
    /// dazu den Stil wählen wie unter Einstellungen > Darstellung, „Aus“ eingeschlossen.
    @ViewBuilder
    private var displayStyleMenu: some View {
        if model.cd.isPresent {
            Picker("Wiedergabe", selection: Binding {
                model.playbackSource
            } set: {
                model.choosePlaybackSource($0)
            }) {
                Text("MiniDisc").tag(PlaybackSource.minidisc)
                Text("Audio-CD").tag(PlaybackSource.cd)
            }
            .pickerStyle(.inline)
        }
        Picker("Display", selection: $displayStyle) {
            ForEach(MatrixDisplayStyle.allCases) { style in
                Text(style.label).tag(style)
            }
        }
        .pickerStyle(.inline)
    }

    /// Titel und Zeit als Text, wenn das Display aus ist. Die ganze Breite nimmt den Rechtsklick an.
    private var textInfo: some View {
        let now = nowPlaying
        let isCD = model.playbackSource == .cd
        let isActive = isCD ? model.cd.player.isActive : model.currentTrack != nil
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: isCD ? "opticaldisc.fill" : model.isPlaying ? "speaker.wave.2.fill" : "speaker.fill")
                    .foregroundStyle(isActive ? AnyShapeStyle(.tint) : AnyShapeStyle(.readableSecondary))
                    .frame(width: 18)
                VStack(alignment: .leading, spacing: 1) {
                    Text(now.title)
                        .font(.callout.weight(.medium))
                        .lineLimit(1)
                        .truncationMode(.middle)
                    if !now.detail.isEmpty {
                        Text(now.detail)
                            .font(.caption)
                            .foregroundStyle(.readableSecondary)
                            .monospacedDigit()
                            .lineLimit(1)
                    }
                }
            }
            .help(now.detail.isEmpty ? now.title : "\(now.title)\n\(now.detail)")

            if let progress = now.progress {
                ProgressView(value: progress)
                    .controlSize(.mini)
                    .accessibilityLabel("Position im Titel")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
    }

    /// Zurück, Abspielen oder Pause, Stopp und Weiter, links; bei der Audio-CD folgt in derselben
    /// Zeile die Lautstärke. Knöpfe und Abstände sind bei beiden Quellen gleich und Abspielen und
    /// Pause gleich breit: Beim Wechsel der Quelle oder zwischen Abspielen und Pause springt nichts,
    /// weder das Display in der Höhe noch ein Knopf zur Seite. In Retro sind es Tasten wie am
    /// Kassettendeck; ohne Lautstärkeregler füllen Rillen im Gehäuse den Platz daneben.
    private var controls: some View {
        // Nur für die CD: Die Lautstärke der MiniDisc lässt sich über USB nicht einstellen.
        let isCD = model.playbackSource == .cd
        let hasKeys = variant == .retro
        return HStack(spacing: hasKeys ? 4 : 12) {
            Group {
                Button { model.transport(.previous) } label: {
                    Label("Vorheriger Titel", systemImage: "backward.end.fill")
                }
                .help("Vorheriger Titel (⌥⌘←)")

                Button { model.transportToggle() } label: {
                    Group {
                        if model.sourceIsPlaying {
                            Label("Pause", systemImage: "pause.fill")
                        } else {
                            Label("Abspielen", systemImage: "play.fill")
                        }
                    }
                    // Feste Breite: Das Pause-Symbol ist schmaler als das Abspielsymbol.
                    .frame(width: 22)
                }
                .font(.title2)
                .help(playHelp)

                Button { model.transport(.stop) } label: {
                    Label("Stopp", systemImage: "stop.fill")
                }
                .help("Stopp (⌘.)")

                Button { model.transport(.next) } label: {
                    Label("Nächster Titel", systemImage: "forward.end.fill")
                }
                .help("Nächster Titel (⌥⌘→)")
            }
            .labelStyle(.iconOnly)
            .font(.title3)
            .disabled(!model.canControlSource)
            if isCD {
                volumeControl
                    .padding(.leading, hasKeys ? 8 : 0)
            } else if hasKeys {
                HousingGrooves()
                    .padding(.leading, 8)
            }
        }
        .modifier(TransportButtons())
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// Lautstärke der Audio-CD, die über den Mac spielt, rechts neben den Knöpfen. Die MiniDisc
    /// spielt im Player, ihre Lautstärke lässt sich über USB nicht einstellen (NetMD kennt keinen
    /// Befehl dafür); ist sie die Quelle, fehlt der Regler ganz.
    private var volumeControl: some View {
        let player = model.cd.player
        return HStack(spacing: 4) {
            Image(systemName: "speaker.wave.2.fill")
                .font(.caption2)
                .foregroundStyle(.readableSecondary)
                .accessibilityHidden(true)
            VolumeSlider(value: Binding { player.volume } set: { player.volume = CDPlayer.clamped($0) })
                .accessibilityLabel("Wiedergabelautstärke")
                .accessibilityValue(Text(player.volume, format: .percent.precision(.fractionLength(0))))
        }
        .help("Lautstärke der Audio-CD")
    }

    /// Die Leertaste wirkt nur in der Titeltabelle der MiniDisc.
    private var playHelp: String {
        switch (model.playbackSource, model.sourceIsPlaying) {
        case (.cd, true): String(localized: "Pause (Audio-CD)")
        case (.cd, false): String(localized: "Abspielen (Audio-CD)")
        case (.minidisc, true): String(localized: "Pause (Leertaste)")
        case (.minidisc, false): String(localized: "Abspielen (Leertaste)")
        }
    }

    private var displayInput: MatrixDisplayContent.Input {
        #if DEBUG
        if let scenario = MatrixDisplayDemo.scenario {
            return MatrixDisplayDemo.input(for: scenario, page: displayPage)
        }
        #endif
        return model.matrixDisplayInput(page: displayPage)
    }

    private var nowPlaying: NowPlaying {
        if model.playbackSource == .cd && model.cd.isPresent {
            return NowPlaying.cd(model.cdDisplayInput)
        }
        let track = model.currentTrack
        let discTrack = track.flatMap { index in model.disc?.tracks.first { $0.index == index } }
        let elapsed = model.deviceStatus?.time.map { $0.minute * 60 + $0.second }
        return NowPlaying.make(
            track: track,
            title: discTrack?.title,
            elapsed: track == nil ? nil : elapsed,
            duration: discTrack.map { Double($0.duration) / Double(framesPerSecond) },
            isPaused: model.deviceStatus?.state == .paused,
            hasDisc: model.disc != nil
        )
    }
}

/// Knöpfe des Mini-Players: in Retro Tasten, sonst Symbole ohne Rahmen.
private struct TransportButtons: ViewModifier {
    @Environment(\.themeVariant) private var variant

    func body(content: Content) -> some View {
        if variant == .retro {
            content.buttonStyle(TransportKeyStyle())
        } else {
            content.buttonStyle(.borderless)
        }
    }
}

/// Taste des Mini-Players in Retro. Alle vier sind gleich groß.
private struct TransportKeyStyle: ButtonStyle {
    static let size = CGSize(width: 27, height: 20)

    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(.primary.opacity(isEnabled ? 0.85 : 0.4))
            .offset(y: KeyCap.labelOffset(isPressed: configuration.isPressed))
            .frame(width: Self.size.width, height: Self.size.height)
            .background { KeyCap(isPressed: configuration.isPressed, isEnabled: isEnabled) }
            .contentShape(Rectangle())
    }
}

/// Lautstärkeregler von 0 bis 1 mit gedämpftem Knopf. Der Knopf des System-Reglers ist im
/// Dunkelmodus reinweiß und sticht neben den grauen Knöpfen des Mini-Players hervor; hier hat er
/// im Dunkelmodus deren Grau, im hellen Modus bleibt er weiß mit feinem Rand. Dahinter steckt ein
/// gewöhnlicher `NSSlider`: Bedienung, erster Klick ins inaktive Fenster und VoiceOver bleiben wie
/// beim System-Regler, nur das Zeichnen übernimmt `MutedSliderCell`.
private struct VolumeSlider: NSViewRepresentable {
    @Binding var value: Double

    func makeNSView(context: Context) -> NSSlider {
        let slider = MutedSlider(frame: .zero)
        slider.minValue = 0
        slider.maxValue = 1
        slider.doubleValue = value
        slider.isContinuous = true
        slider.controlSize = .mini
        slider.target = context.coordinator
        slider.action = #selector(Coordinator.changed(_:))
        slider.setContentHuggingPriority(.defaultLow, for: .horizontal)
        slider.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        slider.setAccessibilityLabel(String(localized: "Wiedergabelautstärke"))
        return slider
    }

    func updateNSView(_ slider: NSSlider, context: Context) {
        context.coordinator.value = $value
        if slider.doubleValue != value {
            slider.doubleValue = value
        }
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(value: $value)
    }

    @MainActor final class Coordinator: NSObject {
        var value: Binding<Double>

        init(value: Binding<Double>) {
            self.value = value
        }

        @objc func changed(_ sender: NSSlider) {
            value.wrappedValue = sender.doubleValue
        }
    }
}

private final class MutedSlider: NSSlider {
    override class var cellClass: AnyClass? {
        get { MutedSliderCell.self }
        set {}
    }
}

/// Zeichnet Spur und Knopf selbst: eine schmale Spur, links vom Knopf heller, und einen runden
/// Knopf, im Dunkelmodus im Grau der Knöpfe daneben.
private final class MutedSliderCell: NSSliderCell {
    private static let knobDiameter: CGFloat = 10
    private static let trackHeight: CGFloat = 3

    private var isDark: Bool {
        (controlView?.effectiveAppearance ?? NSAppearance.currentDrawing())
            .bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
    }

    /// Knopf so groß, wie er gezeichnet wird. Das Rechteck des System-Knopfs ist beim Mini-Regler
    /// 16 pt breit; der runde Knopf darin blieb deshalb bei 0 und bei voller Lautstärke 3 pt vor
    /// dem Ende der Spur stehen. AppKit rechnet auch Klicks und Ziehen über dieses Rechteck in den
    /// Wert um, Knopf und Mauszeiger bleiben also beisammen.
    override func knobRect(flipped: Bool) -> NSRect {
        let bar = barRect(flipped: flipped)
        let d = Self.knobDiameter
        let range = maxValue - minValue
        let fraction = range > 0 ? min(max((doubleValue - minValue) / range, 0), 1) : 0
        return NSRect(x: bar.minX + (bar.width - d) * fraction, y: bar.midY - d / 2, width: d, height: d)
    }

    override func drawBar(inside rect: NSRect, flipped: Bool) {
        let track = NSRect(x: rect.minX, y: rect.midY - Self.trackHeight / 2, width: rect.width, height: Self.trackHeight)
        let radius = Self.trackHeight / 2
        let base: NSColor = isDark ? .white : .black
        base.withAlphaComponent(0.15).setFill()
        NSBezierPath(roundedRect: track, xRadius: radius, yRadius: radius).fill()
        let knob = knobRect(flipped: flipped)
        var filled = track
        filled.size.width = max(knob.midX - track.minX, 0)
        base.withAlphaComponent(0.3).setFill()
        NSBezierPath(roundedRect: filled, xRadius: radius, yRadius: radius).fill()
    }

    override func drawKnob(_ knobRect: NSRect) {
        let d = Self.knobDiameter
        let circle = NSRect(x: knobRect.midX - d / 2, y: knobRect.midY - d / 2, width: d, height: d)
        let path = NSBezierPath(ovalIn: circle.insetBy(dx: 0.25, dy: 0.25))
        NSGraphicsContext.saveGraphicsState()
        let shadow = NSShadow()
        shadow.shadowColor = NSColor.black.withAlphaComponent(0.2)
        shadow.shadowBlurRadius = 1
        shadow.shadowOffset = NSSize(width: 0, height: -0.5)
        shadow.set()
        (isDark ? NSColor(white: 0.68, alpha: 1) : NSColor.white).setFill()
        path.fill()
        NSGraphicsContext.restoreGraphicsState()
        NSColor.black.withAlphaComponent(isDark ? 0.35 : 0.15).setStroke()
        path.lineWidth = 0.5
        path.stroke()
    }
}
