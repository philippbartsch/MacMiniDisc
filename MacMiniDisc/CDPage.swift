import AppKit
import AudioCD
import SwiftUI

/// Kurztexte zur CD für Seitenleiste und CD-Seite.
enum CDSummary {
    /// „10 Titel · 46:24“, beim Lesen „liest Infos …“, beim Einlesen „Lese Titel 3 von 8 · 45 %“.
    @MainActor
    static func sidebarDetail(_ cd: AudioCDModel) -> String {
        switch cd.phase {
        case .failed: return String(localized: "lässt sich nicht lesen")
        case .accessDenied: return String(localized: "kein Zugriff")
        case .reading, .ready: break
        }
        if let status = cd.importStatus {
            return String(localized: "Lese Titel \(status.current) von \(status.total) · \(Int(status.fraction * 100)) %")
        }
        if cd.phase == .reading || cd.isLookingUpNames { return String(localized: "liest Infos …") }
        return "\(count(cd.tracks.count)) · \(formatDuration(cd.totalDuration))"
    }

    static func count(_ n: Int) -> String {
        n == 1 ? String(localized: "1 Titel") : String(localized: "\(n) Titel")
    }

    /// Eine Ausgabe bei MusicBrainz: „Pornography – The Cure · 1986 · XE“, bei mehreren Medien
    /// mit „· CD 2 von 3“.
    static func release(_ release: MusicBrainzRelease) -> String {
        var parts = [release.artist.isEmpty ? release.title : "\(release.title) – \(release.artist)"]
        if !release.year.isEmpty { parts.append(release.year) }
        if !release.country.isEmpty { parts.append(release.country) }
        if release.mediumCount > 1 {
            parts.append(String(localized: "CD \(release.medium) von \(release.mediumCount)"))
        }
        return parts.joined(separator: " · ")
    }

    /// Woher die Namen stammen, ohne „Quelle:“, für die Details zur CD.
    static func sourceName(_ source: CDNames.Source?) -> String {
        switch source {
        case .cdText: String(localized: "CD-Text")
        case .musicBrainz: String(localized: "MusicBrainz")
        case .volume: String(localized: "macOS (wie im Finder)")
        case .manual: String(localized: "von Hand geändert")
        case nil: String(localized: "keine gefunden")
        }
    }

    /// Woher die Namen stammen.
    static func source(_ source: CDNames.Source?) -> String {
        switch source {
        case .cdText: String(localized: "Namen aus dem CD-Text")
        case .musicBrainz: String(localized: "Namen von MusicBrainz")
        case .volume: String(localized: "Namen von macOS (wie im Finder)")
        case .manual: String(localized: "Namen von Hand geändert")
        case nil: String(localized: "Keine Namen gefunden")
        }
    }
}

