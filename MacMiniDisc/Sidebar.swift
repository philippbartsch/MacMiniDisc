import NetMDKit
import SwiftUI

/// Was in der Seitenleiste ausgewählt ist.
enum SidebarItem: Hashable {
    /// Alle Titel der Disc.
    case disc
    /// Eine Gruppe (Position in `Disc.groups`).
    case group(Int)
    /// Titel ohne Gruppe, wenn die Disc Gruppen hat.
    case ungrouped
    /// Die Warteschlange.
    case queue
    /// Die Audio-CD im Laufwerk des Mac.
    case cd

    /// Welche Titel die Tabelle zeigt; `nil` für Einträge ohne Titeltabelle.
    var trackFilter: TrackFilter? {
        switch self {
        case .disc: .all
        case .group(let index): .group(index)
        case .ungrouped: .ungrouped
        case .queue, .cd: nil
        }
    }

    /// Die Auswahl, die zur (neuen) Disc passt: Eine Gruppe, die es nicht mehr gibt, fällt
    /// auf die ganze Disc zurück.
    func validated(for disc: Disc?) -> SidebarItem {
        switch self {
        case .disc, .queue, .cd:
            return self
        case .group, .ungrouped:
            guard let disc, SidebarEntry.entries(for: disc).contains(where: { $0.item == self }) else { return .disc }
            return self
        }
    }
}

#if DEBUG
extension SidebarItem {
    /// Für Testhilfen: „disc“, „queue“, „ungrouped“ oder „group:1“.
    init?(debugName: String) {
        switch debugName {
        case "disc": self = .disc
        case "queue": self = .queue
        case "cd": self = .cd
        case "ungrouped": self = .ungrouped
        default:
            guard debugName.hasPrefix("group:"), let index = Int(debugName.dropFirst(6)) else { return nil }
            self = .group(index)
        }
    }
}
#endif

/// Welche Titel die Titeltabelle zeigt.
enum TrackFilter: Equatable {
    case all
    /// Die Titel einer Gruppe (Position in `Disc.groups`).
    case group(Int)
    case ungrouped
}

/// Ein Eintrag unter der Disc in der Seitenleiste: eine Gruppe oder „Ohne Gruppe“.
struct SidebarEntry: Identifiable, Equatable {
    let item: SidebarItem
    let title: String
    let trackCount: Int
    /// Spielzeit in Frames.
    let frames: Int
    /// Die Gruppe in `Disc.layout.groups`, in die abgelegte Titel kommen; `nil` für „Ohne Gruppe“.
    let layoutGroup: Int?

    var id: SidebarItem { item }

    /// Die Gruppen in Disc-Reihenfolge, dahinter „Ohne Gruppe“, falls die Disc Gruppen und
    /// zugleich Titel ohne Gruppe hat. Eine Disc ohne Gruppen hat keine Einträge.
    static func entries(for disc: Disc) -> [SidebarEntry] {
        guard disc.hasGroups else { return [] }
        let layout = disc.layout
        let groups = disc.groups
            .filter { !$0.isUngrouped && !$0.tracks.isEmpty }
            .sorted { ($0.tracks.first?.index ?? .max) < ($1.tracks.first?.index ?? .max) }
            .map { group in
                SidebarEntry(
                    item: .group(group.index),
                    title: (group.title ?? "").isEmpty ? String(localized: "Gruppe ohne Namen") : group.title ?? "",
                    trackCount: group.tracks.count,
                    frames: group.tracks.reduce(0) { $0 + $1.duration },
                    layoutGroup: group.tracks.first.flatMap { layout.group(of: $0.index) }
                )
            }
        let loose = disc.groups.filter(\.isUngrouped).flatMap(\.tracks)
        guard !loose.isEmpty else { return groups }
        return groups + [SidebarEntry(item: .ungrouped, title: String(localized: "Ohne Gruppe"), trackCount: loose.count,
                                      frames: loose.reduce(0) { $0 + $1.duration }, layoutGroup: nil)]
    }
}

