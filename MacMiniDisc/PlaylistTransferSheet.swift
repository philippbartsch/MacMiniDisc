import NetMDKit
import SwiftUI

/// „Auf die MiniDisc …“ im Playlist-Composer: ob die Playlist auf die eingelegte MiniDisc passt,
/// was noch fehlt, und „In die Warteschlange“ oder gleich „Übertragen“, in der Reihenfolge der
/// Playlist. Notizen bleiben weg; die Playlist bleibt danach im Composer.
struct PlaylistTransferSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let playlist: Playlist
    @State private var setsDiscTitle = true
    /// Schmaler als das Fenster des Planers, damit sich der Bogen links und rechts davon absetzt.
    static let width: CGFloat = PlaylistComposerView.width - 50
    @State private var isWorking = false
    @State private var errors: [String] = []

    var body: some View {
        let composer = model.composer
        let tracks = playlist.tracks
        let allReady = !tracks.isEmpty && tracks.allSatisfy(composer.isReady)
        let fit = model.discFit(for: playlist)
        let canTransfer = allReady && model.canUpload && !model.uploads.isCancelling && fit?.space.fits == true
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Text("„\(playlist.name)“ auf die MiniDisc")
                    .font(.system(size: 17, weight: .bold))
                    .lineLimit(2)
                Text(summary)
                    .font(.system(size: 12))
                    .foregroundStyle(.readableSecondary)
            }

            DiscFitBox(playlist: playlist, fit: fit)

            VStack(alignment: .leading, spacing: 0) {
                SheetSectionHeader(title: "Vorbereitung")
                ForEach(Array(preparation.enumerated()), id: \.offset) { index, row in
                    PreparationRowView(row: row)
                    if index < preparation.count - 1 { ThemedDivider() }
                }
            }

            VStack(alignment: .leading, spacing: 8) {
                SheetSectionHeader(title: "Auf der MiniDisc")
                let used = (fit?.trackCount ?? 0) > 0
                Toggle(isOn: Binding { setsDiscTitle && !used } set: { setsDiscTitle = $0 }) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text("„\(playlist.name)“ als Disc-Titel")
                        Group {
                            if let fit, fit.trackCount > 0 {
                                Text("Nur auf einer leeren Disc. Diese hat schon \(fit.trackCount) Titel.")
                            } else {
                                Text("Nur auf einer leeren Disc. Gruppen legt der Planer nicht an.")
                            }
                        }
                        .font(.system(size: 11))
                        .foregroundStyle(.readableSecondary)
                    }
                }
                .toggleStyle(.checkbox)
                .disabled(used)
            }

            if !errors.isEmpty {
                Label(errors.joined(separator: "\n"), systemImage: "exclamationmark.triangle.fill")
                    .font(.system(size: 11))
                    .foregroundStyle(.failureTint)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 0)

            Group {
                if allReady {
                    Text("„Übertragen“ startet sofort, „In die Warteschlange“ lässt die Titel dort warten. Die Playlist bleibt im Planer.")
                } else {
                    Text("Erst wenn alle Titel bereit sind, kommen sie in die Warteschlange. Fehlende CD-Titel sichert der Planer, sobald ihre CD im Laufwerk liegt.")
                }
            }
                .font(.system(size: 11))
                .foregroundStyle(.readableSecondary)
                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: 8) {
                Spacer()
                Button("Abbrechen") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("In die Warteschlange") { enqueue(transfer: false) }
                    .disabled(!allReady || isWorking)
                Button("Übertragen") { enqueue(transfer: true) }
                    .buttonStyle(ToolbarButtonStyle(isProminent: true))
                    .keyboardShortcut(.defaultAction)
                    .disabled(!canTransfer || isWorking)
                    .help(transferHelp(allReady: allReady, fit: fit))
            }
            .buttonStyle(ToolbarButtonStyle())
        }
        .padding(20)
        .frame(width: Self.width)
        .frame(minHeight: 460)
        .themedBackground(.window)
    }

    /// „8 Titel · 34:30 in SP · 1 Notiz wird übersprungen“.
    private var summary: String {
        let tracks = playlist.tracks
        var parts = [
            tracks.count == 1 ? String(localized: "1 Titel") : String(localized: "\(tracks.count) Titel"),
            String(localized: "\(formatMinutes(playlist.trackDuration)) in \(playlist.mode.label)"),
        ]
        let notes = playlist.entries.count - tracks.count
        if notes == 1 {
            parts.append(String(localized: "1 Notiz wird übersprungen"))
        } else if notes > 1 {
            parts.append(String(localized: "\(notes) Notizen werden übersprungen"))
        }
        return parts.joined(separator: " · ")
    }

    private func transferHelp(allReady: Bool, fit: PlaylistDiscFit?) -> String {
        if !allReady { return String(localized: "Erst wenn alle Titel bereit sind.") }
        if let reason = model.transferBlockedHelp { return reason }
        if fit?.space.fits == false { return String(localized: "Die Playlist passt nicht mehr auf die Disc.") }
        return String(localized: "Titel in die Warteschlange legen und gleich übertragen")
    }

    private func enqueue(transfer: Bool) {
        isWorking = true
        errors = []
        Task {
            let result = await model.enqueuePlaylist(playlist, discTitle: setsDiscTitle && (model.disc?.trackCount ?? 0) == 0,
                                                     transfer: transfer)
            isWorking = false
            switch result {
            case .success(let count):
                model.composer.showNotice(transfer
                    ? (count == 1 ? String(localized: "1 Titel wird übertragen") : String(localized: "\(count) Titel werden übertragen"))
                    : (count == 1 ? String(localized: "1 Titel in der Warteschlange") : String(localized: "\(count) Titel in der Warteschlange")))
                dismiss()
            case .failure(.files(let messages)):
                errors = messages
            case .failure(.notReady):
                errors = [String(localized: "Nicht alle Titel sind bereit.")]
            case .failure(.cannotTransfer):
                errors = [transferHelp(allReady: true, fit: model.discFit(for: playlist))]
            }
        }
    }

    // MARK: - Vorbereitung

    struct PreparationRow {
        enum State { case ready, missing, note }
        var icon: String
        var title: String
        var detail: String
        var state: State
        var stateText: String
    }

    /// Dateien zusammen, jede CD für sich, Notizen am Ende.
    private var preparation: [PreparationRow] {
        let composer = model.composer
        var rows: [PreparationRow] = []
        let files = playlist.entries.filter { $0.fileURL != nil }
        if !files.isEmpty {
            let missing = files.filter { !composer.isReady($0) }.count
            rows.append(PreparationRow(
                icon: "doc",
                title: files.count == 1 ? String(localized: "1 Datei") : String(localized: "\(files.count) Dateien"),
                detail: missing == 0 ? String(localized: "liegen auf dem Mac")
                    : String(localized: "\(missing) nicht mehr zu finden. Entferne sie oder lege sie zurück."),
                state: missing == 0 ? .ready : .missing,
                stateText: missing == 0 ? String(localized: "bereit") : String(localized: "Datei fehlt")))
        }
        var discOrder: [String] = []
        var discEntries: [String: [PlaylistEntry]] = [:]
        for entry in playlist.entries {
            guard let key = entry.cdKey else { continue }
            if discEntries[key.discID] == nil { discOrder.append(key.discID) }
            discEntries[key.discID, default: []].append(entry)
        }
        for discID in discOrder {
            let entries = discEntries[discID] ?? []
            let first = entries.first
            let album = first?.album.isEmpty == false ? first!.album : String(localized: "Audio-CD")
            let artist = first?.albumArtist.isEmpty == false ? first!.albumArtist : first?.artist ?? ""
            let saved = entries.filter(composer.isReady).count
            let isInserted = model.cd.discID == discID
            let detail: String
            if saved == entries.count {
                detail = entries.count == 1 ? String(localized: "1 Titel gesichert") : String(localized: "\(saved) Titel gesichert")
            } else if isInserted {
                detail = String(localized: "\(saved) von \(entries.count) Titeln gesichert. Der Rest wird gerade gesichert.")
            } else {
                detail = String(localized: "\(saved) von \(entries.count) Titeln gesichert. Lege die CD ein, der Rest geht von selbst.")
            }
            rows.append(PreparationRow(
                icon: "opticaldisc",
                title: artist.isEmpty ? album : "\(album) – \(artist)",
                detail: detail,
                state: saved == entries.count ? .ready : .missing,
                stateText: saved == entries.count ? String(localized: "bereit")
                    : isInserted ? String(localized: "wird gesichert") : String(localized: "CD fehlt")))
        }
        let notes = playlist.entries.filter(\.isNote)
        for note in notes {
            rows.append(PreparationRow(icon: "text.alignleft", title: note.title,
                                       detail: String(localized: "Notiz, kein Titel: wird übersprungen"),
                                       state: .note, stateText: "–"))
        }
        return rows
    }
}

