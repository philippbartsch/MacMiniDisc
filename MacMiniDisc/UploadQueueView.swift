import NetMDKit
import SwiftUI

/// Die Warteschlange: Fortschritt je Titel, Abbrechen, Liste leeren. Als Leiste unter der
/// Titeltabelle (nur während einer Übertragung) oder als eigene Seite, wenn sie in der
/// Seitenleiste gewählt ist. „Übertragen“ steht in der Symbolleiste.
struct UploadQueueView: View {
    @Environment(AppModel.self) private var model
    /// Eigene Seite statt Leiste: volle Höhe, keine Linie oben.
    var isPage = false
    /// Als Leiste: Höhe des Bereichs aus Disc-Kopf, Tabelle und Leiste. Begrenzt, wie hoch sich
    /// die Leiste ziehen lässt.
    var availableHeight: CGFloat = 0

    /// Gemerkte Höhe der Liste; 0 = Standard (siehe `TransferPanelHeight`).
    @AppStorage(SettingsKey.transferPanelHeight) private var storedHeight: Double = 0
    /// Höhe beim Ziehen, bis die Maus losgelassen wird.
    @State private var dragHeight: CGFloat?
    @State private var dragStartHeight: CGFloat?
    /// Gemessene Höhe der Liste und der ganzen Leiste.
    @State private var listHeight: CGFloat = 0
    @State private var panelHeight: CGFloat = 0