extension AppModel {
    /// Titel aus der Tabelle auf einen Eintrag der Seitenleiste gezogen: auf eine Gruppe ans
    /// Ende dieser Gruppe, auf „Ohne Gruppe“ (nur ein Titel) aus seiner Gruppe heraus.
    /// Liefert, ob die Titel verschoben werden.
    @discardableResult
    func dropTracks(_ tracks: [Int], on item: SidebarItem, undoManager: UndoManager?) -> Bool {
        guard canEdit, let disc, !tracks.isEmpty,
              let entry = SidebarEntry.entries(for: disc).first(where: { $0.item == item }) else { return false }
        let layout = disc.layout
        if let group = entry.layoutGroup {
            guard !tracks.allSatisfy({ layout.group(of: $0) == group }) else { return false }
            if tracks.count == 1 {
                moveTrack(tracks[0], to: .endOfGroup(group), undoManager: undoManager)
            } else {
                moveTracks(Set(tracks), .toGroup(group), undoManager: undoManager)
            }
            return true
        }
        guard tracks.count == 1, layout.group(of: tracks[0]) != nil else { return false }
        moveTrack(tracks[0], to: .outOfGroup, undoManager: undoManager)
        return true
    }
}

/// Platz, den die offenen Titel der Warteschlange auf der Disc brauchen werden.
struct QueueSpace: Equatable {
    /// Disc-Zeit in Frames (SP), die die offenen Titel belegen werden.
    let frames: Int
    /// Danach noch frei, in Frames (SP); negativ, wenn der Platz nicht reicht.
    let framesLeftAfter: Int
    /// Ob die Titel auf die Disc passen (Zeit und Anzahl der Titel).
    let fits: Bool

    /// `nil` ohne offene Titel.
    static func make(disc: Disc, tracks: [(duration: TimeInterval, format: Wireformat)]) -> QueueSpace? {
        guard !tracks.isEmpty else { return nil }
        let seconds = tracks.reduce(0) { $0 + $1.format.discSeconds(forDuration: $1.duration) }
        let frames = Int((seconds * Double(framesPerSecond)).rounded(.up))
        return QueueSpace(frames: frames, framesLeftAfter: disc.leftFrames - frames,
                          fits: UploadSpace.check(disc: disc, tracks: tracks) == .fits)
    }

    /// Zeile unter der Belegung: „nach Übertragung 16:11 frei“ (im Modus für neue Titel) oder
    /// „passt nicht, 3:12 fehlen“ (in SP, wie die Meldung beim Übertragen).
    func text(in mode: RecordingMode) -> String {
        if fits {
            let after = formatFrames(max(framesLeftAfter, 0) * FreeTime.factor(mode))
            return String(localized: "nach Übertragung \(after) frei")
        }
        guard framesLeftAfter < 0 else { return String(localized: "passt nicht, zu viele Titel") }
        return String(localized: "passt nicht, \(formatFrames(-framesLeftAfter)) fehlen")
    }
}

extension AppModel {
    /// Platz für die offenen Titel der Warteschlange auf der eingelegten Disc.
    var queueSpace: QueueSpace? {
        guard let disc else { return nil }
        return QueueSpace.make(disc: disc, tracks: uploads.pendingItems.map { ($0.duration, $0.mode.wireformat) })
    }
}