/// Großbuchstaben in fester Breite, wie die Bereiche der Seitenleiste.
private struct SheetSectionHeader: View {
    let title: LocalizedStringKey

    var body: some View {
        Text(title)
            .textCase(.uppercase)
            .tracking(0.6)
            .font(.system(size: 10, weight: .bold, design: .monospaced))
            .foregroundStyle(.readableSecondary)
            .padding(.bottom, 6)
            .accessibilityAddTraits(.isHeader)
    }
}

private struct PreparationRowView: View {
    let row: PlaylistTransferSheet.PreparationRow

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: row.icon)
                .foregroundStyle(row.state == .missing ? AnyShapeStyle(.cautionTint) : AnyShapeStyle(.readableSecondary))
                .frame(width: 18)
            VStack(alignment: .leading, spacing: 1) {
                Text(row.title)
                    .italic(row.state == .note)
                    .lineLimit(1)
                Text(row.detail)
                    .font(.system(size: 11))
                    .foregroundStyle(.readableSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            Text(row.stateText)
                .font(.system(size: 11))
                .foregroundStyle(row.state == .ready ? AnyShapeStyle(.successTint)
                                 : row.state == .missing ? AnyShapeStyle(.cautionTint) : AnyShapeStyle(.readableSecondary))
                .lineLimit(1)
        }
        .padding(.vertical, 6)
    }
}

