import AppKit
import AudioCD
import SwiftUI

/// Wie es um die Audio-CD im Laufwerk des Mac steht, kurz gefasst für die Statusanzeige in der
/// Symbolleiste und ihre Details. Farben wie beim Player (`PlayerLink`): orange, solange gelesen
/// wird, grün bereit, blau beim Einlesen, rot bei einem Fehler.
enum CDLink: Equatable {
    /// Inhaltsverzeichnis und Dateien werden gelesen.
    case reading
    /// Namen und Cover werden gesucht (CD-Text, MusicBrainz).
    case lookingUp
    case ready
    /// Der Mac spielt die CD ab.
    case playing
    /// Titel werden eingelesen: laufender Titel und Anzahl.
    case importing(current: Int, total: Int)
    case ejecting
    case failed
    /// macOS lässt die App nicht auf Wechselmedien zugreifen.
    case accessDenied

    var label: String {
        switch self {
        case .reading: String(localized: "Liest CD …")
        case .lookingUp: String(localized: "Liest Infos …")
        case .ready: String(localized: "Bereit")
        case .playing: String(localized: "Spielt ab")
        case .importing(let current, let total): String(localized: "Liest Titel \(current) von \(total) ein")
        case .ejecting: String(localized: "Wird ausgeworfen …")
        case .failed: String(localized: "Lässt sich nicht lesen")
        case .accessDenied: String(localized: "Kein Zugriff")
        }
    }

    var color: Color {
        switch self {
        case .reading, .lookingUp, .ejecting: .orange
        case .ready, .playing: .green
        case .importing: .blue
        case .failed, .accessDenied: .red
        }
    }
}

extension AudioCDModel {
    /// Zustand für die Statusanzeige; `nil` ohne CD.
    var link: CDLink? {
        guard isPresent else { return nil }
        switch phase {
        case .failed: return .failed
        case .accessDenied: return .accessDenied
        case .reading: return .reading
        case .ready: break
        }
        if isEjecting { return .ejecting }
        if isImporting {
            let status = importStatus
            return .importing(current: status?.current ?? 1, total: status?.total ?? readingNumbers.count)
        }
        if isLookingUpNames { return .lookingUp }
        return player.state == .playing ? .playing : .ready
    }

    /// Kennung der CD bei MusicBrainz, aus dem Inhaltsverzeichnis. Auch der Playlist-Composer
    /// erkennt eine CD daran wieder.
    var discID: String? {
        content.flatMap { MusicBrainzDisc(toc: $0.toc) }?.id
    }

    /// Die Ausgabe bei MusicBrainz, deren Namen gelten.
    var selectedRelease: MusicBrainzRelease? {
        releases.first { $0.id == selectedReleaseID }
    }
}

/// Statusanzeige der Audio-CD in der Symbolleiste, gleich neben der des Players und genauso
/// gebaut: CD-Symbol und Leuchtdiode in der Farbe des Zustands, ohne Text. Erscheint nur, solange
/// eine Audio-CD im Laufwerk liegt; ein Klick zeigt die Details in einem Popover darunter.
struct CDStatusButton: View {
    @Environment(AppModel.self) private var model
    @State private var isShowingDetails = false

    var body: some View {
        Group {
            if let link = model.cd.link {
                Button {
                    isShowingDetails.toggle()
                } label: {
                    HStack(spacing: 7) {
                        Image(systemName: "opticaldisc")
                            .font(.system(size: 13))
                        StatusLED(color: link.color, isLit: true)
                    }
                }
                .buttonStyle(ToolbarButtonStyle(isActive: isShowingDetails))
                .help("\(CDDetails.title(model.cd)) · \(link.label) – Details zur CD")
                .accessibilityLabel("Audio-CD")
                .accessibilityValue(link.label)
                .popover(isPresented: $isShowingDetails, arrowEdge: .bottom) {
                    CDDetails()
                        .environment(model)
                }
            }
        }
        .onChange(of: model.cd.isPresent) {
            if !model.cd.isPresent { isShowingDetails = false }
        }
        #if DEBUG
        // Testhilfe für Bildschirmfotos: Details ohne Mausklick öffnen und schließen.
        .onReceive(DistributedNotificationCenter.default().publisher(for: Notification.Name("MacMiniDisc.debug.cdDetails"))) { _ in
            if model.cd.isPresent { isShowingDetails.toggle() }
        }
        #endif
    }
}