/// Die Seitenleiste: zwei klar getrennte Bereiche, jeder mit Überschrift und eigenem Kasten,
/// mit eingelegter Audio-CD darüber ein dritter, „Im CD-Laufwerk“.
///
/// - „Auf der MiniDisc“: was schon auf der Disc steht. Durchgezogener Rahmen, neutrale Symbole:
///   die Disc mit allen Titeln, darunter ihre Gruppen, unten die Belegung.
/// - „Auf dem Mac“: die Warteschlange, Titel, die noch übertragen werden. Gestrichelter Rahmen
///   in der Akzentfarbe (wie „Übertragen“), mit den ersten Titeln der Liste.
///
/// Jeder Bereich ist als Ganzes Klickziel für seinen Eintrag (Warteschlange bzw. Disc); markiert
/// wird trotzdem nur die Zeile. Die Warteschlange steht oben, ein Pfeil zeigt von ihr auf die
/// Disc darunter, so wie die Titel wandern; die Disc steht so gleich über dem Mini-Player. Die Belegung zeigt schraffiert in der Akzentfarbe, wie viel Platz die
/// Warteschlange brauchen wird. Unten fest der Mini-Player.
struct SidebarView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.undoManager) private var undoManager
    @Environment(\.appearsActive) private var appearsActive
    @Binding var selection: SidebarItem
    /// Eintrag, über dem gerade Titel gezogen werden.
    @State private var dropTarget: SidebarItem?
    /// Audiodateien werden über die Warteschlange gezogen.
    @State private var isQueueTargeted = false
    @FocusState private var isFocused: Bool

    /// So viele Titel der Warteschlange stehen in der Seitenleiste, dahinter „+ 3 weitere“.
    static let queuePreviewLimit = 5

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                if model.cd.isPresent {
                    cdArea
                    FlowArrow(isActive: model.cd.isImporting && model.cd.importPurpose == .queue)
                }
                queueArea
                FlowArrow(isActive: hasWaitingItems)
                discArea
            }
            .padding(.horizontal, 10)
            .padding(.top, 6)
            .padding(.bottom, 12)
        }
        .focusable()
        .focusEffectDisabled()
        .focused($isFocused)
        .onKeyPress(.upArrow) { step(-1) }
        .onKeyPress(.downArrow) { step(1) }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            MiniPlayer()
        }
    }

    /// Auswahl in Akzentfarbe, solange die Seitenleiste den Fokus hat; sonst grau wie bei macOS.
    private var isEmphasized: Bool { isFocused && appearsActive }

    private var hasWaitingItems: Bool { !model.uploads.pendingItems.isEmpty }

    // MARK: - Auf der MiniDisc

    private var discArea: some View {
        VStack(alignment: .leading, spacing: 0) {
            AreaHeader(title: "Auf der MiniDisc", systemImage: "opticaldiscdrive")
            VStack(alignment: .leading, spacing: 0) {
                discRow
                if let disc = model.disc {
                    ForEach(SidebarEntry.entries(for: disc)) { entry in
                        entryRow(entry)
                    }
                    ThemedDivider()
                        .padding(.horizontal, 4)
                        .padding(.top, 5)
                    CapacityView(disc: disc, mode: model.uploads.mode, queue: model.queueSpace)
                }
            }
            .padding(4)
            .background { AreaBox(kind: .disc) }
        }
        // Der ganze Bereich wählt die Disc: Überschrift, Belegung und Ränder. Gruppen wählen sich selbst.
        .contentShape(Rectangle())
        .onTapGesture { select(.disc) }
    }

    @ViewBuilder
    private var discRow: some View {
        if let disc = model.disc {
            row(.disc, title: disc.title.isEmpty ? String(localized: "Ohne Titel") : disc.title,
                systemImage: "opticaldisc", count: disc.trackCount)
                .help("Alle Titel der Disc")
        } else {
            row(.disc, title: model.playerLink == .none ? String(localized: "Kein MD-Gerät") : String(localized: "Keine Disc"),
                systemImage: "opticaldisc", isDimmed: true)
        }
    }

    private func entryRow(_ entry: SidebarEntry) -> some View {
        row(entry.item, title: entry.title, systemImage: entry.layoutGroup == nil ? "music.note.list" : "folder",
            count: entry.trackCount, indent: 16)
            .help(entryHelp(entry))
            .dropDestination(for: TrackDrag.self) { drags, _ in
                guard let drag = drags.first else { return false }
                return model.dropTracks(drag.indices, on: entry.item, undoManager: undoManager)
            } isTargeted: { targeted in
                if targeted { dropTarget = entry.item } else if dropTarget == entry.item { dropTarget = nil }
            }
    }

    /// „3 Titel, 12:34“, dazu was Ablegen hier bewirkt, wenn die Disc beschreibbar ist.
    private func entryHelp(_ entry: SidebarEntry) -> String {
        let duration = formatFrames(entry.frames)
        let summary = entry.trackCount == 1 ? String(localized: "1 Titel, \(duration)")
            : String(localized: "\(entry.trackCount) Titel, \(duration)")
        guard model.canEdit else { return summary }
        return entry.layoutGroup == nil
            ? String(localized: "\(summary). Einen Titel hierher ziehen, um ihn aus seiner Gruppe zu nehmen.")
            : String(localized: "\(summary). Titel hierher ziehen, um sie in diese Gruppe zu verschieben.")
    }

    // MARK: - Im CD-Laufwerk

    /// Die Audio-CD im Laufwerk des Mac, nur wenn eine eingelegt ist: Album, Interpret, Anzahl
    /// und Spielzeit, beim Lesen „liest Infos …“, beim Einlesen der Fortschritt.
    private var cdArea: some View {
        let cd = model.cd
        return VStack(alignment: .leading, spacing: 0) {
            AreaHeader(title: "Im CD-Laufwerk", systemImage: "opticaldisc.fill")
            VStack(alignment: .leading, spacing: 0) {
                row(.cd, title: cd.album.isEmpty ? String(localized: "Audio-CD") : cd.album,
                    systemImage: "opticaldisc.fill", count: cd.tracks.count)
                    .help("Die CD im Laufwerk des Mac. Titel daraus kommen erst auf deinen Wunsch in die Warteschlange.")
                ThemedDivider()
                    .padding(.horizontal, 4)
                    .padding(.top, 5)
                VStack(alignment: .leading, spacing: 1) {
                    if !cd.artist.isEmpty {
                        Text(cd.artist)
                            .font(.callout)
                            .lineLimit(1)
                            .truncationMode(.tail)
                    }
                    Text(CDSummary.sidebarDetail(cd))
                        .font(.caption)
                        .monospacedDigit()
                        .lineLimit(1)
                        .foregroundStyle(.readableSecondary)
                }
                .padding(.leading, 30)
                .padding(.trailing, 7)
                .padding(.top, 7)
                .padding(.bottom, 4)
            }
            .padding(4)
            .background { AreaBox(kind: .cd) }
        }
        .contentShape(Rectangle())
        .onTapGesture { select(.cd) }
    }

    // MARK: - Auf dem Mac

    private var queueArea: some View {
        let summary = model.queueSummary
        let items = model.uploads.items
        let shown = items.prefix(Self.queuePreviewLimit)
        return VStack(alignment: .leading, spacing: 0) {
            // Rechts daneben der Weg zum Playlist-Composer: Seine Playlists liegen auf dem Mac, und
            // aus ihm kommen die Titel in die Warteschlange darunter.
            AreaHeader(title: "Auf dem Mac", systemImage: "laptopcomputer") {
                ComposerButton()
            }
            VStack(alignment: .leading, spacing: 0) {
                row(.queue, title: String(localized: "Warteschlange"),
                    systemImage: model.uploads.isRunning ? "arrow.down.circle" : "tray.full",
                    count: summary.badge, iconTint: AnyShapeStyle(.tint))
                    .help("Titel, die auf die Disc sollen. Audiodateien lassen sich hierher ziehen.")
                // Dieselbe Trennlinie wie bei der Disc über der Belegung.
                ThemedDivider()
                    .padding(.horizontal, 4)
                    .padding(.top, 5)
                VStack(alignment: .leading, spacing: 0) {
                    // Unter der Zeile statt darin: So ist die Markierung der Warteschlange so hoch
                    // wie die der Disc.
                    Text(summary.detail)
                        .font(.caption)
                        .monospacedDigit()
                        .lineLimit(1)
                        .foregroundStyle(summary.isWarning ? AnyShapeStyle(.orange) : AnyShapeStyle(.readableSecondary))
                        .padding(.leading, 30)
                        .padding(.top, 7)
                        .padding(.bottom, 3)
                    ForEach(shown) { item in
                        QueuePreviewRow(item: item)
                    }
                    if items.count > shown.count {
                        Text("+ \(items.count - shown.count) weitere")
                            .font(.caption)
                            .foregroundStyle(.readableSecondary)
                            .padding(.leading, 30)
                            .padding(.vertical, 2)
                    }
                    if items.isEmpty {
                        Text("Audiodateien hierher ziehen")
                            .font(.caption)
                            .foregroundStyle(.readableTertiary)
                            .padding(.leading, 30)
                            .padding(.vertical, 2)
                    }
                }
                .padding(.bottom, 3)
            }
            .padding(4)
            .background { AreaBox(kind: .queue, isTargeted: isQueueTargeted) }
            .onDrop(of: AudioDrop.acceptedTypes, isTargeted: $isQueueTargeted) { providers in
                model.addDrop(providers)
                return true
            }
        }
        // Der ganze Bereich wählt die Warteschlange: Überschrift, Titel und Ränder.
        .contentShape(Rectangle())
        .onTapGesture { select(.queue) }
    }

    // MARK: - Auswahl

    private func row(_ item: SidebarItem, title: String, systemImage: String, count: Int = 0, indent: CGFloat = 0,
                     iconTint: AnyShapeStyle = AnyShapeStyle(.readableSecondary), isDimmed: Bool = false) -> some View {
        SidebarRow(title: title, systemImage: systemImage, count: count, indent: indent, iconTint: iconTint, isSelected: selection == item,
                   isEmphasized: isEmphasized, isDropTarget: dropTarget == item, isDimmed: isDimmed)
            // Je ein halber Punkt Luft über und unter der Markierung, die mitklickt: Zwischen zwei
            // Zeilen bleibt kein toter Spalt, der den ganzen Bereich wählen würde.
            .padding(.vertical, 0.5)
            .contentShape(Rectangle())
            .onTapGesture { select(item) }
            .accessibilityAction { select(item) }
    }

    private func select(_ item: SidebarItem) {
        selection = item
        isFocused = true
    }

    /// Alle wählbaren Einträge von oben nach unten, für die Pfeiltasten.
    private var order: [SidebarItem] {
        (model.cd.isPresent ? [.cd] : []) + [.queue, .disc]
            + (model.disc.map { SidebarEntry.entries(for: $0).map(\.item) } ?? [])
    }

    private func step(_ offset: Int) -> KeyPress.Result {
        guard let index = order.firstIndex(of: selection) else { return .ignored }
        let next = index + offset
        if order.indices.contains(next) { selection = order[next] }
        return .handled
    }
}