/// Kasten mit der Belegung der eingelegten Disc: belegt, Warteschlange, die Playlist, frei.
private struct DiscFitBox: View {
    @Environment(AppModel.self) private var model
    let playlist: Playlist
    let fit: PlaylistDiscFit?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let fit {
                let name = fit.discTitle.isEmpty ? String(localized: "die Disc") : String(localized: "„\(fit.discTitle)“")
                HStack(spacing: 8) {
                    Image(systemName: fit.space.fits ? "checkmark.circle" : "exclamationmark.triangle.fill")
                        .foregroundStyle(fit.space.fits ? .successTint : .warningTint)
                    Group {
                        if fit.space.fits {
                            Text("Passt auf \(name) in \(playlist.mode.label)")
                        } else {
                            Text("Passt nicht auf \(name)")
                        }
                    }
                    .lineLimit(1)
                    Spacer(minLength: 8)
                    Group {
                        if fit.space.fits {
                            Text("danach \(formatMinutes(frames: max(fit.space.framesLeftAfter, 0) * FreeTime.factor(playlist.mode))) frei")
                        } else if fit.space.framesLeftAfter < 0 {
                            Text("\(formatMinutes(frames: -fit.space.framesLeftAfter)) fehlen")
                        } else {
                            Text("zu viele Titel")
                        }
                    }
                    .font(.system(size: 12, design: .monospaced))
                    .foregroundStyle(.readableSecondary)
                    .lineLimit(1)
                    .fixedSize()
                }
                let used = Double(fit.usedFrames + fit.queuedFrames) / Double(framesPerSecond)
                let planned = Double(fit.space.frames - fit.queuedFrames) / Double(framesPerSecond)
                PlaylistCapacityBar(capacity: Double(fit.totalFrames) / Double(framesPerSecond), tracks: planned,
                                    notes: 0, fits: fit.space.fits, used: used, hatchTracks: true)
                VStack(alignment: .leading, spacing: 2) {
                    if fit.queuedFrames > 0 {
                        Text("\(formatMinutes(frames: fit.usedFrames)) belegt · \(formatMinutes(frames: fit.queuedFrames)) in der Warteschlange")
                    }
                    HStack(spacing: 12) {
                        if fit.queuedFrames == 0 {
                            Text("\(formatMinutes(frames: fit.usedFrames)) belegt")
                        }
                        Text("+ \(formatMinutes(frames: fit.space.frames - fit.queuedFrames)) aus der Playlist")
                            .foregroundStyle(.transferTint)
                        Spacer(minLength: 4)
                        Text("von \(formatMinutes(frames: fit.totalFrames))")
                    }
                }
                .font(.system(size: 11))
                .monospacedDigit()
                .foregroundStyle(.readableSecondary)
                .lineLimit(1)
            } else {
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "info.circle")
                        .foregroundStyle(.readableSecondary)
                    VStack(alignment: .leading, spacing: 2) {
                        if model.selectedDevice == nil {
                            Text("Kein MD-Gerät angeschlossen")
                        } else {
                            Text("Keine beschreibbare MiniDisc eingelegt")
                        }
                        Text("Die Titel warten dann in der Warteschlange, bis eine Disc bereitliegt.")
                            .font(.system(size: 11))
                            .foregroundStyle(.readableSecondary)
                    }
                }
            }
        }
        .padding(.vertical, 10)
        .padding(.horizontal, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            let shape = RoundedRectangle(cornerRadius: ToolbarStyle.cornerRadius)
            RetroOnly { shape.fill(SurfaceStyle(surface: .content)) }
            shape.strokeBorder(.primary.opacity(0.15), lineWidth: 1)
        }
    }
}