/// Die Audio-CD im Detailbereich: Album und Interpret, die Titel mit Häkchen und Namen (direkt
/// änderbar), ob die Auswahl auf die MiniDisc passt, und die Knöpfe zum Einlesen.
struct CDPage: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let cd = model.cd
        Group {
            if !cd.isPresent {
                ContentUnavailableView(
                    "Keine Audio-CD",
                    systemImage: "opticaldisc",
                    description: Text("Lege eine Audio-CD in das CD-Laufwerk des Mac. Sie erscheint dann in der Seitenleiste.")
                )
            } else {
                switch cd.phase {
                case .reading:
                    CDReadingView()
                case .failed(let message):
                    ContentUnavailableView {
                        Label("CD lässt sich nicht lesen", systemImage: "exclamationmark.triangle")
                    } description: {
                        Text(message)
                    } actions: {
                        rereadButton
                    }
                case .accessDenied:
                    ContentUnavailableView {
                        Label("Kein Zugriff auf die CD", systemImage: "lock")
                    } description: {
                        Text("macOS erlaubt MacMiniDisc nicht, Wechselmedien zu lesen. Das lässt sich unter Systemeinstellungen > Datenschutz & Sicherheit > Dateien und Ordner > MacMiniDisc > Wechselmedien ändern.")
                    } actions: {
                        Button("Systemeinstellungen öffnen") {
                            if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_FilesAndFolders") {
                                NSWorkspace.shared.open(url)
                            }
                        }
                        .untinted()
                        rereadButton
                    }
                case .ready:
                    content
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    private var rereadButton: some View {
        Button("Erneut lesen") { model.cd.reread() }
            .untinted()
    }

    private var content: some View {
        VStack(spacing: 0) {
            CDHeader()
                .padding(.horizontal, 20)
                .padding(.top, 16)
                .padding(.bottom, 12)
            CDActionBar()
                .padding(.horizontal, 20)
                .padding(.bottom, 12)
            CDTrackTable()
        }
    }
}

/// Die CD wird gelesen. Dauert das länger, wartet macOS meist auf die Antwort auf seine Rückfrage
/// nach dem Zugriff auf Wechselmedien (beim ersten Mal); dann steht ein Hinweis darunter.
private struct CDReadingView: View {
    @State private var isSlow = false

    var body: some View {
        VStack(spacing: 12) {
            ProgressView("Lese CD …")
            if isSlow {
                Text("Beim ersten Mal fragt macOS, ob MacMiniDisc auf Wechselmedien zugreifen darf. Ohne diesen Zugriff lässt sich die CD nicht lesen.")
                    .font(.callout)
                    .foregroundStyle(.readableSecondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 380)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task {
            try? await Task.sleep(for: .seconds(3))
            isSlow = true
        }
    }
}

/// Cover, Album, Interpret (direkt änderbar), Anzahl und Spielzeit, Herkunft der Namen.
private struct CDHeader: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        // Gleich hoch wie das Cover: Die Zeile mit Anzahl und Spielzeit steht an seiner Unterkante.
        HStack(alignment: .top, spacing: 16) {
            CDCover(image: model.cd.cover, isLoading: model.cd.isFetchingCover)
            details
                .frame(maxHeight: .infinity)
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private var details: some View {
        let cd = model.cd
        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    TextField("Album", text: Binding {
                        cd.album
                    } set: {
                        cd.album = $0
                        cd.markEdited()
                    })
                    .font(.title.bold())
                    .textFieldStyle(.plain)
                    .accessibilityLabel("Album")
                    TextField("Interpret", text: Binding {
                        cd.artist
                    } set: {
                        cd.artist = $0
                        cd.markEdited()
                    })
                    .font(.title3)
                    .textFieldStyle(.plain)
                    .foregroundStyle(.readableSecondary)
                    .accessibilityLabel("Interpret")
                }
                .disabled(cd.isImporting)
                Spacer(minLength: 12)
                if cd.isLookingUpNames {
                    HStack(spacing: 6) {
                        ProgressView().controlSize(.small)
                        Text("liest Infos …")
                            .foregroundStyle(.readableSecondary)
                    }
                }
            }
            Spacer(minLength: 0)
            HStack {
                HStack(spacing: 4) {
                    Text(summary)
                    if cd.hasPreEmphasis {
                        Text("· Pre-Emphasis")
                            .help("Diese CD ist mit angehobenen Höhen gemastert. MacMiniDisc senkt sie beim Einlesen wieder ab (De-Emphasis), wie ein CD-Spieler.")
                    }
                }
                Spacer()
                CDNamesSource()
            }
            .lineLimit(1)
            .font(.callout)
            .monospacedDigit()
            .foregroundStyle(.readableSecondary)
        }
    }

    /// „10 Titel · 46:24 · gewählt 9 Titel · 41:03“.
    private var summary: String {
        let cd = model.cd
        let all = "\(CDSummary.count(cd.tracks.count)) · \(formatDuration(cd.totalDuration))"
        let selected = cd.selectedTracks.count
        guard selected != cd.tracks.count else { return all }
        return String(localized: "\(all) · gewählt \(CDSummary.count(selected)) · \(formatDuration(cd.selectedDuration))")
    }
}