/// Überschrift eines Bereichs: wo die Titel darunter liegen, „Auf der MiniDisc“ oder „Auf dem Mac“.
/// Rechts kann ein kleiner Knopf stehen (`accessory`); er macht die Zeile nicht höher.
private struct AreaHeader<Accessory: View>: View {
    let title: LocalizedStringKey
    let systemImage: String
    @ViewBuilder var accessory: Accessory

    var body: some View {
        HStack(spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: systemImage)
                    .font(.system(size: 10, weight: .semibold))
                Text(title)
                    .textCase(.uppercase)
                    .tracking(0.6)
            }
            .foregroundStyle(.readableSecondary)
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 8)
            accessory
        }
        .font(.system(size: 10, weight: .bold, design: .monospaced))
        .lineLimit(1)
        // Nur links eingerückt wie die Zeilen im Kasten; rechts schließt ein Knopf bündig mit
        // dem Kasten darunter ab.
        .padding(.leading, 4)
        .padding(.bottom, 6)
    }
}

extension AreaHeader where Accessory == EmptyView {
    init(title: LocalizedStringKey, systemImage: String) {
        self.init(title: title, systemImage: systemImage) { EmptyView() }
    }
}

/// Öffnet den Playlist-Planer oder holt ihn nach vorn: ein Klemmbrett rechts in der Überschrift
/// „Auf dem Mac“, bündig mit der rechten Kante der Warteschlange darunter. Klein im technischen
/// Look, nur das Symbol; der Name steht im Tooltip.
private struct ComposerButton: View {
    @Environment(\.openWindow) private var openWindow
    /// Gedrückt, solange die Maus auf dem Knopf unten ist (die Maus geht an `MouseArea`).
    @State private var isPressed = false