    var body: some View {
        let uploads = model.uploads

        VStack(spacing: 0) {
            if !isPage {
                HousingSeam()
            }
            Group {
                if isPage && uploads.isRunning {
                    ViewThatFits(in: .horizontal) {
                        header
                        narrowHeader
                    }
                } else {
                    header
                }
            }
            // Knöpfe im technischen Look wie in der Symbolleiste: kleiner Radius, feiner Rahmen.
            .buttonStyle(ToolbarButtonStyle())
            .padding(.horizontal, isPage ? 20 : 16)
            .padding(.vertical, isPage ? 14 : 8)

            if case .doesNotFit(_, _, let message) = model.transferState {
                Label("Die wartenden Titel passen nicht auf die Disc. \(message) Entferne Titel oder wähle für neue Titel LP2 oder LP4.",
                      systemImage: "exclamationmark.triangle.fill")
                    .font(.callout)
                    .foregroundStyle(.warningTint)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 16)
                    .padding(.bottom, 8)
            }

            // Ohne Player oder beschreibbare Disc warten die Titel; „Übertragen“ ist dann aus.
            if !uploads.heldItems.isEmpty, let blocked = model.transferBlockedHelp {
                Label(blocked, systemImage: "info.circle")
                    .font(.callout)
                    .foregroundStyle(.readableSecondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 16)
                    .padding(.bottom, 8)
            }

            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(uploads.items) { item in
                        UploadRow(item: item)
                            .padding(.horizontal, 16)
                            .padding(.vertical, 5)
                            .contentShape(Rectangle())
                            .onTapGesture(count: 2) { model.requestQueueRename(item.id) }
                            .contextMenu { contextMenu(for: item) }
                            .modifier(QueueReordering(item: item))
                        if item.id != uploads.items.last?.id {
                            ThemedDivider().padding(.leading, 44)
                        }
                    }
                }
            }
            .modifier(ListHeight(isPage: isPage, height: fixedListHeight, maximum: maximumListHeight))
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { listHeight = $0 }
            .background {
                if isPage {
                    ThemedDivider().frame(maxHeight: .infinity, alignment: .top)
                    Rectangle().fill(SurfaceStyle(surface: .content)).padding(.top, 1)
                } else {
                    // Als Leiste ist in Retro nur die Kopfzeile Gehäuse, die Liste darunter liegt auf
                    // hellem Grund. Sonst liegt beides auf der Leiste.
                    RetroOnly {
                        ZStack(alignment: .top) {
                            Rectangle().fill(SurfaceStyle(surface: .window))
                            ThemedDivider(surface: .panel)
                        }
                    }
                }
            }
        }
        .themedBackground(isPage ? .window : .panel)
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { panelHeight = $0 }
        .overlay(alignment: .top) {
            if !isPage { resizeEdge }
        }
    }

    // MARK: - Kopfzeile

    /// Alles in einer Zeile.
    private var header: some View {
        HStack(spacing: 10) {
            title
            if model.uploads.isRunning {
                overallProgress
                    .frame(idealWidth: 80, maxWidth: 160)
            }
            Spacer()
            if isPage {
                LoudnessPicker()
            }
            if model.uploads.isRunning {
                cancelButton
            } else if model.uploads.hasFinishedItems {
                Button("Liste leeren") {
                    model.uploads.clearFinished()
                }
                .help("Entfernt übertragene, fehlgeschlagene und abgebrochene Titel aus der Liste.")
            }
            // Nach „Abbrechen“ lässt sich bis zum Ende nichts mehr starten; so bleibt Platz für
            // die Überschrift „Abbruch nach Titel …“.
            if isPage && !model.uploads.isCancelling {
                // Erst schrumpft der Balken, dann der Knopf.
                TransferButton()
                    .layoutPriority(model.uploads.isRunning ? 1 : 0)
            }
        }
    }

    /// Während der Übertragung auf der eigenen Seite, wenn eine Zeile nicht reicht: Balken und
    /// Lautstärke stehen darunter, damit Überschrift und Restzeit ganz zu lesen sind.
    private var narrowHeader: some View {
        VStack(spacing: 10) {
            HStack(spacing: 10) {
                title
                Spacer(minLength: 0)
                cancelButton
                if !model.uploads.isCancelling {
                    TransferButton(compact: true)
                }
            }
            HStack(spacing: 20) {
                overallProgress
                LoudnessPicker()
            }
        }
    }

    /// Überschrift, während der Übertragung mit der Restzeit darunter.
    private var title: some View {
        Label {
            VStack(alignment: .leading, spacing: 1) {
                Text(headline)
                if let minutes = model.uploads.remainingMinutes {
                    Text(RemainingTime.text(minutes: minutes))
                        .font(.subheadline)
                        .monospacedDigit()
                        .foregroundStyle(.readableSecondary)
                }
            }
            .lineLimit(model.uploads.isRunning ? 1 : nil)
        } icon: {
            Image(systemName: model.uploads.isRunning ? "arrow.down.circle" : "tray.full")
        }
        .font(.headline)
        .labelStyle(.titleAndIcon)
        .layoutPriority(model.uploads.isRunning ? 1 : 0)
    }

    private var overallProgress: some View {
        ProgressView(value: model.uploads.overallProgress)
            .themedTint(.transfer)
            .accessibilityLabel("Gesamtfortschritt")
    }

    private var cancelButton: some View {
        // Dass nach dem laufenden Titel Schluss ist, sagt die Überschrift daneben; der Knopf
        // bleibt kurz, damit er auch bei schmalem Fenster ganz zu lesen ist.
        Button(model.uploads.isCancelling ? "Wird abgebrochen …" : "Abbrechen") {
            model.uploads.cancel()
        }
        .fixedSize()
        .buttonStyle(ToolbarButtonStyle(isDestructive: true))
        .disabled(model.uploads.isCancelling)
        .help("Der Titel, der gerade übertragen wird, läuft noch zu Ende; danach wird keiner mehr übertragen, auch keiner, der schon aufbereitet ist. Titel, die auf „Übertragen“ warten, bleiben in der Liste.")
    }

    // MARK: - Höhe der Leiste

    /// Kante und Kopfzeile der Leiste, ohne die Liste.
    private var chromeHeight: CGFloat { max(0, panelHeight - listHeight) }

    private var maximumListHeight: CGFloat {
        TransferPanelHeight.maximum(available: availableHeight, chrome: chromeHeight)
    }

    /// Feste Höhe der Liste: beim Ziehen und wenn eine Höhe gemerkt ist; sonst `nil` (Standard).
    private var fixedListHeight: CGFloat? {
        if let dragHeight { return dragHeight }
        guard storedHeight > 0 else { return nil }
        return TransferPanelHeight.clamped(storedHeight, available: availableHeight, chrome: chromeHeight)
    }

    /// Greifkante am oberen Rand: Ziehen ändert die Höhe, Doppelklick stellt den Standard her.
    private var resizeEdge: some View {
        Capsule()
            .fill(.tertiary)
            .frame(width: 32, height: 4)
            .padding(.top, 3)
            .frame(maxWidth: .infinity)
            .frame(height: 8, alignment: .top)
            .contentShape(Rectangle())
            .pointerStyle(.rowResize)
            .onTapGesture(count: 2) { setListHeight(nil) }
            .gesture(
                DragGesture(minimumDistance: 1, coordinateSpace: .global)
                    .onChanged { value in
                        let start = dragStartHeight ?? listHeight
                        dragStartHeight = start
                        dragHeight = TransferPanelHeight.clamped(
                            start - value.translation.height, available: availableHeight, chrome: chromeHeight
                        )
                    }
                    .onEnded { _ in
                        setListHeight(dragHeight)
                        dragStartHeight = nil
                    }
            )
            .help("Ziehen ändert die Höhe der Leiste. Doppelklick stellt die Standardhöhe her.")
            .accessibilityElement()
            .accessibilityLabel("Höhe der Übertragungsleiste")
            .accessibilityValue(Text("\(Int(listHeight.rounded())) Punkt"))
            .accessibilityAdjustableAction { direction in
                let step: CGFloat = direction == .increment ? 40 : -40
                setListHeight(TransferPanelHeight.clamped(
                    listHeight + step, available: availableHeight, chrome: chromeHeight
                ))
            }
    }

    private func setListHeight(_ height: CGFloat?) {
        storedHeight = height.map(Double.init) ?? 0
        dragHeight = nil
    }

    @ViewBuilder
    private func contextMenu(for item: UploadItem) -> some View {
        Button("Umbenennen …") { model.requestQueueRename(item.id) }
            .disabled(!item.canRename)
        if item.state == .waiting {
            Button("An den Anfang") {
                let first = model.uploads.items.first { $0.state == .waiting }
                model.uploads.move(item.id, before: first?.id)
            }
            Button("Ans Ende") { model.uploads.move(item.id, before: nil) }
        }
        Divider()
        Button(item.isFinished ? "Aus der Liste entfernen" : "Nicht übertragen") { model.uploads.remove(item.id) }
            .disabled(item.isActive)
        Button("Im Finder zeigen") { NSWorkspace.shared.activateFileViewerSelecting([item.url]) }
    }

    private var headline: String {
        let uploads = model.uploads
        let items = uploads.items
        if uploads.isRunning {
            let (done, total) = uploads.runCounts
            // Abgebrochen: Der laufende Titel wird noch fertig übertragen, danach keiner mehr.
            if uploads.isCancelling, uploads.isTransferringTrack {
                return String(localized: "Abbruch nach Titel \(min(done + 1, total))")
            }
            return String(localized: "Übertrage Titel \(min(done + 1, total)) von \(total)")
        }
        let held = uploads.heldItems.count
        if held > 0 {
            // Dauer steht auf dem Knopf „Übertragen“.
            return held == 1 ? String(localized: "1 Titel wartet") : String(localized: "\(held) Titel warten")
        }
        let done = items.filter { if case .done = $0.state { return true } else { return false } }.count
        let failed = items.filter { if case .failed = $0.state { return true } else { return false } }.count
        var parts = [done == 1 ? String(localized: "1 Titel übertragen") : String(localized: "\(done) Titel übertragen")]
        if failed > 0 { parts.append(String(localized: "\(failed) fehlgeschlagen")) }
        return parts.joined(separator: ", ")
    }
}

