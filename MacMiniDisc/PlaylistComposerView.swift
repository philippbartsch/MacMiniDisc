import AppKit
import NetMDKit
import SwiftUI
import UniformTypeIdentifiers

/// Das Fenster „Playlist-Composer“: oben die Playlist, Ziel-MD und Modus, darunter die
/// Belegung, die Liste der Einträge, eine Ablage zum Hineinziehen und unten „Auf die MiniDisc …“.
/// Das Hauptfenster bleibt davon unberührt; erst „Auf die MiniDisc …“ legt Titel in die
/// Warteschlange.
struct PlaylistComposerView: View {
    @Environment(AppModel.self) private var model
    @State private var selection: Set<PlaylistEntry.ID> = []
    /// Eintrag, der gerade umbenannt wird.
    @State private var editingID: PlaylistEntry.ID?
    /// Meldungen zu Abgelegtem, das sich nicht aufnehmen ließ.
    @State private var dropErrors: [String] = []

    /// Feste Breite des Fensters; nur die Höhe lässt sich ziehen.
    static let width: CGFloat = 440
    static let minHeight: CGFloat = 480
    /// Name des Fensters für `openWindow(id:)`.
    static let windowID = "composer"

    /// Was sich hineinziehen lässt: Titel der CD-Seite (als Text), Dateien, Ordner, Titel der Musik-App.
    static let dropTypes: [UTType] = AudioDrop.acceptedTypes + [.utf8PlainText, .plainText]