    var body: some View {
        Button(action: open) {
            // Ein Notizzettel; „music.note.list“ steht schon für „Ohne Gruppe“.
            Image(systemName: "list.bullet.clipboard")
                .font(.system(size: 11, weight: .semibold))
                .frame(width: 10)
        }
        .buttonStyle(MiniBoxButtonStyle(isActive: isPressed))
        // Maus und Tooltip über AppKit: `.help` zeigte sich an diesem kleinen Knopf in der
        // Seitenleiste nicht. Tastatur und VoiceOver bedienen weiter den Knopf darunter.
        .overlay {
            MouseArea(toolTip: String(localized: "Playlist-Planer öffnen"), isPressed: $isPressed, action: open)
        }
        // Etwas höher als die Schrift der Überschrift: Der Kasten ragt darüber hinaus, die
        // Zeile bleibt gleich hoch.
        .padding(.vertical, -4)
        .accessibilityLabel("Playlist-Planer öffnen")
    }

    private func open() {
        openWindow(id: PlaylistComposerView.windowID)
    }
}

/// Klickfläche mit Tooltip aus AppKit über einem SwiftUI-Knopf. Der Tooltip eines `NSView` kommt
/// verlässlich, auch in der Scroll-Ansicht der Seitenleiste; ein Klick löst `action` aus, wenn die
/// Maus über der Fläche losgelassen wird, wie bei einem Knopf.
private struct MouseArea: NSViewRepresentable {
    let toolTip: String
    @Binding var isPressed: Bool
    let action: () -> Void