/// Details zur Audio-CD: Album, Interpret, Inhalt, woher die Namen stammen, die Ausgabe bei
/// MusicBrainz mit der Disc-ID und das Laufwerk. Darunter „CD zeigen“ und „Auswerfen“.
struct CDDetails: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    /// Album, ohne Namen „Audio-CD“.
    @MainActor
    static func title(_ cd: AudioCDModel) -> String {
        cd.album.isEmpty ? String(localized: "Audio-CD") : cd.album
    }

    var body: some View {
        let cd = model.cd
        let link = cd.link ?? .ready
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                thumbnail(cd.cover)
                VStack(alignment: .leading, spacing: 2) {
                    Text(Self.title(cd))
                        .font(.headline)
                        .lineLimit(2)
                    HStack(spacing: 6) {
                        Circle().fill(link.color).frame(width: 8, height: 8)
                        Text(link.label)
                            .foregroundStyle(.readableSecondary)
                    }
                }
            }

            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 5) {
                if !cd.artist.isEmpty {
                    row(String(localized: "Interpret"), cd.artist)
                }
                if cd.phase == .ready {
                    row(String(localized: "Inhalt"), "\(CDSummary.count(cd.tracks.count)) · \(formatDuration(cd.totalDuration))")
                    if cd.hasPreEmphasis {
                        row(String(localized: "Pre-Emphasis"), String(localized: "ja, wird beim Einlesen ausgeglichen"))
                    }
                    row(String(localized: "Namen"), CDSummary.sourceName(cd.namesSource))
                }
                if let release = cd.selectedRelease {
                    row(String(localized: "Ausgabe"), releaseText(release, in: cd))
                }
                if let id = cd.discID {
                    GridRow {
                        Text("Disc-ID").foregroundStyle(.readableSecondary)
                        if let url = URL(string: "https://musicbrainz.org/cdtoc/\(id)") {
                            Link(id, destination: url)
                                .font(.callout.monospaced())
                                .themedLink()
                                .lineLimit(1)
                                .truncationMode(.middle)
                                .help("Die CD bei MusicBrainz ansehen. Kennt MusicBrainz sie nicht, lässt sie sich dort eintragen.")
                        }
                    }
                }
                let cached = cd.cachedNumbers.count
                if cached > 0 {
                    row(String(localized: "Eingelesen"), String(localized: "\(CDSummary.count(cached)) im Zwischenspeicher"))
                }
                if let volume = cd.volume {
                    row(String(localized: "Laufwerk"), volume.drive.map { "\($0) (\(volume.bsdName))" } ?? volume.bsdName)
                }
            }
            .font(.callout)

            if let problem = cd.lookupProblem {
                VStack(alignment: .leading, spacing: 4) {
                    Text("MusicBrainz nicht erreichbar").fontWeight(.semibold)
                    Text(problem)
                        .foregroundStyle(.readableSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .font(.callout)
            }
            if case .failed(let message) = cd.phase {
                Text(message)
                    .font(.callout)
                    .foregroundStyle(.readableSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack {
                Button("CD zeigen") {
                    model.showCDPage()
                    dismiss()
                }
                Button("Auswerfen") {
                    model.ejectCD()
                    dismiss()
                }
                .disabled(cd.isImporting || cd.isEjecting)
                .help("Die CD aus dem Laufwerk auswerfen.")
                if cd.lookupProblem != nil {
                    Button("Erneut suchen") { cd.retryLookup() }
                        .disabled(cd.isLookingUpNames)
                }
            }
        }
        .padding(16)
        .frame(width: 320, alignment: .leading)
    }

    /// Kleines Cover vor dem Titel, ohne Cover das Symbol einer CD.
    @ViewBuilder
    private func thumbnail(_ image: NSImage?) -> some View {
        if let image {
            Image(nsImage: image)
                .resizable()
                .interpolation(.high)
                .aspectRatio(contentMode: .fill)
                .frame(width: 40, height: 40)
                .clipShape(RoundedRectangle(cornerRadius: 3))
                .overlay(RoundedRectangle(cornerRadius: 3).strokeBorder(.separator))
                .accessibilityHidden(true)
        } else {
            Image(systemName: "opticaldisc")
                .font(.title)
                .foregroundStyle(.readableSecondary)
                .frame(width: 40, height: 40)
                .accessibilityHidden(true)
        }
    }

    private func row(_ label: String, _ value: String) -> some View {
        GridRow {
            Text(label).foregroundStyle(.readableSecondary)
            Text(value)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    /// „2019 · DE“, bei mehreren Ausgaben mit „· 1 von 3“; Titel und Interpret stehen schon oben.
    private func releaseText(_ release: MusicBrainzRelease, in cd: AudioCDModel) -> String {
        var parts: [String] = []
        if !release.year.isEmpty { parts.append(release.year) }
        if !release.country.isEmpty { parts.append(release.country) }
        if release.mediumCount > 1 {
            parts.append(String(localized: "CD \(release.medium) von \(release.mediumCount)"))
        }
        if cd.releases.count > 1, let index = cd.releases.firstIndex(where: { $0.id == release.id }) {
            parts.append(String(localized: "\(index + 1) von \(cd.releases.count)"))
        }
        return parts.isEmpty ? release.title : parts.joined(separator: " · ")
    }
}