/// Das Cover aus dem Cover Art Archive von MusicBrainz, quadratisch mit kleinem Radius; ohne Cover
/// ein leeres Feld mit dem Symbol einer CD. Solange es lädt, dreht sich an Stelle des Symbols eine
/// Ladeanimation; ersetzt ein neues Cover ein altes, liegt sie abgedunkelt darüber. Ein Klick zeigt
/// das Cover groß in einem Pop-up daneben.
private struct CDCover: View {
    @Environment(AppModel.self) private var model
    let image: NSImage?
    let isLoading: Bool
    @State private var isEnlarged = false
    @Environment(\.colorScheme) private var colorScheme
    static let size: CGFloat = 96

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 4)
        ZStack {
            if let image {
                Image(nsImage: image)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fill)
            } else {
                shape.fill(.quaternary.opacity(0.5))
                if !isLoading {
                    Image(systemName: "opticaldisc")
                        .font(.system(size: 36, weight: .ultraLight))
                        .foregroundStyle(.tertiary)
                        .transition(.opacity)
                }
            }
            if isLoading {
                ZStack {
                    if image != nil {
                        Rectangle().fill(.black.opacity(0.45))
                    }
                    ProgressView()
                        // Über einem Cover hell auf dem abgedunkelten Bild.
                        .environment(\.colorScheme, image == nil ? colorScheme : .dark)
                }
                .transition(.opacity)
            }
        }
        .animation(.easeInOut(duration: 0.2), value: isLoading)
        .animation(.easeInOut(duration: 0.2), value: image == nil)
        .frame(width: Self.size, height: Self.size)
        .clipShape(shape)
        .overlay(shape.strokeBorder(.separator))
        .contentShape(shape)
        .onTapGesture { enlarge() }
        .pointerStyle(image == nil ? nil : PointerStyle.link)
        .help(image == nil ? "" : String(localized: "Cover aus dem Cover Art Archive von MusicBrainz. Klicken zum Vergrößern."))
        .accessibilityElement()
        .accessibilityLabel(isLoading ? "Cover wird geladen" : image == nil ? "Kein Cover" : "Cover")
        .accessibilityAddTraits(image == nil ? [] : .isButton)
        .accessibilityAction { enlarge() }
        .popover(isPresented: $isEnlarged, arrowEdge: .trailing) {
            CDCoverPopup()
                .environment(model)
        }
        .onChange(of: image == nil) {
            if image == nil { isEnlarged = false }
        }
        #if DEBUG
        // Testhilfe für Bildschirmfotos: das große Cover ohne Mausklick öffnen und schließen.
        .onReceive(DistributedNotificationCenter.default().publisher(for: Notification.Name("MacMiniDisc.debug.cdCover"))) { _ in
            if isEnlarged { isEnlarged = false } else { enlarge() }
        }
        #endif
    }

    private func enlarge() {
        guard image != nil else { return }
        isEnlarged = true
    }
}

/// Das Cover groß im Pop-up neben dem kleinen. Es zeigt sofort das Bild aus dem Kopf (500 Pixel)
/// und tauscht es gegen die Fassung mit 1200 Pixeln, sobald die geladen ist. Ein Klick aufs Bild,
/// Escape oder ein Klick daneben schließt es.
struct CDCoverPopup: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    /// Längere Seite des Bildes im Pop-up, in Punkt.
    static let side: CGFloat = 440

    var body: some View {
        let cd = model.cd
        if let image = cd.largeCover ?? cd.cover {
            let size = Self.fitting(image.size)
            let shape = RoundedRectangle(cornerRadius: 4)
            Image(nsImage: image)
                .resizable()
                .interpolation(.high)
                .aspectRatio(contentMode: .fit)
                .frame(width: size.width, height: size.height)
                .clipShape(shape)
                .overlay(shape.strokeBorder(.separator))
                .padding(10)
                .contentShape(Rectangle())
                .onTapGesture { dismiss() }
                .accessibilityElement()
                .accessibilityLabel(coverLabel(cd))
                .task(id: cd.cover == nil) { await cd.loadLargeCover() }
        }
    }

    /// „Cover: Nachtfahrt – Die Lichter“.
    private func coverLabel(_ cd: AudioCDModel) -> String {
        let title = [cd.album, cd.artist].filter { !$0.isEmpty }.joined(separator: " – ")
        return title.isEmpty ? String(localized: "Cover") : String(localized: "Cover: \(title)")
    }

    /// Größe des Bildes im Pop-up: die längere Seite `side`, das Seitenverhältnis wie im Bild.
    static func fitting(_ size: CGSize) -> CGSize {
        guard size.width > 0, size.height > 0 else { return CGSize(width: side, height: side) }
        let scale = side / max(size.width, size.height)
        return CGSize(width: (size.width * scale).rounded(), height: (size.height * scale).rounded())
    }
}