    func makeNSView(context: Context) -> AreaView {
        let view = AreaView()
        update(view)
        return view
    }

    func updateNSView(_ view: AreaView, context: Context) {
        update(view)
    }

    private func update(_ view: AreaView) {
        view.toolTip = toolTip
        view.action = action
        view.onPress = { isPressed = $0 }
    }

    final class AreaView: NSView {
        var action: () -> Void = {}
        var onPress: (Bool) -> Void = { _ in }

        // Auch im Hintergrund: Der erste Klick öffnet den Planer, statt nur das Fenster zu holen.
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

        override func mouseDown(with event: NSEvent) {
            onPress(true)
        }

        override func mouseDragged(with event: NSEvent) {
            onPress(isInside(event))
        }

        override func mouseUp(with event: NSEvent) {
            onPress(false)
            if isInside(event) { action() }
        }

        private func isInside(_ event: NSEvent) -> Bool {
            bounds.contains(convert(event.locationInWindow, from: nil))
        }
    }
}

/// Kleiner Knopf im technischen Look für Überschriften: Kasten und Rahmen wie in der Symbolleiste,
/// aber nur so hoch wie nötig. `isActive` zeichnet ihn gedrückt.
private struct MiniBoxButtonStyle: ButtonStyle {
    var isActive = false
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(.primary)
            .padding(.horizontal, 7)
            .frame(height: 20)
            .background { ToolbarBox(isPressed: configuration.isPressed || isActive, isEnabled: isEnabled) }
            .contentShape(Rectangle())
    }
}

/// Kasten eines Bereichs: durchgezogen und neutral für die Disc, gestrichelt in der Akzentfarbe
/// für die Warteschlange (noch nicht auf der Disc). Werden Dateien darüber gezogen, wird der
/// Rahmen der Warteschlange durchgezogen und kräftiger.
private struct AreaBox: View {
    enum Kind { case disc, queue, cd }