/// Höhe der Liste: als Seite die volle Höhe; als Leiste die feste Höhe oder (Standard) so hoch
/// wie der Inhalt, höchstens `TransferPanelHeight.standard`.
private struct ListHeight: ViewModifier {
    var isPage: Bool
    var height: CGFloat?
    var maximum: CGFloat

    func body(content: Content) -> some View {
        if isPage {
            content.frame(maxHeight: .infinity)
        } else if let height {
            content.frame(height: height)
        } else {
            content
                .frame(maxHeight: min(TransferPanelHeight.standard, maximum))
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

private struct UploadRow: View {
    @Environment(AppModel.self) private var model
    let item: UploadItem

    var body: some View {
        HStack(spacing: 10) {
            icon
                .frame(width: 18)
            VStack(alignment: .leading, spacing: 3) {
                HStack {
                    Text(item.title)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .help(item.canRename ? String(localized: "\(item.url.path)\nDoppelklick zum Umbenennen") : item.url.path)
                    if !item.fullWidthTitle.isEmpty {
                        Text(item.fullWidthTitle)
                            .lineLimit(1)
                            .truncationMode(.tail)
                            .foregroundStyle(.readableSecondary)
                            .help("Vollbreiter Titel")
                    }
                    Text(item.mode.label)
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.readableSecondary)
                        .padding(.horizontal, 4)
                        .overlay(RoundedRectangle(cornerRadius: 3).strokeBorder(.readableSecondary.opacity(0.5)))
                        .help(item.mode.detail)
                    Spacer()
                    if let loudness {
                        Text(loudness.text)
                            .font(.caption)
                            .monospacedDigit()
                            .foregroundStyle(loudness.isLimited ? AnyShapeStyle(.cautionTint) : AnyShapeStyle(.readableSecondary))
                            .help(loudness.help)
                    }
                    Text(formatDuration(item.duration))
                        .monospacedDigit()
                        .foregroundStyle(.readableSecondary)
                }
                status
                    .themedTint(.transfer)
            }
            if !item.isActive {
                Button {
                    model.uploads.remove(item.id)
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.readableSecondary)
                }
                .buttonStyle(.borderless)
                .untinted()
                .help(item.isFinished ? "Aus der Liste entfernen" : "Nicht übertragen")
                .accessibilityLabel(item.isFinished ? "Aus der Liste entfernen" : "Nicht übertragen")
            }
        }
    }

    private var loudness: LoudnessLabel? {
        let uploads = model.uploads
        return LoudnessLabel.make(state: item.loudness, status: uploads.adjustmentStatus(for: item),
                                  applied: item.appliedAdjustment, mode: uploads.loudnessMode)
    }

    private var waitingText: String {
        let prepared = item.preparedFraction == 1
        switch (item.isReleased, prepared) {
        case (true, true): return String(localized: "Kodiert, wartet auf die Übertragung")
        case (true, false): return String(localized: "Wartet auf die Übertragung")
        case (false, true): return String(localized: "Kodiert, wartet auf „Übertragen“")
        case (false, false): return String(localized: "Wartet auf „Übertragen“")
        }
    }

    @ViewBuilder
    private var icon: some View {
        switch item.state {
        case .waiting:
            Image(systemName: "clock").foregroundStyle(.readableSecondary)
        case .preparing, .transferring, .finishing:
            Image(systemName: "arrow.down.circle.fill").foregroundStyle(.transferTint)
        case .done:
            Image(systemName: "checkmark.circle.fill").foregroundStyle(.successTint)
        case .failed:
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.warningTint)
        case .cancelled:
            Image(systemName: "minus.circle").foregroundStyle(.readableSecondary)
        }
    }

