import NetMDKit
import SwiftUI

/// Inhalt der eingelegten Disc: Kopf mit Titel und Belegung, darunter die Titeltabelle.
/// Titel lassen sich direkt in der Tabelle umbenennen (Doppelklick oder Enter).
struct DiscView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.undoManager) private var undoManager

    let disc: Disc
    let content: AppModel.ContentState
    /// Welche Titel die Tabelle zeigt, je nach Auswahl in der Seitenleiste.
    var filter: TrackFilter = .all

    @State private var selection = Set<DiscRow.ID>()
    @State private var collapsedGroups = Set<DiscRow.ID>()
    /// Zeile, deren Titel gerade inline bearbeitet wird.
    @State private var editingRow: DiscRow.ID?
    @State private var draft = ""
    @FocusState private var editorFocused: Bool
    /// Dateien aus dem Finder oder Titel aus der Musik-App werden gerade über das Fenster gezogen.
    @State private var isDropTargeted = false
    /// Höhe von Disc-Kopf, Tabelle und Übertragungsleiste zusammen.
    @State private var areaHeight: CGFloat = 0
    /// Breite, Reihenfolge und Sichtbarkeit der Spalten; die App merkt sie sich.
    @AppStorage("discTableColumns") private var columnCustomization = TableColumnCustomization<DiscRow>()

    var body: some View {
        let rows = DiscRow.rows(for: disc, filter: filter)

        VStack(spacing: 0) {
            DiscHeader(disc: disc, content: content, filter: filter)
                .padding(.horizontal, 20)
                .padding(.vertical, 16)

            Table(of: DiscRow.self, selection: $selection, columnCustomization: $columnCustomization) {
                TableColumn("Nr.") { row in
                    HStack(spacing: 4) {
                        // Abspielknopf vor jedem Titel; beim laufenden Titel Pause.
                        if let track = row.trackIndex {
                            TrackPlayButton(number: track + 1, isPlaying: track == model.currentTrack && model.isPlaying) {
                                model.toggleMiniDisc(track: track)
                            }
                            .disabled(!model.canControlPlayback)
                        }
                        if let track = row.trackIndex, track == model.currentTrack {
                            Image(systemName: model.isPlaying ? "speaker.wave.2.fill" : "speaker.fill")
                                .foregroundStyle(.tint)
                                .accessibilityLabel(model.isPlaying ? "Spielt: Titel \(track + 1)" : "Pausiert: Titel \(track + 1)")
                        } else {
                            Text(row.number)
                                .monospacedDigit()
                                .foregroundStyle(row.isGroup ? AnyShapeStyle(.readableSecondary) : AnyShapeStyle(.primary))
                        }
                    }
                }
                .width(min: 66, ideal: 70, max: 96)
                .customizationID("number")
                .disabledCustomizationBehavior(.visibility)

                TableColumn("Titel") { row in
                    if editingRow == row.id {
                        inlineEditor
                    } else {
                        TitleCell(row: row)
                    }
                }
                .customizationID("title")
                .disabledCustomizationBehavior(.visibility)

                TableColumn("Dauer") { row in
                    Text(row.duration)
                        .monospacedDigit()
                        .foregroundStyle(row.isGroup ? AnyShapeStyle(.readableSecondary) : AnyShapeStyle(.primary))
                }
                .width(min: 48, ideal: 64, max: 90)
                .alignment(.trailing)
                .customizationID("duration")

                TableColumn("Format") { row in
                    HStack(spacing: 4) {
                        Text(row.format)
                        if row.isProtected {
                            Image(systemName: "lock.fill")
                                .help("Geschützt: Dieser Titel lässt sich nicht bearbeiten.")
                        }
                    }
                    .foregroundStyle(row.isGroup ? AnyShapeStyle(.readableSecondary) : AnyShapeStyle(.primary))
                }
                .width(min: 56, ideal: 90, max: 140)
                .customizationID("format")
            } rows: {
                ForEach(rows) { row in
                    if let children = row.children {
                        DisclosureTableRow(row, isExpanded: expansionBinding(for: row.id)) {
                            ForEach(children) { child in
                                trackRow(child)
                            }
                        }
                        .dropDestination(for: TrackDrag.self) { items in
                            // Auf eine Gruppe gezogen: ans Ende der Gruppe.
                            guard let drag = items.first, let first = row.firstChildTrack,
                                  let group = disc.layout.group(of: first) else { return }
                            if let index = drag.index {
                                model.moveTrack(index, to: .endOfGroup(group), undoManager: undoManager)
                            } else {
                                select(model.moveTracks(Set(drag.indices), .toGroup(group), undoManager: undoManager))
                            }
                        }
                    } else {
                        trackRow(row)
                    }
                }
            }
            .themedScrollBackground(.content)
            .contextMenu(forSelectionType: DiscRow.ID.self) { ids in
                contextMenu(for: ids)
            } primaryAction: { ids in
                if ids.count == 1, let id = ids.first { startEditing(id) }
            }
            .onChange(of: disc.trackCount) {
                // Nach dem Löschen stünden in der Auswahl die falschen Titel.
                selection = []
            }
            .focusedValue(\.trackCommands, trackCommands)
            .onDeleteCommand {
                // ⌫ oder Bearbeiten > Löschen: nur Titel, Gruppen-Zeilen zählen nicht.
                guard editingRow == nil else { return }
                model.requestDeleteTracks(selectedTracks)
            }
            .onKeyPress(.space) {
                guard editingRow == nil, model.canControlPlayback else { return .ignored }
                model.togglePlayback()
                return .handled
            }
            .onKeyPress(.upArrow, phases: .down) { press in
                moveSelection(by: -1, modifiers: press.modifiers)
            }
            .onKeyPress(.downArrow, phases: .down) { press in
                moveSelection(by: 1, modifiers: press.modifiers)
            }
            .onKeyPress(.return) {
                guard editingRow == nil, selection.count == 1, let id = selection.first, model.canEdit else {
                    return .ignored
                }
                startEditing(id)
                return .handled
            }
            .overlay {
                if disc.trackCount == 0 {
                    ContentUnavailableView {
                        Label("Leere Disc", systemImage: "opticaldisc")
                    } description: {
                        Text(model.canUpload
                             ? "Ziehe Audiodateien hierher oder wähle „Titel hinzufügen …“ (⌘O)."
                             : "Auf dieser Disc sind keine Titel.")
                    }
                }
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            // Die ganze Warteschlange steht in der Seitenleiste; hier nur die laufende Übertragung.
            // Die Leiste lässt sich am oberen Rand höher oder flacher ziehen.
            if model.uploads.isRunning {
                UploadQueueView(availableHeight: areaHeight)
            }
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { areaHeight = $0 }
        .onDrop(of: AudioDrop.acceptedTypes, isTargeted: $isDropTargeted) { providers in
            guard model.canUpload else { return false }
            model.addDrop(providers)
            return true
        }
        .overlay {
            if isDropTargeted {
                DropHighlight(canDrop: model.canUpload, mode: model.uploads.mode)
            }
        }
        .onChange(of: editorFocused) { _, focused in
            // Wie im Finder: Klick woandershin übernimmt den neuen Titel.
            if !focused, editingRow != nil { commitInlineEdit() }
        }
    }

    /// Eine Track-Zeile: lässt sich ziehen, mit allen ausgewählten Titeln, wenn sie dazugehört;
    /// ein darauf abgelegter Track nimmt ihren Platz ein, mehrere kommen davor oder dahinter.
    private func trackRow(_ row: DiscRow) -> some TableRowContent<DiscRow> {
        TableRow(row)
            .draggable(dragPayload(for: row))
            .dropDestination(for: TrackDrag.self) { items in
                guard let drag = items.first, let target = row.trackIndex else { return }
                if let index = drag.index {
                    model.moveTrack(index, to: .track(target), undoManager: undoManager)
                } else {
                    select(model.moveTracks(Set(drag.indices), .onto(target), undoManager: undoManager))
                }
            }
    }

    private func dragPayload(for row: DiscRow) -> TrackDrag {
        guard let index = row.trackIndex else { return TrackDrag(indices: []) }
        let selected = selectedTracks
        return selected.contains(index) && selected.count > 1 ? TrackDrag(indices: Array(selected)) : TrackDrag(index: index)
    }

    /// Wählt die verschobenen Titel an ihrem neuen Platz aus.
    private func select(_ tracks: Set<Int>?) {
        guard let tracks else { return }
        selection = Set(tracks.map { DiscRow.ID.track($0) })
    }

    // MARK: - Verschieben per Tastatur

    /// ⌥⌘↑ und ⌥⌘↓ verschieben die ausgewählten Titel um eine Stelle.
    private func moveSelection(by offset: Int, modifiers: EventModifiers) -> KeyPress.Result {
        guard modifiers == [.command, .option], editingRow == nil else { return .ignored }
        let tracks = selectedTracks
        guard !tracks.isEmpty else { return .ignored }
        guard model.canEdit else { return .handled }
        if tracks.count == 1, let index = tracks.first {
            let target = index + offset
            guard (0..<disc.trackCount).contains(target) else { return .handled }
            model.moveTrack(index, to: .track(target), undoManager: undoManager)
            selection = [.track(target)]
        } else {
            select(model.moveTracks(tracks, .shift(offset), undoManager: undoManager))
        }
        return .handled
    }

    // MARK: - Inline umbenennen

    private var inlineEditor: some View {
        TextField("Titel", text: $draft, prompt: Text("Ohne Titel"))
            .textFieldStyle(.plain)
            .focused($editorFocused)
            .onSubmit { commitInlineEdit() }
            .onExitCommand { cancelInlineEdit() }
            .onChange(of: draft) {
                if draft.count > TitleLimits.maxHalfWidthLength {
                    draft = String(draft.prefix(TitleLimits.maxHalfWidthLength))
                }
            }
            .onAppear {
                DispatchQueue.main.async { editorFocused = true }
            }
    }

    /// Was das Menü „Titel“ mit der Auswahl tun kann.
    private var trackCommands: TrackCommands {
        var commands = TrackCommands()
        // Offene Dialoge und das Bearbeiten in der Tabelle haben Vorrang vor Menükürzeln.
        guard editingRow == nil, model.renameRequest == nil, model.deleteRequest == nil, model.cacheCleanup == nil,
              model.problem == nil else {
            return commands
        }
        let tracks = selectedTracks.sorted()
        let editable = model.canEdit
        commands.trackCount = tracks.count
        if selection.count == 1, let id = selection.first {
            switch id {
            case .track(let index):
                if model.canControlPlayback { commands.play = { model.control(.playTrack(index)) } }
                if editable { commands.rename = { startEditing(id) } }
            case .group:
                if editable, let group = layoutGroup(for: id) {
                    commands.rename = { startEditing(id) }
                    commands.dissolveGroup = { model.dissolveGroup(group, undoManager: undoManager) }
                }
            }
        }
        guard editable, !tracks.isEmpty, let first = tracks.first, let last = tracks.last else { return commands }
        if first > 0 { commands.moveUp = { _ = moveSelection(by: -1, modifiers: [.command, .option]) } }
        if last + 1 < disc.trackCount { commands.moveDown = { _ = moveSelection(by: 1, modifiers: [.command, .option]) } }
        if tracks.count == selection.count, model.canGroup(tracks) { commands.createGroup = { createGroup(from: tracks) } }
        commands.delete = { model.requestDeleteTracks(Set(tracks)) }
        return commands
    }

    /// Ausgewählte Titel (ohne Gruppen-Zeilen).
    private var selectedTracks: Set<Int> {
        Set(selection.compactMap { id in
            if case .track(let index) = id { return index }
            return nil
        })
    }

    /// Aktueller Stand der Disc. Aktionen lesen ihn aus dem Modell, weil eine Ansicht, die
    /// sich ein Closure gemerkt hat, noch den alten Stand enthalten kann.
    private var currentDisc: Disc { model.disc ?? disc }

    /// Index in `Disc.layout.groups` für eine Gruppen-Zeile.
    private func layoutGroup(for id: DiscRow.ID) -> Int? {
        let current = currentDisc
        guard case .group(let groupIndex) = id,
              let first = current.groups.first(where: { $0.index == groupIndex })?.tracks.first?.index
        else { return nil }
        return current.layout.group(of: first)
    }

    private func startEditing(_ id: DiscRow.ID) {
        guard model.canEdit else { return }
        switch id {
        case .track(let index):
            guard let track = currentDisc.tracks.first(where: { $0.index == index }) else { return }
            draft = track.title
        case .group:
            guard let group = layoutGroup(for: id).flatMap({ currentDisc.layout.groups[safe: $0] }) else { return }
            draft = group.title
        }
        selection = [id]
        editingRow = id
    }

    private func commitInlineEdit() {
        guard let id = editingRow else { return }
        editingRow = nil
        let target: RenameRequest.Target
        switch id {
        case .track(let index): target = .track(index)
        case .group: guard let group = layoutGroup(for: id) else { return }; target = .group(group)
        }
        guard model.titlesFit(target, title: TitleSanitizer.halfWidth(draft), fullWidthTitle: nil) else {
            model.problem = ErrorHelp.titleSpaceFull()
            return
        }
        switch target {
        case .track(let index): model.renameTrack(index, title: draft, fullWidthTitle: nil, undoManager: undoManager)
        case .group(let group): model.renameGroup(group, title: draft, fullWidthTitle: nil, undoManager: undoManager)
        case .disc, .queueItem: break
        }
    }

    /// Fasst die Titel zu einer Gruppe „Neue Gruppe“ zusammen und lässt sie gleich benennen.
    private func createGroup(from tracks: [Int]) {
        guard model.createGroup(from: tracks, title: String(localized: "Neue Gruppe"), undoManager: undoManager) != nil,
              let first = tracks.min(),
              let group = currentDisc.groups.first(where: { !$0.isUngrouped && $0.tracks.first?.index == first })
        else { return }
        startEditing(.group(group.index))
    }

    private func cancelInlineEdit() {
        editingRow = nil
    }

    // MARK: - Kontextmenü

    @ViewBuilder
    private func contextMenu(for ids: Set<DiscRow.ID>) -> some View {
        let layout = currentDisc.layout
        let tracks = ids.compactMap { id -> Int? in
            if case .track(let index) = id { return index }
            return nil
        }.sorted()

        if ids.count == 1, case .track(let index) = ids.first {
            Button("Abspielen") { model.control(.playTrack(index)) }
                .disabled(!model.canControlPlayback)
            Divider()
            Button("Umbenennen") { startEditing(.track(index)) }
                .disabled(!model.canEdit)
            Button("Umbenennen mit vollbreitem Titel …") { model.requestTrackRename(index) }
                .disabled(!model.canEdit)
            Divider()
            Button("Nach oben verschieben") {
                model.moveTrack(index, to: .track(index - 1), undoManager: undoManager)
                selection = [.track(index - 1)]
            }
            .disabled(!model.canEdit || index == 0)
            Button("Nach unten verschieben") {
                model.moveTrack(index, to: .track(index + 1), undoManager: undoManager)
                selection = [.track(index + 1)]
            }
            .disabled(!model.canEdit || index + 1 >= disc.trackCount)

            Divider()
            if layout.group(of: index) != nil {
                Button("Aus Gruppe entfernen") {
                    model.moveTrack(index, to: .outOfGroup, undoManager: undoManager)
                }
                .disabled(!model.canEdit)
            }
            let otherGroups = layout.groups.indices.filter { $0 != layout.group(of: index) }
            if !otherGroups.isEmpty {
                Menu("In Gruppe verschieben") {
                    ForEach(otherGroups, id: \.self) { group in
                        Button(layout.groups[group].title.isEmpty
                               ? String(localized: "Gruppe ohne Namen") : layout.groups[group].title) {
                            model.moveTrack(index, to: .endOfGroup(group), undoManager: undoManager)
                        }
                    }
                }
                .disabled(!model.canEdit)
            }
        }

        if !tracks.isEmpty, tracks.count == ids.count {
            Button(tracks.count == 1 ? "Gruppe aus diesem Titel erstellen" : "Gruppe aus \(tracks.count) Titeln erstellen") {
                createGroup(from: tracks)
            }
            .disabled(!model.canEdit || !model.canGroup(tracks))
        }

        if !tracks.isEmpty, tracks.count == ids.count {
            Divider()
            Button(tracks.count == 1 ? "Titel löschen …" : "\(tracks.count) Titel löschen …", role: .destructive) {
                model.requestDeleteTracks(Set(tracks))
            }
            .disabled(!model.canEdit)
        }

        if ids.count == 1, let id = ids.first, case .group = id, let group = layoutGroup(for: id) {
            Button("Gruppe umbenennen") { startEditing(id) }
                .disabled(!model.canEdit)
            Button("Gruppe umbenennen mit vollbreitem Namen …") { model.requestGroupRename(group) }
                .disabled(!model.canEdit)
            Divider()
            Button("Gruppe auflösen") { model.dissolveGroup(group, undoManager: undoManager) }
                .disabled(!model.canEdit)
        }
        if ids.isEmpty {
            Button("Disc umbenennen …") { model.requestDiscRename() }
                .disabled(!model.canEdit)
        }
    }

    /// Gruppen sind anfangs aufgeklappt.
    private func expansionBinding(for id: DiscRow.ID) -> Binding<Bool> {
        Binding {
            !collapsedGroups.contains(id)
        } set: { expanded in
            if expanded {
                collapsedGroups.remove(id)
            } else {
                collapsedGroups.insert(id)
            }
        }
    }
}

private struct TitleCell: View {
    let row: DiscRow

    var body: some View {
        HStack(spacing: 6) {
            if row.isGroup {
                Image(systemName: "folder")
                    .foregroundStyle(.readableSecondary)
            }
            if row.title.isEmpty && row.fullWidthTitle == nil {
                Text(row.isGroup ? "Gruppe ohne Namen" : "Ohne Titel")
                    .foregroundStyle(.readableTertiary)
            } else {
                Text(row.title.isEmpty ? (row.fullWidthTitle ?? "") : row.title)
                    .fontWeight(row.isGroup ? .semibold : .regular)
                if let fullWidth = row.fullWidthTitle, !row.title.isEmpty, fullWidth != row.title {
                    Text(fullWidth)
                        .foregroundStyle(.readableSecondary)
                }
            }
        }
        .lineLimit(1)
        .help(row.fullWidthTitle.map { "\(row.title)\n\($0)" } ?? row.title)
    }
}

private struct DiscHeader: View {
    @Environment(AppModel.self) private var model
    let disc: Disc
    let content: AppModel.ContentState
    let filter: TrackFilter

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(disc.title.isEmpty ? String(localized: "Ohne Titel") : disc.title)
                            .font(.title.bold())
                            .foregroundStyle(disc.title.isEmpty ? AnyShapeStyle(.readableSecondary) : AnyShapeStyle(.primary))
                            .onTapGesture(count: 2) { model.requestDiscRename() }
                        if model.canEdit {
                            Button {
                                model.requestDiscRename()
                            } label: {
                                Image(systemName: "pencil")
                            }
                            .buttonStyle(.borderless)
                            .help("Disc umbenennen")
                        }
                    }
                    if !disc.fullWidthTitle.isEmpty {
                        Text(disc.fullWidthTitle)
                            .font(.title3)
                            .foregroundStyle(.readableSecondary)
                            .textSelection(.enabled)
                    }
                }
                Spacer(minLength: 12)
                LoadingStatus(content: content)
                if let reason = model.editingBlockedReason {
                    Label(disc.writeProtected ? "Schreibgeschützt" : "Nicht beschreibbar", systemImage: "lock.fill")
                        .foregroundStyle(.readableSecondary)
                        .help(reason)
                }
            }

            // Die Belegung als Balken steht in der Seitenleiste.
            HStack {
                Text(summary)
                Spacer()
                Text(FreeTime.text(disc, in: model.uploads.mode))
                    .help(FreeTime.help(disc))
            }
            .font(.callout)
            .monospacedDigit()
            .foregroundStyle(.readableSecondary)
        }
    }

    /// „6 Titel · 24:15 belegt“, für eine Gruppe „Gruppe „Seite A“ · 3 Titel · 12:34“.
    private var summary: String {
        func count(_ n: Int) -> String { n == 1 ? String(localized: "1 Titel") : String(localized: "\(n) Titel") }
        if filter != .all,
           let entry = SidebarEntry.entries(for: disc).first(where: { $0.item.trackFilter == filter }) {
            let name = entry.layoutGroup == nil ? entry.title : String(localized: "Gruppe „\(entry.title)“")
            return "\(name) · \(count(entry.trackCount)) · \(formatFrames(entry.frames))"
        }
        return String(localized: "\(count(disc.trackCount)) · \(formatFrames(disc.usedFrames)) belegt")
    }
}