    let kind: Kind
    var isTargeted = false
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: ToolbarStyle.cornerRadius, style: .continuous)
        switch kind {
        case .disc, .cd:
            shape
                .fill(colorScheme == .dark ? Color.white.opacity(0.05) : Theme.Surface.content.swatch.color.opacity(0.75))
                .overlay { shape.strokeBorder(ToolbarStyle.stroke(colorScheme), lineWidth: 1) }
        case .queue:
            shape
                .fill(Color.accentColor.opacity(isTargeted ? 0.16 : 0.06))
                .overlay {
                    shape.strokeBorder(Color.accentColor.opacity(isTargeted ? 1 : 0.6),
                                       style: StrokeStyle(lineWidth: isTargeted ? 2 : 1, dash: isTargeted ? [] : [4, 3]))
                }
        }
    }
}

/// Wählbare Zeile im technischen Look: kleiner Eckenradius, Anzahl in fester Breite.
private struct SidebarRow: View {
    let title: String
    let systemImage: String
    var count = 0
    var indent: CGFloat = 0
    var iconTint = AnyShapeStyle(.readableSecondary)
    let isSelected: Bool
    let isEmphasized: Bool
    var isDropTarget = false
    var isDimmed = false

    var body: some View {
        let onAccent = isSelected && isEmphasized
        HStack(spacing: 7) {
            Image(systemName: systemImage)
                .font(.system(size: 13))
                .foregroundStyle(onAccent ? AnyShapeStyle(.white) : iconTint)
                .frame(width: 18)
            Text(title)
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer(minLength: 4)
            if count > 0 {
                Text(count, format: .number)
                    .font(.system(size: 11, weight: .medium, design: .monospaced))
                    .foregroundStyle(onAccent ? AnyShapeStyle(.white.opacity(0.85)) : AnyShapeStyle(.readableSecondary))
            }
        }
        .foregroundStyle(onAccent ? AnyShapeStyle(.white) : isDimmed ? AnyShapeStyle(.readableSecondary) : AnyShapeStyle(.primary))
        .padding(.leading, 5 + indent)
        .padding(.trailing, 7)
        .padding(.vertical, 4)
        .frame(maxWidth: .infinity, minHeight: 24, alignment: .leading)
        .background {
            if isSelected {
                RoundedRectangle(cornerRadius: 3, style: .continuous)
                    .fill(isEmphasized ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.primary.opacity(0.11)))
            }
        }
        .overlay {
            if isDropTarget {
                RoundedRectangle(cornerRadius: 3, style: .continuous).strokeBorder(Color.accentColor, lineWidth: 2)
            }
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
    }
}

/// Ein Titel der Warteschlange in der Seitenleiste: Zustand, Name, Dauer oder Fortschritt.
private struct QueuePreviewRow: View {
    let item: UploadItem

    var body: some View {
        HStack(spacing: 6) {
            icon
                .font(.system(size: 10))
                .frame(width: 12)
            Text(item.title)
                .font(.callout)
                .lineLimit(1)
                .truncationMode(.middle)
                .foregroundStyle(item.isFinished ? AnyShapeStyle(.readableSecondary) : AnyShapeStyle(.primary))
            Spacer(minLength: 4)
            Text(trailing)
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(.readableSecondary)
        }
        .padding(.leading, 30)
        .padding(.trailing, 7)
        .padding(.vertical, 2)
        .help(item.url.path)
    }

    private var trailing: String {
        switch item.state {
        case .transferring(let fraction): "\(Int(fraction * 100)) %"
        default: formatDuration(item.duration)
        }
    }

    @ViewBuilder
    private var icon: some View {
        switch item.state {
        case .waiting:
            Image(systemName: "clock").foregroundStyle(.readableSecondary)
        case .preparing, .transferring, .finishing:
            Image(systemName: "arrow.down.circle.fill").foregroundStyle(.tint)
        case .done:
            Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
        case .failed:
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
        case .cancelled:
            Image(systemName: "minus.circle").foregroundStyle(.readableSecondary)
        }
    }
}