    @ViewBuilder
    private var status: some View {
        switch item.state {
        case .waiting:
            if let fraction = item.preparedFraction, fraction < 1 {
                ProgressView(value: fraction) {
                    Text("Kodiere im Voraus nach \(item.mode.label) … \(Int(fraction * 100)) %")
                        .font(.caption).foregroundStyle(.readableSecondary).monospacedDigit()
                }
            } else {
                Text(waitingText).font(.caption).foregroundStyle(.readableSecondary)
            }
        case .preparing(let fraction) where fraction >= 1:
            Text("Kodiert, wird gleich übertragen").font(.caption).foregroundStyle(.readableSecondary)
        case .preparing(let fraction):
            ProgressView(value: fraction) {
                Text(item.mode.lpMode == nil
                     ? "Dekodiere … \(Int(fraction * 100)) %"
                     : "Kodiere nach \(item.mode.label) … \(Int(fraction * 100)) %")
                    .font(.caption).foregroundStyle(.readableSecondary).monospacedDigit()
            }
        case .transferring(let fraction):
            ProgressView(value: fraction) {
                Text("Übertrage … \(Int(fraction * 100)) %").font(.caption).foregroundStyle(.readableSecondary).monospacedDigit()
            }
        case .finishing:
            ProgressView(value: 1) {
                Text("Gerät schreibt den Titel …").font(.caption).foregroundStyle(.readableSecondary)
            }
        case .done(let track):
            Text("Auf der Disc als Titel \(track + 1)").font(.caption).foregroundStyle(.readableSecondary)
        case .failed(let message):
            Text(message).font(.caption).foregroundStyle(.warningTint).textSelection(.enabled)
        case .cancelled:
            Text("Nicht übertragen").font(.caption).foregroundStyle(.readableSecondary)
        }
    }
}