/// Woher die Namen stammen. Kennt MusicBrainz mehrere Ausgaben der CD, die Auswahl darunter;
/// war MusicBrainz nicht erreichbar, der Grund und „Erneut suchen“.
private struct CDNamesSource: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let cd = model.cd
        HStack(spacing: 8) {
            if let problem = cd.lookupProblem {
                Label(problem, systemImage: "exclamationmark.triangle")
                    .help(problem)
                Button("Erneut suchen") { cd.retryLookup() }
                    .buttonStyle(.link)
                    .themedLink()
                    .disabled(cd.isLookingUpNames)
            } else {
                Text(CDSummary.source(cd.namesSource))
            }
            if cd.releases.count > 1 {
                Menu {
                    Picker("Ausgabe", selection: Binding {
                        cd.selectedReleaseID ?? ""
                    } set: {
                        cd.chooseRelease($0)
                    }) {
                        ForEach(cd.releases) { release in
                            Text(CDSummary.release(release)).tag(release.id)
                        }
                    }
                    .pickerStyle(.inline)
                    .labelsHidden()
                } label: {
                    Text(releaseLabel(cd))
                }
                .menuStyle(.button)
                .buttonStyle(.borderless)
                .untinted()
                .fixedSize()
                .disabled(cd.isImporting)
                .help("Andere Ausgabe dieser CD bei MusicBrainz wählen")
            }
        }
    }

    /// „Ausgabe 2 von 6“.
    private func releaseLabel(_ cd: AudioCDModel) -> String {
        let index = cd.releases.firstIndex { $0.id == cd.selectedReleaseID }.map { $0 + 1 } ?? 1
        return String(localized: "Ausgabe \(index) von \(cd.releases.count)")
    }
}

/// Ob die Auswahl passt, mit Knopf für den nächsten Modus, und die Knöpfe zum Einlesen. Während
/// des Einlesens der Fortschritt und „Abbrechen“.
private struct CDActionBar: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let cd = model.cd
        HStack(spacing: 10) {
            if let status = cd.importStatus {
                ProgressView(value: Double(status.current - 1) + status.fraction, total: Double(status.total))
                    .themedTint(.transfer)
                    .frame(maxWidth: 160)
                    .accessibilityLabel("Fortschritt beim Einlesen")
                Group {
                    if cd.importPurpose == .composer {
                        Text("Sichere Titel \(status.current) von \(status.total) für den Playlist-Planer …")
                    } else {
                        Text("Lese Titel \(status.current) von \(status.total) …")
                    }
                }
                .monospacedDigit()
                .lineLimit(1)
                .foregroundStyle(.readableSecondary)
                Spacer()
                Button("Abbrechen") {
                    model.cancelCDImport()
                }
                .buttonStyle(ToolbarButtonStyle(isDestructive: true))
                .help(cd.importPurpose == .composer
                      ? Text("Hört nach dem laufenden Titel auf. Schon gesicherte Titel bleiben im Playlist-Planer.")
                      : Text("Hört nach dem laufenden Titel auf. Schon eingelesene Titel bleiben in der Warteschlange."))
            } else {
                // Im schmalen Fenster ohne abgeschnittene Knöpfe: dann „Auswerfen“ und der Hinweis
                // zum Platz nur als Symbol (der Text steht im Tooltip).
                ViewThatFits(in: .horizontal) {
                    actions(compact: false)
                    actions(compact: true)
                }
            }
        }
        .buttonStyle(ToolbarButtonStyle())
        // Alle Texte einzeilig: Ein umbrechender Text ließe die Mindesthöhe des Fensters wachsen.
    }

    private func actions(compact: Bool) -> some View {
        let cd = model.cd
        return HStack(spacing: 10) {
            fitLabel
                .labelStyle(CompactLabelStyle(iconOnly: compact))
            Spacer(minLength: 8)
            Button {
                model.ejectCD()
            } label: {
                Label("Auswerfen", systemImage: "eject")
                    .labelStyle(CompactLabelStyle(iconOnly: compact))
            }
            .disabled(cd.isImporting || cd.isEjecting)
            .help("Die CD aus dem Laufwerk auswerfen.")
            Button("In die Warteschlange") {
                model.importCD(transfer: false)
            }
            .disabled(!model.canImportCD)
            .help("Liest die gewählten Titel ein. Sie warten in der Warteschlange, bis du „Übertragen“ wählst.")
            Button {
                model.importCD(transfer: true)
            } label: {
                Label("Einlesen und übertragen", systemImage: "arrow.down.to.line")
                    .labelStyle(.titleAndIcon)
            }
            .buttonStyle(ToolbarButtonStyle(isProminent: true))
            .disabled(!model.canImportAndTransferCD)
            .help("Liest die gewählten Titel ein und überträgt sie gleich auf die MiniDisc, jeden Titel, sobald er gelesen ist.")
        }
        .lineLimit(1)
    }

    @ViewBuilder
    private var fitLabel: some View {
        let cd = model.cd
        if cd.selectedTracks.isEmpty {
            Label("Keine Titel gewählt", systemImage: "circle.dashed")
                .foregroundStyle(.readableSecondary)
                .lineLimit(1)
                .help("Keine Titel gewählt")
        } else if !model.canUpload && !CDDemo.isOn {
            Label("Keine beschreibbare MiniDisc", systemImage: "info.circle")
                .foregroundStyle(.readableSecondary)
                .lineLimit(1)
                .help("Keine beschreibbare MiniDisc. Die Titel lassen sich trotzdem einlesen und in die Warteschlange legen; übertragen lassen sie sich, sobald eine beschreibbare MiniDisc im Player liegt.")
        } else if let fit = model.cdFit, let space = fit.space {
            if fit.fits {
                Label("\(fit.mode.label): \(space.text(in: fit.mode))", systemImage: "checkmark.circle")
                    .lineLimit(1)
                    .foregroundStyle(.readableSecondary)
                    .help("\(fit.mode.label): \(space.text(in: fit.mode)). Gerechnet mit den Titeln, die schon in der Warteschlange stehen.")
            } else {
                HStack(spacing: 8) {
                    Label("\(fit.mode.label): \(space.text(in: fit.mode))", systemImage: "exclamationmark.triangle.fill")
                        .lineLimit(1)
                        .foregroundStyle(.warningTint)
                        .help("\(fit.mode.label): \(space.text(in: fit.mode)). Gerechnet mit den Titeln, die schon in der Warteschlange stehen.")
                    if let suggestion = fit.suggestion {
                        Button("Auf \(suggestion.label) umschalten") {
                            model.uploads.mode = suggestion
                        }
                        .help("Neue Titel in \(suggestion.label) aufnehmen: \(suggestion.detail)")
                    }
                }
            }
        }
    }
}

