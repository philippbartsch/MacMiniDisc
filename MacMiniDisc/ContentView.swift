import NetMDKit
import SwiftUI

/// Breiten des Hauptfensters. Die Seitenleiste lässt sich höchstens auf `sidebarMaxWidth` aufziehen,
/// und das Fenster wird nicht schmaler als `minWidth`: So bleibt neben der breitesten Seitenleiste
/// immer `detailMinWidth` für die Detailspalte. Ohne Obergrenze ließ sich die Seitenleiste breiter
/// ziehen, als neben dem Inhalt der Detailspalte Platz war; dann rutschte die Seitenleiste links und
/// die Detailspalte rechts aus dem Fenster.
enum WindowLayout {
    static let sidebarMinWidth: CGFloat = 200
    static let sidebarIdealWidth: CGFloat = 230
    static let sidebarMaxWidth: CGFloat = 360
    /// Platz für die Symbolleiste mit Player, Übertragen (nur Symbol), Modus und Glasgruppe sowie
    /// für die Knöpfe der CD-Seite.
    static let detailMinWidth: CGFloat = 480
    static let minWidth: CGFloat = sidebarMaxWidth + detailMinWidth
    /// Höhe unter der Symbolleiste (52 pt): Das Fenster ist mindestens 700 pt hoch. Die Seitenleiste
    /// braucht am vollsten (Audio-CD mit Interpret, Warteschlange mit fünf Titeln und „+ N weitere“,
    /// Disc mit vier Einträgen und „nach Übertragung“, gemessen mit `-sidebarDemo full`) 595 pt
    /// Inhalt und 112 pt Mini-Player, also ein 760 pt hohes Fenster; darunter scrollt sie dann.
    static let minHeight: CGFloat = 648
}

struct ContentView: View {
    @Environment(AppModel.self) private var model
    @State private var sidebarSelection: SidebarItem = .disc
    /// Breite der Detailspalte und des Player-Elements links in der Symbolleiste: Daraus folgt, ob
    /// „Übertragen“ mit Text noch Platz hat (`isTransferCompact`).
    @State private var detailWidth: CGFloat = .infinity
    @State private var titleWidth: CGFloat = 0