/// „Übertragen“: zeigt Anzahl und Dauer der wartenden Titel; deaktiviert, wenn nichts wartet
/// oder der Platz nicht reicht.
struct TransferButton: View {
    @Environment(AppModel.self) private var model
    /// Kurz „Übertragen“ für die Symbolleiste; Anzahl und Dauer stehen dann in der Hilfe.
    var compact = false

    var body: some View {
        switch model.transferState {
        case .nothingWaiting:
            EmptyView()
        case .ready(let count, let duration), .doesNotFit(let count, let duration, _):
            Button {
                model.startTransfer()
            } label: {
                let full = count == 1 ? String(localized: "1 Titel übertragen (\(formatDuration(duration)))")
                    : String(localized: "\(count) Titel übertragen (\(formatDuration(duration)))")
                Label(compact ? String(localized: "Übertragen") : full, systemImage: "arrow.down.to.line")
            }
            .disabled(!model.canStartTransfer)
            .help(compact ? compactHelp(count: count, duration: duration) : help)
            // In Symbolleiste und Warteschlange derselbe technische Look, farbig gefüllt.
            .buttonStyle(ToolbarButtonStyle(isProminent: true))
        }
    }

    /// Hilfe der kompakten Variante: Anzahl und Dauer vor dem eigentlichen Hilfetext.
    private func compactHelp(count: Int, duration: Double) -> String {
        let time = formatDuration(duration)
        return count == 1 ? String(localized: "1 Titel, \(time). \(help)")
            : String(localized: "\(count) Titel, \(time). \(help)")
    }

    private var help: String {
        if case .doesNotFit(_, _, let message) = model.transferState {
            return String(localized: "Passt nicht auf die Disc. \(message)")
        }
        if let blocked = model.transferBlockedHelp {
            return blocked
        }
        return model.uploads.isRunning
            ? String(localized: "Hängt die wartenden Titel an die laufende Übertragung an (⌘↩).")
            : String(localized: "Überträgt die wartenden Titel auf die Disc (⌘↩).")
    }
}

/// Ein Titel der Warteschlange, der gezogen wird.
struct QueueDrag: Transferable, Equatable {
    static let prefix = "macminidisc-queue:"
    let id: UUID

    struct NotAQueueItem: Error {}

    static var transferRepresentation: some TransferRepresentation {
        ProxyRepresentation { (drag: QueueDrag) in
            "\(prefix)\(drag.id.uuidString)"
        } importing: { (text: String) in
            guard text.hasPrefix(prefix), let id = UUID(uuidString: String(text.dropFirst(prefix.count))) else {
                throw NotAQueueItem()
            }
            return QueueDrag(id: id)
        }
    }
}