/// Belegung der Disc unten in ihrem Kasten. Die freie Zeit folgt dem Aufnahmemodus für neue
/// Titel, die Belegung bleibt Disc-Zeit (SP). Warten Titel, zeigt der Balken schraffiert, wie
/// viel Platz sie brauchen werden.
private struct CapacityView: View {
    let disc: Disc
    let mode: RecordingMode
    let queue: QueueSpace?

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            CapacityBar(total: disc.totalFrames, used: disc.usedFrames, queued: queue?.frames ?? 0,
                        fits: queue?.fits ?? true)
                .padding(.bottom, 3)
            Text(FreeTime.text(disc, in: mode))
                .font(.callout)
            Text("\(formatFrames(disc.usedFrames)) von \(formatFrames(disc.totalFrames)) belegt")
                .font(.caption)
                .foregroundStyle(.readableSecondary)
            if let queue {
                HStack(alignment: .top, spacing: 5) {
                    Hatching(color: queue.fits ? .accentColor : .orange)
                        .frame(width: 10, height: 8)
                        .clipShape(RoundedRectangle(cornerRadius: 1.5))
                        .padding(.top, 3)
                    Text(queue.text(in: mode))
                        .foregroundStyle(queue.fits ? AnyShapeStyle(.readableSecondary) : AnyShapeStyle(.orange))
                        .fixedSize(horizontal: false, vertical: true)
                }
                .font(.caption)
                .help("Schraffiert: Platz, den die Titel der Warteschlange auf der Disc brauchen werden.")
            }
        }
        .monospacedDigit()
        .padding(.horizontal, 7)
        .padding(.top, 7)
        .padding(.bottom, 4)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .help(FreeTime.help(disc))
        .accessibilityElement(children: .combine)
    }
}

/// Balken der Belegung: belegt durchgezogen und neutral, die Warteschlange schraffiert in der
/// Akzentfarbe (orange, wenn sie nicht passt), der Rest frei.
private struct CapacityBar: View {
    let total: Int
    let used: Int
    let queued: Int
    let fits: Bool

    var body: some View {
        GeometryReader { geometry in
            let width = geometry.size.width
            let scale = width / CGFloat(max(total, 1))
            let usedWidth = min(width, CGFloat(used) * scale)
            let queuedWidth = min(width - usedWidth, CGFloat(queued) * scale)
            let shape = RoundedRectangle(cornerRadius: 2, style: .continuous)
            ZStack(alignment: .leading) {
                shape.fill(.primary.opacity(0.08))
                HStack(spacing: 0) {
                    Rectangle().fill(.primary.opacity(0.55)).frame(width: usedWidth)
                    Hatching(color: fits ? .accentColor : .orange).frame(width: queuedWidth)
                }
                shape.strokeBorder(.primary.opacity(0.2), lineWidth: 1)
            }
            .clipShape(shape)
        }
        .frame(height: 8)
        .accessibilityLabel("Belegung")
    }
}

/// Schräge Streifen: Platz, der erst belegt wird. Auch im Playlist-Composer für die geschätzte
/// Zeit der Notizen.
struct Hatching: View {
    let color: Color

    var body: some View {
        Canvas { context, size in
            context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(color.opacity(0.25)))
            var path = Path()
            var x = -size.height
            while x < size.width {
                path.move(to: CGPoint(x: x, y: size.height))
                path.addLine(to: CGPoint(x: x + size.height, y: 0))
                x += 3.5
            }
            context.stroke(path, with: .color(color), lineWidth: 1.1)
        }
    }
}

/// Pfeil zwischen den Kästen: Titel gehen von der Warteschlange auf die Disc. In der
/// Akzentfarbe, solange Titel warten.
private struct FlowArrow: View {
    let isActive: Bool

    var body: some View {
        Image(systemName: "arrow.down")
            .font(.system(size: 11, weight: .bold))
            .foregroundStyle(isActive ? AnyShapeStyle(.tint) : AnyShapeStyle(.readableTertiary))
            .frame(maxWidth: .infinity)
            .padding(.top, 7)
            .padding(.bottom, 7)
            .help("Übertragen bringt die Titel der Warteschlange auf die Disc.")
            .accessibilityHidden(true)
    }
}