    var body: some View {
        @Bindable var composer = model.composer
        VStack(spacing: 0) {
            if let playlist = composer.current {
                // In Retro gehören Titelleiste, Kopf und Belegung zum beigen Gehäuse, die Liste
                // darunter ist Papier.
                VStack(spacing: 0) {
                    ComposerHeader(playlist: playlist) { id in
                        selection = [id]
                        editingID = id
                    }
                    ComposerCapacity(playlist: playlist)
                }
                .themedBackground(.chrome)
                StripeDivider()
                VStack(spacing: 0) {
                    if playlist.entries.isEmpty {
                        ComposerDropZone(isLarge: true, receive: receive)
                            .padding(14)
                    } else {
                        entryList(playlist)
                        ComposerDropZone(isLarge: false, receive: receive)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 8)
                    }
                }
                .background { RetroOnly { Rectangle().fill(SurfaceStyle(surface: .content)) } }
                HousingSeam()
                ComposerFooter(playlist: playlist)
            }
        }
        .themedBackground(.window)
        .themedToolbarBackground(retroOnly: true)
        .sheet(isPresented: $composer.isTransferSheetShown) {
            if let playlist = composer.current {
                PlaylistTransferSheet(playlist: playlist)
                    .environment(model)
            }
        }
        .alert("Nicht alles ließ sich aufnehmen", isPresented: Binding {
            !dropErrors.isEmpty
        } set: { if !$0 { dropErrors = [] } }) {
            Button("OK") { dropErrors = [] }
        } message: {
            Text(dropErrors.joined(separator: "\n"))
        }
        .onAppear { composer.refreshFiles() }
        .onChange(of: composer.selectedID) {
            selection = []
            editingID = nil
        }
    }

    private func entryList(_ playlist: Playlist) -> some View {
        let composer = model.composer
        let numbers = Self.trackNumbers(playlist)
        return List(selection: $selection) {
            ForEach(playlist.entries) { entry in
                ComposerRow(entry: entry, number: numbers[entry.id], status: composer.status(of: entry),
                            isEditing: editingID == entry.id) { title in
                    if let title {
                        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
                        if !trimmed.isEmpty { composer.renameEntry(entry.id, to: trimmed) }
                    }
                    editingID = nil
                }
                .listRowSeparator(.hidden)
            }
            .onMove { source, destination in
                composer.move(fromOffsets: source, toOffset: destination)
            }
            .onInsert(of: Self.dropTypes) { index, providers in
                receive(providers, at: index)
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .themedSelection()
        .contextMenu(forSelectionType: PlaylistEntry.ID.self) { ids in
            contextMenu(for: ids, in: playlist)
        } primaryAction: { ids in
            if ids.count == 1, let id = ids.first { editingID = id }
        }
        .onDeleteCommand {
            composer.remove(selection)
            selection = []
        }
    }

    @ViewBuilder
    private func contextMenu(for ids: Set<PlaylistEntry.ID>, in playlist: Playlist) -> some View {
        let composer = model.composer
        let entries = playlist.entries.filter { ids.contains($0.id) }
        if entries.count == 1, let entry = entries.first {
            Button("Umbenennen") {
                selection = [entry.id]
                editingID = entry.id
            }
            if entry.isNote {
                Menu("Geschätzte Dauer") {
                    ForEach([1, 2, 3, 4, 5, 6, 8, 10, 15, 20], id: \.self) { minutes in
                        Toggle(isOn: Binding {
                            Int(entry.duration) == minutes * 60
                        } set: { _ in
                            composer.setDuration(entry.id, TimeInterval(minutes * 60))
                        }) {
                            Text("\(minutes) Min.")
                        }
                    }
                }
            }
            if let url = entry.fileURL, composer.status(of: entry) != .missingFile {
                Button("Im Finder zeigen") {
                    NSWorkspace.shared.activateFileViewerSelecting([url])
                }
            }
            if case .failed = composer.status(of: entry) {
                Button("Erneut sichern") { composer.retrySaving() }
            }
            Divider()
        }
        if !entries.isEmpty {
            Button("Notiz dahinter einfügen") {
                let id = composer.addNote(after: entries.last?.id)
                selection = [id]
                editingID = id
            }
            Divider()
            Button {
                composer.remove(Set(entries.map(\.id)))
                selection.subtract(entries.map(\.id))
            } label: {
                if entries.count == 1 {
                    Text("Entfernen")
                } else {
                    Text("\(entries.count) Einträge entfernen")
                }
            }
        }
    }

    /// Nummer jedes Titels in der Playlist (ab 1); Notizen zählen nicht mit.
    static func trackNumbers(_ playlist: Playlist) -> [PlaylistEntry.ID: Int] {
        var numbers: [PlaylistEntry.ID: Int] = [:]
        for entry in playlist.entries where entry.isTrack {
            numbers[entry.id] = numbers.count + 1
        }
        return numbers
    }

    private func receive(_ providers: [NSItemProvider], at index: Int?) {
        Task {
            let errors = await model.composer.receive(providers, at: index)
            if !errors.isEmpty { dropErrors = errors }
        }
    }
}

// MARK: - Kopf

/// Playlist wählen, neu anlegen, umbenennen, löschen; Notiz hinzufügen. Darunter Ziel-MD, Modus
/// und die Zeit.
private struct ComposerHeader: View {
    @Environment(AppModel.self) private var model
    let playlist: Playlist
    let startEditing: (PlaylistEntry.ID) -> Void
    @State private var isRenaming = false
    @State private var isConfirmingDelete = false

    var body: some View {
        let composer = model.composer
        VStack(spacing: 10) {
            HStack(spacing: 6) {
                ToolbarDropdown(selection: Binding {
                    playlist.id
                } set: {
                    composer.selectedID = $0
                }, options: composer.playlists.map { item in
                    DropdownOption(value: item.id, title: item.name,
                                   detail: item.tracks.count == 1 ? String(localized: "1 Titel")
                                       : String(localized: "\(item.tracks.count) Titel"))
                }) {
                    HStack(spacing: 6) {
                        Text(playlist.name)
                            .font(.system(size: 13, weight: .semibold))
                            .lineLimit(1)
                        Image(systemName: "chevron.down")
                            .font(.system(size: 8, weight: .bold))
                            .foregroundStyle(.secondary)
                    }
                }
                .accessibilityLabel("Playlist")
                .help("Playlist wählen")
                .layoutPriority(1)

                Button {
                    composer.newPlaylist()
                } label: {
                    Image(systemName: "plus")
                }
                .accessibilityLabel("Neue Playlist")
                .help("Neue Playlist")

                Button {
                    isRenaming = true
                } label: {
                    Image(systemName: "pencil")
                }
                .accessibilityLabel("Playlist umbenennen")
                .help("Playlist umbenennen")
                .popover(isPresented: $isRenaming, arrowEdge: .bottom) {
                    RenamePlaylistPopover(name: playlist.name) { name in
                        composer.rename(playlist.id, to: name)
                        isRenaming = false
                    }
                }

                Button {
                    isConfirmingDelete = true
                } label: {
                    Image(systemName: "trash")
                }
                .accessibilityLabel("Playlist löschen")
                .help("Playlist löschen")
                .confirmationDialog("„\(playlist.name)“ löschen?", isPresented: $isConfirmingDelete) {
                    Button("Löschen", role: .destructive) { composer.deletePlaylist(playlist.id) }
                } message: {
                    Text("Die Playlist und ihre gesicherten CD-Titel werden gelöscht, soweit keine andere Playlist sie braucht. Titel auf der MiniDisc und Dateien auf dem Mac bleiben.")
                }

                Spacer(minLength: 6)

                Button {
                    startEditing(composer.addNote())
                } label: {
                    Label("Notiz", systemImage: "text.badge.plus")
                }
                .help("Notiz hinzufügen: ein Platzhalter mit geschätzter Dauer. Zählt zur Zeit, wird nicht übertragen.")
            }

            HStack(spacing: 6) {
                Text("Ziel")
                    .textCase(.uppercase)
                    .tracking(0.6)
                    .font(.system(size: 10, weight: .bold, design: .monospaced))
                    .foregroundStyle(.readableSecondary)
                ToolbarDropdown(selection: Binding {
                    playlist.target
                } set: { target in
                    composer.updateCurrent { $0.target = target }
                }, options: targetOptions) {
                    ToolbarMenuLabel(title: playlist.target.label, reserve: targetOptions.map(\.title))
                }
                .accessibilityLabel("Ziel-MiniDisc")
                .help("An welcher MiniDisc die Zeit gemessen wird")
                .fixedSize()

                ToolbarDropdown(selection: Binding {
                    playlist.mode
                } set: { mode in
                    composer.updateCurrent { $0.mode = mode }
                }, options: RecordingMode.allCases.map {
                    DropdownOption(value: $0, title: $0.label, detail: $0.bitrate, help: $0.detail)
                }) {
                    ToolbarMenuLabel(title: playlist.mode.label, reserve: RecordingMode.allCases.map(\.label))
                }
                .accessibilityLabel("Modus")
                .help("Aufnahmemodus der Playlist: \(playlist.mode.detail)")
                .fixedSize()

                Spacer(minLength: 6)

                let fit = PlaylistFit(playlist: playlist, insertedDisc: model.disc)
                HStack(spacing: 0) {
                    Text(formatMinutes(fit.total))
                    Text(verbatim: " / \(formatMinutes(fit.capacity))")
                        .foregroundStyle(.readableSecondary)
                }
                .font(.system(size: 12, design: .monospaced))
                .lineLimit(1)
                .fixedSize()
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(formatMinutes(fit.total)) von \(formatMinutes(fit.capacity))")
            }
        }
        .buttonStyle(ToolbarButtonStyle())
        .padding(.horizontal, 14)
        .padding(.top, 12)
        .padding(.bottom, 10)
    }

    private var targetOptions: [DropdownOption<PlaylistTarget>] {
        let blanks = PlaylistTarget.blankLengths.map { minutes in
            DropdownOption(value: PlaylistTarget.blank(minutes: minutes), title: PlaylistTarget.blank(minutes: minutes).label,
                           help: String(localized: "Leere MiniDisc mit \(minutes) Minuten in SP"))
        }
        let detail: String
        if let disc = model.disc {
            detail = String(localized: "\(formatMinutes(disc.leftSeconds)) frei")
        } else {
            detail = String(localized: "keine")
        }
        return blanks + [DropdownOption(value: .inserted, title: PlaylistTarget.inserted.label, detail: detail,
                                        help: String(localized: "Die freie Zeit der MiniDisc im Player"))]
    }
}

/// Neuer Name für die Playlist.
private struct RenamePlaylistPopover: View {
    @State var name: String
    let commit: (String) -> Void
    @FocusState private var isFocused: Bool

    var body: some View {
        HStack(spacing: 8) {
            TextField("Name", text: $name)
                .textFieldStyle(.roundedBorder)
                .frame(width: 200)
                .focused($isFocused)
                .onSubmit { commit(name) }
            Button("Umbenennen") { commit(name) }
                .keyboardShortcut(.defaultAction)
                .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
        }
        .padding(12)
        .onAppear { isFocused = true }
    }
}

// MARK: - Belegung

/// Balken: Titel voll, Notizen schraffiert, der Rest frei. Darunter, was frei bleibt oder zu
/// viel ist, und die geschätzte Zeit der Notizen.
private struct ComposerCapacity: View {
    @Environment(AppModel.self) private var model
    let playlist: Playlist
    @Environment(\.themeVariant) private var variant

    var body: some View {
        let fit = PlaylistFit(playlist: playlist, insertedDisc: model.disc)
        let noDisc = playlist.target == .inserted && model.disc == nil
        VStack(alignment: .leading, spacing: 6) {
            PlaylistCapacityBar(capacity: fit.capacity, tracks: fit.tracks, notes: fit.notes, fits: fit.fits && !noDisc)
            HStack(spacing: 8) {
                Group {
                    if noDisc {
                        Text("Keine MiniDisc im Player")
                            .foregroundStyle(.readableSecondary)
                    } else if fit.fits {
                        Text("\(formatMinutes(fit.remaining)) frei in \(fit.mode.label)")
                    } else {
                        Label("\(formatMinutes(-fit.remaining)) zu lang für \(playlist.target.label) in \(fit.mode.label)",
                              systemImage: "exclamationmark.triangle.fill")
                            .foregroundStyle(.warningTint)
                    }
                }
                .monospacedDigit()
                .lineLimit(1)
                Spacer(minLength: 4)
                if fit.notes > 0 {
                    Hatching(color: Theme.accentColor(in: variant))
                        .frame(width: 10, height: 8)
                        .clipShape(RoundedRectangle(cornerRadius: 1))
                    Text("\(formatMinutes(fit.notes)) geschätzt")
                        .monospacedDigit()
                        .foregroundStyle(.readableSecondary)
                }
            }
            .font(.system(size: 11))
        }
        .padding(.horizontal, 14)
        .padding(.bottom, 12)
    }
}

struct PlaylistCapacityBar: View {
    let capacity: TimeInterval
    let tracks: TimeInterval
    let notes: TimeInterval
    let fits: Bool
    /// Schon belegt (Transferdialog: Disc und Warteschlange), grau vor den Titeln.
    var used: TimeInterval = 0
    /// Titel schraffiert statt voll (Transferdialog: kommen erst noch), in Retro dann in der Farbe
    /// von „Übertragen“ wie die Warteschlange in der Seitenleiste.
    var hatchTracks = false
    @Environment(\.themeVariant) private var variant

    var body: some View {
        GeometryReader { geometry in
            let width = geometry.size.width
            let total = max(capacity, used + tracks + notes, 1)
            let scale = width / CGFloat(total)
            let shape = RoundedRectangle(cornerRadius: 2, style: .continuous)
            let color: Color = !fits ? Theme.color(.warning, in: variant)
                : hatchTracks ? Theme.color(.transfer, in: variant) : Theme.accentColor(in: variant)
            ZStack(alignment: .leading) {
                // In Retro ein heller Schlitz im Gehäuse.
                RetroOnly { shape.fill(SurfaceStyle(surface: .content)) }
                shape.fill(.primary.opacity(0.08))
                HStack(spacing: 0) {
                    Rectangle().fill(.primary.opacity(0.45)).frame(width: CGFloat(used) * scale)
                    if hatchTracks {
                        Hatching(color: color).frame(width: CGFloat(tracks) * scale)
                    } else {
                        Rectangle().fill(color).frame(width: CGFloat(tracks) * scale)
                    }
                    Hatching(color: color).frame(width: CGFloat(notes) * scale)
                }
                // Wo die MD endet, wenn die Playlist länger ist.
                if !fits && capacity > 0 && capacity < total {
                    Rectangle().fill(.primary).frame(width: 1.5).offset(x: CGFloat(capacity) * scale)
                }
                shape.strokeBorder(.primary.opacity(0.2), lineWidth: 1)
            }
            .clipShape(shape)
        }
        .frame(height: 8)
        .accessibilityElement()
        .accessibilityLabel("Belegung")
    }
}

// MARK: - Einträge

/// Eine Zeile: Nummer, Art, Titel mit Herkunft, Stand und Dauer. Notizen haben einen
/// gestrichelten Rahmen und keine Nummer.
private struct ComposerRow: View {
    let entry: PlaylistEntry
    let number: Int?
    let status: PlaylistComposer.Status
    let isEditing: Bool
    /// Neuer Name, `nil` bei Escape.
    let commit: (String?) -> Void

    var body: some View {
        HStack(spacing: 8) {
            Text(number.map { String($0) } ?? "")
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(.readableSecondary)
                .frame(width: 20, alignment: .trailing)
            Image(systemName: icon)
                .font(.system(size: 13))
                .foregroundStyle(.readableSecondary)
                .frame(width: 18)
                .accessibilityLabel(kind)
            VStack(alignment: .leading, spacing: 1) {
                if isEditing {
                    EntryNameField(title: entry.title, commit: commit)
                } else {
                    Text(entry.title)
                        .italic(entry.isNote)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
                Text(subtitle)
                    .font(.system(size: 11))
                    .foregroundStyle(.readableSecondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            Spacer(minLength: 4)
            ComposerStatusBadge(entry: entry, status: status)
            Text(entry.isNote ? "≈ \(formatDuration(entry.duration))" : formatDuration(entry.duration))
                .font(.system(size: 12, design: .monospaced))
                .foregroundStyle(entry.isNote ? AnyShapeStyle(.readableSecondary) : AnyShapeStyle(.primary))
                .frame(minWidth: 40, alignment: .trailing)
        }
        .padding(.vertical, 4)
        .padding(.horizontal, 4)
        .background {
            if entry.isNote {
                RoundedRectangle(cornerRadius: ToolbarStyle.cornerRadius)
                    .strokeBorder(.primary.opacity(0.3), style: StrokeStyle(lineWidth: 1, dash: [3, 2]))
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var icon: String {
        switch entry.source {
        case .cd: "opticaldisc"
        case .file: "doc"
        case .note: "text.alignleft"
        }
    }

    private var kind: String {
        switch entry.source {
        case .cd: String(localized: "CD-Titel")
        case .file: String(localized: "Datei")
        case .note: String(localized: "Notiz")
        }
    }

    /// „The Cure · CD „Japanese Whispers““, „Kai Sommer · Datei“, „Notiz · zählt nur zur Zeit“.
    private var subtitle: String {
        let artist = entry.artist.isEmpty ? entry.albumArtist : entry.artist
        let origin: String
        switch entry.source {
        case .note:
            return String(localized: "Notiz · zählt nur zur Zeit")
        case .cd:
            origin = entry.album.isEmpty ? String(localized: "CD") : String(localized: "CD „\(entry.album)“")
        case .file:
            origin = String(localized: "Datei")
        }
        return artist.isEmpty ? origin : "\(artist) · \(origin)"
    }
}

/// Feld zum Umbenennen: Return übernimmt, Escape verwirft, ein Klick daneben übernimmt.
private struct EntryNameField: View {
    @State var title: String
    let commit: (String?) -> Void
    @FocusState private var isFocused: Bool
    @State private var isDone = false

    init(title: String, commit: @escaping (String?) -> Void) {
        _title = State(initialValue: title)
        self.commit = commit
    }

    var body: some View {
        TextField("Name", text: $title)
            .textFieldStyle(.plain)
            .focused($isFocused)
            .onSubmit { finish(title) }
            .onExitCommand { finish(nil) }
            .onChange(of: isFocused) { _, focused in
                if !focused { finish(title) }
            }
            .onAppear {
                DispatchQueue.main.async { isFocused = true }
            }
    }

    private func finish(_ value: String?) {
        guard !isDone else { return }
        isDone = true
        commit(value)
    }
}

/// Stand eines Titels: gesichert, wird gesichert, CD fehlt, Datei fehlt, Fehler.
private struct ComposerStatusBadge: View {
    let entry: PlaylistEntry
    let status: PlaylistComposer.Status

    var body: some View {
        switch status {
        case .ready:
            if entry.cdKey != nil {
                Image(systemName: "checkmark.circle")
                    .foregroundStyle(.successTint)
                    .help("Verlustfrei gesichert. Die CD wird für diesen Titel nicht mehr gebraucht.")
                    .accessibilityLabel("gesichert")
            }
        case .note:
            EmptyView()
        case .waiting:
            Image(systemName: "clock")
                .foregroundStyle(.readableSecondary)
                .help("Wird gleich von der CD gesichert, sobald sie nicht mehr spielt oder eingelesen wird.")
                .accessibilityLabel("wartet")
        case .saving(let fraction):
            Label("\(Int(fraction * 100)) %", systemImage: "arrow.down.to.line")
                .font(.system(size: 10, design: .monospaced))
                .foregroundStyle(.tint)
                .help("Wird von der CD gelesen und verlustfrei gesichert.")
        case .needsCD:
            Label("CD fehlt", systemImage: "exclamationmark.triangle")
                .font(.system(size: 10))
                .foregroundStyle(.cautionTint)
                .help(entry.album.isEmpty
                      ? Text("Lege die CD ein, dann sichert der Planer den Titel von selbst.")
                      : Text("Lege die CD „\(entry.album)“ ein, dann sichert der Planer den Titel von selbst."))
        case .missingFile:
            Label("Datei fehlt", systemImage: "exclamationmark.triangle")
                .font(.system(size: 10))
                .foregroundStyle(.cautionTint)
                .help(Text("Nicht mehr zu finden: \(entry.fileURL?.path(percentEncoded: false) ?? "")"))
        case .failed(let message):
            Label("Fehler", systemImage: "exclamationmark.triangle.fill")
                .font(.system(size: 10))
                .foregroundStyle(.failureTint)
                .help(Text("Nicht gesichert: \(message)"))
        }
    }
}

// MARK: - Ablage und Fuß

/// Gestrichelte Fläche zum Hineinziehen. Ohne Einträge füllt sie das Fenster.
private struct ComposerDropZone: View {
    let isLarge: Bool
    let receive: ([NSItemProvider], Int?) -> Void
    @State private var isTargeted = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: ToolbarStyle.cornerRadius)
        Group {
            if isLarge {
                VStack(spacing: 10) {
                    Image(systemName: "tray.and.arrow.down")
                        .font(.system(size: 28, weight: .light))
                    Text("Titel hierher ziehen")
                        .font(.system(size: 13, weight: .semibold))
                    Text("Von der CD-Seite, aus dem Finder oder der Musik-App. CD-Titel sichert der Planer gleich verlustfrei, die CD wird danach nicht mehr gebraucht.")
                        .font(.system(size: 11))
                        .multilineTextAlignment(.center)
                        .foregroundStyle(.readableSecondary)
                        .frame(maxWidth: 280)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                Label("Titel hierher ziehen: CD-Seite, Finder oder Musik-App",
                      systemImage: "arrow.down.to.line")
                    .help("Titel von der CD-Seite, Dateien und Ordner aus dem Finder oder Titel aus der Musik-App ans Ende der Playlist")
                    .font(.system(size: 11))
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 9)
                    .padding(.horizontal, 8)
            }
        }
        .foregroundStyle(isTargeted ? AnyShapeStyle(.tint) : AnyShapeStyle(.readableSecondary))
        .background {
            shape.fill(.themedAccent.opacity(isTargeted ? 0.12 : 0))
            shape.strokeBorder(.themedAccent.opacity(isTargeted ? 0.9 : 0.45),
                               style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
        }
        .contentShape(shape)
        .onDrop(of: PlaylistComposerView.dropTypes, isTargeted: $isTargeted) { providers in
            receive(providers, nil)
            return true
        }
    }
}

/// Stand der Playlist und „Auf die MiniDisc …“.
private struct ComposerFooter: View {
    @Environment(AppModel.self) private var model
    let playlist: Playlist

    var body: some View {
        let composer = model.composer
        let statuses = playlist.tracks.map { composer.status(of: $0) }
        let saving = statuses.filter { if case .saving = $0 { true } else { $0 == .waiting } }.count
        let failed = statuses.filter { if case .failed = $0 { true } else { false } }.count
        let missing = statuses.filter { $0 == .needsCD || $0 == .missingFile }.count
        HStack(spacing: 8) {
            Group {
                if let notice = composer.notice {
                    Label(notice, systemImage: "checkmark.circle.fill")
                        .foregroundStyle(.successTint)
                } else if failed > 0 {
                    Label(failed == 1 ? String(localized: "1 Titel nicht gesichert")
                                      : String(localized: "\(failed) Titel nicht gesichert"),
                          systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.failureTint)
                    Button("Erneut sichern") { composer.retrySaving() }
                        .buttonStyle(.link)
                        .themedLink()
                } else if saving > 0 {
                    Label(saving == 1 ? String(localized: "Sichere 1 Titel von der CD …")
                                      : String(localized: "Sichere \(saving) Titel von der CD …"),
                          systemImage: "arrow.down.to.line")
                        .foregroundStyle(.readableSecondary)
                } else if missing > 0 {
                    Label(missing == 1 ? String(localized: "1 Titel noch nicht bereit")
                                       : String(localized: "\(missing) Titel noch nicht bereit"),
                          systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.cautionTint)
                } else if !playlist.tracks.isEmpty {
                    Text(playlist.tracks.count == 1 ? String(localized: "1 Titel bereit")
                                                    : String(localized: "\(playlist.tracks.count) Titel bereit"))
                        .foregroundStyle(.readableSecondary)
                }
            }
            .font(.system(size: 11))
            .lineLimit(1)
            .truncationMode(.tail)
            Spacer(minLength: 8)
            Button("Auf die MiniDisc …") {
                composer.isTransferSheetShown = true
            }
            .buttonStyle(ToolbarButtonStyle(isProminent: true))
            .disabled(playlist.tracks.isEmpty)
            .help("Die Titel der Playlist in ihrer Reihenfolge in die Warteschlange legen")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .themedBackground(.panel)
    }
}