    var body: some View {
        @Bindable var model = model

        NavigationSplitView(columnVisibility: Binding {
            model.isSidebarHidden ? .detailOnly : .all
        } set: {
            model.isSidebarHidden = $0 == .detailOnly
        }) {
            SidebarView(selection: $sidebarSelection)
                .navigationSplitViewColumnWidth(
                    min: WindowLayout.sidebarMinWidth, ideal: WindowLayout.sidebarIdealWidth, max: WindowLayout.sidebarMaxWidth
                )
        } detail: {
            VStack(spacing: 0) {
                // In Retro endet das beige Gehäuse der Symbolleiste mit den Farbstreifen.
                RetroOnly { StripeBand() }
                Group {
                    if sidebarSelection == .cd {
                        CDPage()
                    } else if let filter = sidebarSelection.trackFilter {
                        DetailView(filter: filter)
                    } else {
                        QueuePage()
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
                .overlay(alignment: .leading) {
                    // Kante des Gehäuses zur Seitenleiste; ohne Seitenleiste läge sie am Fensterrand.
                    if !model.isSidebarHidden {
                        RetroOnly { Theme.edge.color.frame(width: 1) }
                            .allowsHitTesting(false)
                            .accessibilityHidden(true)
                    }
                }
                .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { detailWidth = $0 }
                .themedBackground(.window)
                .themedToolbarBackground()
                .overlay(alignment: .bottom) {
                    if let notice = model.notice {
                        Label(notice.text, systemImage: notice.systemImage)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 8)
                            .glassEffect()
                            .padding(.bottom, 16)
                            .transition(.move(edge: .bottom).combined(with: .opacity))
                    }
                }
                .animation(.default, value: model.notice)
                // Kein Fenstertitel: Den Player nennt links ein eigenes Element mit der Statusanzeige
                // dahinter (DeviceTitle). Die Symbolleiste zeigt den Titel nicht.
                .navigationTitle(Text(verbatim: ""))
                // Ohne Titelfeld: Auch ein leerer Titel hält in der Symbolleiste gut 160 pt frei, sodass
                // die Glasgruppe bei schmalem Fenster ins Überlaufmenü rückte. Stattdessen hält ein
                // flexibler Abstand die Elemente rechts; er schrumpft bis auf null.
                // Die Symbolleiste hängt an der Detailspalte, nicht an der NavigationSplitView: Schließt
                // das rote Kreuz das Fenster, baut SwiftUI eine Symbolleiste am Split View ohne dessen
                // Elemente neu auf und macht dabei aus dem Abstand ein 8 pt schmales Glaselement. Beim
                // Wiederöffnen standen die Elemente dann links mit dem Splitter dazwischen. An der
                // Detailspalte verschwindet die Symbolleiste mit dem Fenster und entsteht beim Öffnen neu.
                .toolbar(removing: .title)
                .toolbar { toolbarItems }
                // An der Detailspalte statt neben der Rückfrage vor dem Löschen: zwei Rückfragen an
                // derselben Ansicht vertragen sich nicht immer.
                .confirmationDialog(
                    model.cacheCleanup?.title ?? "",
                    isPresented: Binding { model.cacheCleanup != nil } set: { if !$0 { model.cacheCleanup = nil } },
                    presenting: model.cacheCleanup
                ) { _ in
                    Button("Löschen", role: .destructive) { model.performCacheCleanup() }
                    Button("Abbrechen", role: .cancel) {}
                } message: { cleanup in
                    Text(cleanup.message)
                }
        }
        .onChange(of: model.disc) {
            sidebarSelection = sidebarSelection.validated(for: model.disc)
        }
        // Eine eingelegte Audio-CD zeigt die CD-Seite, außer während einer Übertragung; in die
        // Warteschlange kommt dabei nichts. Eine ins Fenster gezogene CD zeigt sie immer.
        .onChange(of: model.cdInsertions) {
            if !model.uploads.isRunning { sidebarSelection = .cd }
        }
        .onChange(of: model.cdDropRequests) {
            sidebarSelection = .cd
        }
        .onChange(of: model.cdPageRequests) {
            if model.cd.isPresent { sidebarSelection = .cd }
        }
        .onChange(of: model.cd.isPresent) {
            if !model.cd.isPresent && sidebarSelection == .cd { sidebarSelection = .disc }
            model.followPage(showsCD: sidebarSelection == .cd)
        }
        // Der Mini-Player folgt der Seite (CD oder MiniDisc), solange die gewählte Quelle steht.
        .onChange(of: sidebarSelection, initial: true) {
            model.followPage(showsCD: sidebarSelection == .cd)
        }
        .onChange(of: model.cd.player.isActive) {
            model.followPage(showsCD: sidebarSelection == .cd)
        }
        .onChange(of: model.isMiniDiscActive) {
            model.followPage(showsCD: sidebarSelection == .cd)
        }
        #if DEBUG
        // Testhilfe für Bildschirmfotos: Eintrag der Seitenleiste wählen, z. B. „queue“ oder „group:1“.
        .onReceive(DistributedNotificationCenter.default().publisher(for: Notification.Name("MacMiniDisc.debug.sidebar"))) { note in
            if let item = (note.object as? String).flatMap(SidebarItem.init(debugName:)) { sidebarSelection = item }
        }
        #endif
        .sheet(item: $model.renameRequest) { request in
            RenameSheet(request: request)
        }
        .confirmationDialog(
            model.deleteRequest?.title ?? "",
            isPresented: Binding { model.deleteRequest != nil } set: { if !$0 { model.deleteRequest = nil } },
            presenting: model.deleteRequest
        ) { request in
            Button(request.confirmLabel, role: .destructive) { model.performDelete(request) }
            Button("Abbrechen", role: .cancel) {}
        } message: { request in
            Text(request.message)
        }
        .dialogSeverity(.critical)
        .fileImporter(
            isPresented: $model.isImporting,
            allowedContentTypes: UploadQueue.importableTypes,
            allowsMultipleSelection: true
        ) { result in
            switch result {
            case .success(let urls): model.addFiles(urls)
            case .failure(let error): model.show(error)
            }
        }
        .alert(
            model.problem?.title ?? "",
            isPresented: Binding { model.problem != nil } set: { if !$0 { model.problem = nil } },
            presenting: model.problem
        ) { problem in
            Button("OK") { model.problem = nil }
            if problem.offersReconnect {
                Button("Erneut verbinden") {
                    model.problem = nil
                    model.reconnect()
                }
            }
            Button("Fehlerbericht kopieren") { model.copyErrorReport() }
        } message: { problem in
            Text(problem.text)
        }
    }

    /// Platz rechts in der Symbolleiste für „Übertragen“ mit Text, den Modus und die Glasgruppe, samt
    /// Rand und Mindestabstand zum Player-Element. Gemessen mit „Übertragen“; „Transfer“ ist kürzer.
    static let wideTrailingWidth: CGFloat = 310

    /// Ob „Übertragen“ nur sein Symbol zeigt: wenn die Detailspalte neben Player und Audio-CD für den
    /// Text nicht reicht. Sonst rückt macOS die Glasgruppe ganz rechts ins Überlaufmenü.
    static func isTransferCompact(detailWidth: CGFloat, titleWidth: CGFloat) -> Bool {
        detailWidth < titleWidth + wideTrailingWidth
    }

    // Links der Player mit seiner Statusanzeige. Ganz rechts die Glasgruppe mit Neu einlesen,
    // Finalisieren und Hinzufügen; davor Übertragen und Modus im technischen Look (ToolbarStyle)
    // ohne Glas.
    @ToolbarContentBuilder
    private var toolbarItems: some ToolbarContent {
        ToolbarItem(placement: .navigation) {
            DeviceTitle()
                .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { titleWidth = $0 }
        }
        .sharedBackgroundVisibility(.hidden)
        // Wird zum flexiblen Abstand der Symbolleiste. `ToolbarSpacer(.flexible)` schiebt ohne
        // Titelfeld nichts nach rechts.
        ToolbarItem {
            Spacer()
        }
        // Ein Element für alle Kästen: Einzelne Elemente ohne Glas stellt macOS ohne Abstand
        // nebeneinander.
        ToolbarItem {
            HStack(spacing: 6) {
                if model.transferState != .nothingWaiting {
                    if Self.isTransferCompact(detailWidth: detailWidth, titleWidth: titleWidth) {
                        TransferButton(compact: true)
                            .labelStyle(.iconOnly)
                    } else {
                        TransferButton(compact: true)
                            .labelStyle(.titleAndIcon)
                    }
                }
                RecordingModePicker()
            }
        }
        .sharedBackgroundVisibility(.hidden)
        // Die Glasgruppe als ein einziges Element statt `ToolbarItemGroup`: Die Gruppe legt
        // macOS als drei Elemente an und verschiebt sie bei Platzmangel einzeln ins Überlaufmenü,
        // dann steht Neu einlesen allein in einer eigenen Glaskapsel.
        ToolbarItem {
            HStack(spacing: 0) {
                RefreshButton()
                FinalizeButton()
                AddButton()
            }
        }
    }
}

/// „Neu einlesen“, links in der Glasgruppe.
struct RefreshButton: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Button {
            model.refresh()
        } label: {
            Label("Neu einlesen", systemImage: "arrow.clockwise")
        }
        .disabled(!(model.isConnected || ToolbarDemo.isOn) || model.isRefreshing)
        .help("Gerätestatus und Disc neu einlesen (⌘R)")
    }
}