/// Fortschritt oder Fehler des letzten Lade- oder Schreibvorgangs, kompakt für den Kopfbereich.
struct LoadingStatus: View {
    @Environment(AppModel.self) private var model
    let content: AppModel.ContentState

    var body: some View {
        if let activity = model.activity {
            HStack(spacing: 6) {
                ProgressView().controlSize(.small)
                Text(activity)
                    .foregroundStyle(.readableSecondary)
            }
        } else {
            switch content {
            case .loading(let done, let total):
                HStack(spacing: 6) {
                    ProgressView().controlSize(.small)
                    Text(loadingText(done: done, total: total))
                        .foregroundStyle(.readableSecondary)
                        .monospacedDigit()
                }
            case .failed(let problem):
                Label("Lesen fehlgeschlagen", systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
                    .help(problem.text)
            default:
                EmptyView()
            }
        }
    }
}

func loadingText(done: Int, total: Int) -> String {
    total == 0 ? String(localized: "Lese Disc …") : String(localized: "Lese Titel \(min(done + 1, total)) von \(total) …")
}

/// Aktionen für die ausgewählten Titel, für den Abschnitt „Ausgewählte Titel“ im Menü „Disc“.
/// `nil` heißt: geht gerade nicht.
struct TrackCommands {
    var trackCount = 0
    var play: (() -> Void)?
    var rename: (() -> Void)?
    var moveUp: (() -> Void)?
    var moveDown: (() -> Void)?
    var createGroup: (() -> Void)?
    var dissolveGroup: (() -> Void)?
    var delete: (() -> Void)?
}

extension FocusedValues {
    @Entry var trackCommands: TrackCommands?
}
