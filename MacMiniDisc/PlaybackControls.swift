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
/// und Zeit als Text), darunter Zurück, Abspielen oder Pause, Stopp und Weiter. Die Zeit kommt
/// aus der Statusabfrage, die während der Wiedergabe jede Sekunde läuft und während einer
/// Übertragung ruht.
///
/// Liegt eine Audio-CD im Laufwerk, bedient er wahlweise die CD (`AppModel.playbackSource`): Das
/// Display zeigt dann „CD“ statt „MD“ und beginnt die erste Zeile mit „CD“, als Text steht
/// „Audio-CD“ vorn. Der Rechtsklick aufs Display wählt die Quelle auch von Hand.
struct MiniPlayer: View {
    @Environment(AppModel.self) private var model
    @Environment(\.colorScheme) private var colorScheme
    @AppStorage(SettingsKey.matrixDisplay) private var displayStyle: MatrixDisplayStyle = .automatic
    /// Was das Display zeigt; ein Klick darauf schaltet weiter.
    @State private var displayPage = MatrixDisplayContent.Page.elapsed
    /// Wann die letzte Statusabfrage kam. Ab da zählt das Display die Zeit selbst weiter.
    @State private var statusDate = Date()

    var body: some View {
        let look = displayStyle.look(for: colorScheme)
        VStack(alignment: .leading, spacing: 8) {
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
        .padding(.vertical, 10)
        .background(alignment: .top) {
            ThemedDivider()
        }
        .onChange(of: model.deviceStatus) {
            statusDate = .now
        }
    }

    private var displayHint: String {
        String(localized: "Ein Klick aufs Display wechselt zwischen Zeit, Restzeit und Disc-Titel.") + " "
            + String(localized: "Ein Rechtsklick wählt den Stil des Displays.")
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

    private var controls: some View {
        HStack(spacing: 18) {
            Button { model.transport(.previous) } label: {
                Label("Vorheriger Titel", systemImage: "backward.end.fill")
            }
            .help("Vorheriger Titel (⌥⌘←)")

            Button { model.transportToggle() } label: {
                if model.sourceIsPlaying {
                    Label("Pause", systemImage: "pause.fill")
                } else {
                    Label("Abspielen", systemImage: "play.fill")
                }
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
        .buttonStyle(.borderless)
        .font(.title3)
        .frame(maxWidth: .infinity)
        .disabled(!model.canControlSource)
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