/// „Titel hinzufügen“, ganz rechts in der Glasgruppe, immer blau (in Retro petrol) hervorgehoben:
/// Titel lassen sich jederzeit in die Warteschlange legen, auch ohne Player oder Disc.
struct AddButton: View {
    @Environment(AppModel.self) private var model
    @Environment(\.themeVariant) private var variant

    var body: some View {
        Button {
            model.requestImport()
        } label: {
            Label {
                Text("Titel hinzufügen")
            } icon: {
                // Eigener farbiger Kreis statt `.glassProminent`: Der würde das Plus aus der Glasgruppe
                // lösen und als eigene Kapsel daneben stellen.
                Image(systemName: "plus")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 26, height: 26)
                    .background(Circle().fill(variant == .retro ? Theme.accent.color : .blue))
            }
        }
        .help("Audiodateien oder Ordner in \(model.uploads.mode.label) hinzufügen (⌘O). Dateien lassen sich auch ins Fenster ziehen.")
    }
}

/// Testhilfe für Bildschirmfotos ohne Player: `-toolbarDemo YES` zeigt die Symbolleiste so, als wäre
/// ein Player mit beschreibbarer Disc und ungeschriebenem Inhaltsverzeichnis angeschlossen.
enum ToolbarDemo {
    #if DEBUG
    static let isOn = UserDefaults.standard.bool(forKey: "toolbarDemo")
    #else
    static let isOn = false
    #endif
}