/// Wartende Titel lassen sich ziehen; ein darauf abgelegter nimmt ihren Platz ein.
private struct QueueReordering: ViewModifier {
    @Environment(AppModel.self) private var model
    let item: UploadItem
    @State private var isTargeted = false

    func body(content: Content) -> some View {
        if item.state == .waiting {
            content
                .draggable(QueueDrag(id: item.id)) {
                    Label(item.title, systemImage: "music.note")
                        .padding(6)
                        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 6))
                }
                .dropDestination(for: QueueDrag.self) { drags, _ in
                    guard let drag = drags.first else { return false }
                    model.uploads.move(drag.id, before: item.id)
                    return true
                } isTargeted: { isTargeted = $0 }
                .overlay(alignment: .top) {
                    if isTargeted {
                        Rectangle().fill(.themedAccent).frame(height: 2)
                    }
                }
        } else {
            content
        }
    }
}

/// Aufnahmemodus in der Symbolleiste; gilt für Titel, die danach eingereiht werden.
struct RecordingModePicker: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var uploads = model.uploads
        ToolbarDropdown(
            selection: $uploads.mode,
            options: RecordingMode.allCases.map { DropdownOption(value: $0, title: $0.label, detail: $0.bitrate, help: $0.detail) }
        ) {
            ToolbarMenuLabel(title: uploads.mode.label, reserve: RecordingMode.allCases.map(\.label))
        }
        .accessibilityLabel("Modus")
        .fixedSize()
        .help("Aufnahmemodus für neue Titel: \(uploads.mode.detail)")
    }
}

/// Hinweis, während Dateien über das Fenster gezogen werden.
struct DropHighlight: View {
    let mode: RecordingMode
    /// Die Titel gehen gleich auf die Disc („Übertragung sofort starten“ mit beschreibbarer Disc),
    /// sonst in die Warteschlange.
    let startsTransfer: Bool
    @Environment(\.themeVariant) private var variant

    var body: some View {
        RoundedRectangle(cornerRadius: 10)
            .strokeBorder(Theme.color(.transfer, in: variant), style: StrokeStyle(lineWidth: 3, dash: [8, 5]))
            .background {
                RoundedRectangle(cornerRadius: 10)
                    .fill(variant == .retro ? AnyShapeStyle(SurfaceStyle(surface: .content).opacity(0.9))
                          : AnyShapeStyle(.background.opacity(0.85)))
            }
            .overlay {
                Label(
                    startsTransfer ? "Loslassen, um die Titel in \(mode.label) auf die Disc zu übertragen"
                                   : "Loslassen, um die Titel in \(mode.label) in die Warteschlange zu legen",
                    systemImage: "square.and.arrow.down.on.square"
                )
                .font(.title3)
                .padding()
            }
            .padding(8)
            .allowsHitTesting(false)
    }
}

/// „Lautstärke: Aus / Pro Titel / Pro Album“ im Kopf der Warteschlange.
struct LoudnessPicker: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var uploads = model.uploads
        // Eckiges Dropdown wie der Modus in der Symbolleiste statt des runden Systemmenüs.
        HStack(spacing: 8) {
            Text("Lautstärke")
            ToolbarDropdown(
                selection: $uploads.loudnessMode,
                options: LoudnessMode.allCases.map { DropdownOption(value: $0, title: $0.label, help: $0.detail) }
            ) {
                ToolbarMenuLabel(title: uploads.loudnessMode.label, reserve: LoudnessMode.allCases.map(\.label))
            }
            .accessibilityLabel("Lautstärke")
        }
        .fixedSize()
        .help("Lautstärke angleichen, Ziel \(LoudnessLabel.number(uploads.loudnessTarget)) LUFS (in den Einstellungen). \(uploads.loudnessMode.detail) Gilt für Titel, deren Übertragung noch nicht begonnen hat.")
    }
}