/// Titel und Symbol, im schmalen Fenster nur das Symbol.
private struct CompactLabelStyle: LabelStyle {
    var iconOnly: Bool

    func makeBody(configuration: Configuration) -> some View {
        if iconOnly {
            configuration.icon
        } else {
            HStack(spacing: 6) {
                configuration.icon
                configuration.title
            }
        }
    }
}

/// Die Titel der CD: Häkchen, Nummer, Name (direkt änderbar), Dauer und Stand beim Einlesen.
/// Der Abspielknopf vor der Nummer, ein Doppelklick auf eine Zeile oder „Abspielen“ im
/// Kontextmenü spielt den Titel über den Mac ab; der laufende Titel trägt statt der Nummer einen
/// Lautsprecher, sein Knopf wird zu Pause.
private struct CDTrackTable: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openWindow) private var openWindow
    @State private var selection: Set<AudioCDModel.Track.ID> = []

    var body: some View {
        let cd = model.cd
        Table(of: AudioCDModel.Track.self, selection: $selection) {
            // Spalte ohne Überschrift; ein leerer Text käme sonst als Eintrag in den Katalog.
            TableColumn(String()) { track in
                Toggle(String(), isOn: Binding {
                    track.isSelected
                } set: {
                    cd.setSelected(track.number, $0)
                })
                .toggleStyle(.checkbox)
                .labelsHidden()
                .disabled(cd.isImporting)
                .accessibilityLabel("Titel \(track.number) einlesen")
            }
            .width(24)

            TableColumn("Nr.") { track in
                let isCurrent = cd.player.track == track.number
                let playing = isCurrent && cd.player.state == .playing
                HStack(spacing: 4) {
                    TrackPlayButton(number: track.number, isPlaying: playing) {
                        model.toggleCD(track: track.number)
                    }
                    .disabled(!cd.canPlay)
                    if isCurrent {
                        Image(systemName: playing ? "speaker.wave.2.fill" : "speaker.fill")
                            .foregroundStyle(.tint)
                            .accessibilityLabel(playing ? "Spielt: Titel \(track.number)" : "Pausiert: Titel \(track.number)")
                    } else {
                        Text(track.number, format: .number)
                            .monospacedDigit()
                            .foregroundStyle(track.isSelected ? AnyShapeStyle(.primary) : AnyShapeStyle(.readableSecondary))
                    }
                }
            }
            .width(min: 44, ideal: 52, max: 72)

            TableColumn("Titel") { track in
                TextField(String(localized: "Titel \(track.number)"), text: Binding {
                    track.title
                } set: { value in
                    guard let index = cd.tracks.firstIndex(where: { $0.number == track.number }) else { return }
                    cd.tracks[index].title = value
                    cd.markEdited()
                })
                .textFieldStyle(.plain)
                .disabled(cd.isImporting)
                .foregroundStyle(track.isSelected ? AnyShapeStyle(.primary) : AnyShapeStyle(.readableSecondary))
            }

            TableColumn("Interpret") { track in
                Text(track.artist)
                    .foregroundStyle(.readableSecondary)
            }
            .width(min: 60, ideal: 120, max: 240)
            .defaultVisibility(cd.tracks.contains { !$0.artist.isEmpty } ? .visible : .hidden)

            TableColumn("Dauer") { track in
                Text(formatDuration(track.duration))
                    .monospacedDigit()
                    .foregroundStyle(track.isSelected ? AnyShapeStyle(.primary) : AnyShapeStyle(.readableSecondary))
            }
            .width(min: 48, ideal: 60, max: 90)
            .alignment(.trailing)

            TableColumn("Stand") { track in
                CDTrackProgress(progress: track.progress)
            }
            .width(min: 90, ideal: 150, max: 220)
        } rows: {
            let discID = cd.discID
            ForEach(cd.tracks) { track in
                // In den Playlist-Composer ziehen: der angefasste Titel oder alle ausgewählten.
                if let discID {
                    TableRow(track)
                        .draggable(CDTrackDrag(discID: discID, numbers: selection.contains(track.number) && selection.count > 1
                                               ? Array(selection) : [track.number]))
                } else {
                    TableRow(track)
                }
            }
        }
        .themedScrollBackground(.content)
        .themedSelection()
        .contextMenu(forSelectionType: AudioCDModel.Track.ID.self) { numbers in
            if let number = numbers.min() {
                Button("Abspielen") { model.playCD(track: number) }
                    .disabled(!cd.canPlay)
                Button("Zum Playlist-Planer hinzufügen") {
                    model.composer.addCDTracks(numbers.sorted())
                    openWindow(id: PlaylistComposerView.windowID)
                }
                .disabled(cd.discID == nil)
                Divider()
            }
            Button("Alle Titel wählen") { cd.selectAll(true) }
                .disabled(cd.isImporting)
            Button("Keinen Titel wählen") { cd.selectAll(false) }
                .disabled(cd.isImporting)
        } primaryAction: { numbers in
            if let number = numbers.min() { model.playCD(track: number) }
        }
        .onChange(of: cd.tracks.count) { selection = [] }
    }
}

/// Stand eines Titels beim Einlesen.
private struct CDTrackProgress: View {
    let progress: AudioCDModel.Progress

    var body: some View {
        switch progress {
        case .idle:
            EmptyView()
        case .waiting:
            Label("wartet", systemImage: "clock")
                .foregroundStyle(.readableSecondary)
        case .reading(let fraction):
            HStack(spacing: 6) {
                ProgressView(value: fraction)
                    .themedTint(.transfer)
                    .frame(width: 60)
                Text("\(Int(fraction * 100)) %")
                    .monospacedDigit()
                    .foregroundStyle(.readableSecondary)
            }
        case .done:
            Label("eingelesen", systemImage: "checkmark.circle.fill")
                .foregroundStyle(.successTint)
        case .failed(let message):
            Label("Fehler", systemImage: "exclamationmark.triangle.fill")
                .foregroundStyle(.warningTint)
                .help(message)
        }
    }
}