/// „Finalisieren“: Der Player schreibt das Inhaltsverzeichnis sofort, statt erst nach einigen
/// Minuten oder nach Stopp am Gerät. Nur aktiv, wenn es etwas zu schreiben gibt; das Symbol
/// wird dann grün.
struct FinalizeButton: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Button {
            model.finalize()
        } label: {
            Label {
                Text("Finalisieren")
            } icon: {
                if isPending {
                    Image(systemName: "checkmark.circle").foregroundStyle(.successTint)
                } else {
                    Image(systemName: "checkmark.circle")
                }
            }
        }
        .disabled(!(model.canFinalize || ToolbarDemo.isOn))
        .help(helpText)
    }

    private var isPending: Bool { model.pendingTOC.isPending || ToolbarDemo.isOn }

    private var helpText: LocalizedStringKey {
        if isPending {
            "Inhaltsverzeichnis jetzt auf die Disc schreiben. Danach lässt sich die Disc entnehmen, ohne am Player Stopp zu drücken (⌘S)."
        } else {
            "Nichts zu finalisieren: Alle Änderungen stehen auf der Disc."
        }
    }
}

struct DetailView: View {
    @Environment(AppModel.self) private var model
    var filter: TrackFilter = .all

    var body: some View {
        if SidebarDemo.isOn {
            ConnectedView(filter: filter)
        } else if case .connected = model.connection {
            ConnectedView(filter: filter)
        } else {
            // Ohne Player kommen hierher gezogene Titel in die Warteschlange.
            connectionView
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .modifier(QueueDropTarget())
        }
    }

    @ViewBuilder
    private var connectionView: some View {
        switch model.connection {
        case .idle:
            ContentUnavailableView(
                "Kein MD-Gerät",
                systemImage: "cable.connector",
                description: Text("Schließe einen NetMD-Player per USB an. MacMiniDisc verbindet sich dann von selbst. Titel kannst du schon jetzt in die Warteschlange legen.")
            )
        case .connecting:
            ProgressView("Verbinde …")
        case .failed(let problem):
            ProblemView(problem: problem) {
                Button("Erneut verbinden") { model.reconnect() }
                    .buttonStyle(.borderedProminent)
            }
        case .connected:
            ConnectedView(filter: filter)
        }
    }
}

/// Verbundenes Gerät: zeigt die Disc oder den passenden Zwischenstand.
private struct ConnectedView: View {
    @Environment(AppModel.self) private var model
    let filter: TrackFilter

    var body: some View {
        if let disc = model.disc {
            DiscView(disc: disc, content: model.content, filter: filter)
        } else {
            // Ohne Disc kommen hierher gezogene Titel in die Warteschlange.
            noDiscView
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .modifier(QueueDropTarget())
        }
    }

    @ViewBuilder
    private var noDiscView: some View {
        switch model.content {
        case .noDisc:
            ContentUnavailableView(
                "Keine Disc eingelegt",
                systemImage: "opticaldisc",
                description: Text("Lege eine MiniDisc ein. Sie wird automatisch eingelesen. Titel kannst du schon jetzt in die Warteschlange legen.")
            )
        case .failed(let problem):
            ProblemView(problem: problem, heading: String(localized: "Disc konnte nicht gelesen werden")) {
                Button("Erneut einlesen") { model.refresh() }
                    .buttonStyle(.borderedProminent)
                if problem.offersReconnect {
                    Button("Erneut verbinden") { model.reconnect() }
                        .untinted()
                }
            }
        case .loading(let done, let total):
            if total > 0 {
                ProgressView(value: Double(done), total: Double(total)) {
                    Text(loadingText(done: done, total: total))
                }
                .frame(maxWidth: 280)
            } else {
                ProgressView(loadingText(done: done, total: total))
            }
        case .unknown, .loaded:
            ProgressView()
        }
    }
}

/// Ein Fehler an Stelle des Inhalts: was passiert ist, was helfen kann, und Knöpfe dafür.
struct ProblemView<Actions: View>: View {
    @Environment(AppModel.self) private var model
    let problem: Problem
    var heading: String?
    @ViewBuilder var actions: Actions

    var body: some View {
        ContentUnavailableView {
            Label(heading ?? problem.title, systemImage: "exclamationmark.triangle")
        } description: {
            VStack(spacing: 12) {
                if heading != nil {
                    Text(problem.title).fontWeight(.semibold)
                }
                Text(problem.message)
                if !problem.hints.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(problem.hints, id: \.self) { hint in
                            Label(hint, systemImage: "lightbulb")
                                .labelStyle(HintLabelStyle())
                        }
                    }
                    .frame(maxWidth: 460, alignment: .leading)
                }
            }
        } actions: {
            HStack {
                actions
                Button("Fehlerbericht kopieren") { model.copyErrorReport() }
                    .untinted()
            }
        }
    }
}

/// Symbol oben bündig vor mehrzeiligem Text.
private struct HintLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            configuration.icon.foregroundStyle(.cautionTint)
            configuration.title
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}
