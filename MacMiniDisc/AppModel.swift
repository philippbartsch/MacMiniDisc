import AppKit
import NetMDKit
import Observation
import os

let appLog = Logger(subsystem: "MacMiniDisc", category: "app")

/// Zustand der App: angeschlossene Geräte, die aktuelle Verbindung und der Disc-Inhalt.
@MainActor
@Observable
final class AppModel {
    struct DeviceInfo: Equatable {
        var netMDLevel: Int?
        var status: DeviceStatus
    }

    enum ConnectionState: Equatable {
        case idle
        case connecting
        case connected(DeviceInfo)
        case failed(Problem)
    }

    /// Inhalt der eingelegten Disc.
    enum ContentState: Equatable {
        /// Noch nicht gelesen oder kein Gerät verbunden.
        case unknown
        case noDisc
        /// Wird gelesen. `total` ist 0, solange die Titelanzahl noch nicht bekannt ist.
        case loading(done: Int, total: Int)
        case loaded
        case failed(Problem)
    }

    private(set) var devices: [NetMDUSBDevice] = []
    var selectedDeviceID: NetMDUSBDevice.ID? {
        didSet {
            if selectedDeviceID != oldValue { connectToSelectedDevice() }
        }
    }
    private(set) var connection: ConnectionState = .idle
    private(set) var content: ContentState = .unknown
    /// Zuletzt gelesene Disc. Bleibt beim Neuladen sichtbar, bis der neue Inhalt da ist.
    private(set) var disc: Disc?
    private(set) var isRefreshing = false
    /// Laufender Schreibvorgang, z. B. „Benenne Titel um …“.
    private(set) var activity: String?
    /// Das Inhaltsverzeichnis wird gerade geschrieben (Finalisieren). Der Player wird dabei nicht
    /// abgefragt, deshalb weiß das Display es von hier und zeigt „TOC Writing“.
    private(set) var isWritingTOC = false
    /// Änderungen am Inhaltsverzeichnis, die der Player noch nicht auf die Disc geschrieben hat.
    private(set) var pendingTOC = PendingTOC()
    /// Fehler, den die App gerade in einer Dialogbox zeigt.
    var problem: Problem? {
        didSet { if let problem { lastProblem = problem } }
    }
    /// Der zuletzt gezeigte Fehler, für den Fehlerbericht.
    private(set) var lastProblem: Problem?

    /// Schließt vor dem Beenden alle Dialoge der App: Fehlermeldung, Dateiauswahl, „Umbenennen“
    /// und die Rückfrage vor dem Löschen. Jeder davon bedeutet so „Abbrechen“; geschrieben
    /// wird dabei nichts.
    func dismissDialogsForQuit() {
        problem = nil
        isImporting = false
        renameRequest = nil
        deleteRequest = nil
        cacheCleanup = nil
        composer.isTransferSheetShown = false
    }
    /// Seitenleiste im Hauptfenster ausgeblendet, über Fenster > „Seitenleiste ausblenden“ (⌃⌘S)
    /// oder den Knopf in der Symbolleiste.
    var isSidebarHidden = false
    /// Was Mini-Player und „Disc > Wiedergabe“ bedienen: die MiniDisc im Player oder die Audio-CD
    /// im Laufwerk des Mac (`PlaybackSource.swift`).
    var playbackSource: PlaybackSource = .minidisc
    /// Kurze Meldung, die unten ins Fenster gleitet, z. B. „Fehlerbericht kopiert“.
    struct Notice: Equatable {
        var text: String
        /// SF-Symbol vor dem Text; ohne Angabe ein Häkchen.
        var systemImage = "checkmark.circle.fill"
    }

    private(set) var notice: Notice?
    @ObservationIgnored private var noticeTask: Task<Void, Never>?

    /// Eine einfache Meldung ohne Hinweise.
    var errorMessage: String? {
        get { problem?.message }
        set { problem = newValue.map(Problem.plain) }
    }

    /// Zeigt einen Fehler des Geräts oder einer Datei mit Hinweisen, was hilft.
    func show(_ error: Error, context: String? = nil) {
        problem = ErrorHelp.problem(for: error, context: context, device: selectedDevice)
    }

    private func failure(_ error: Error) -> Problem {
        let problem = ErrorHelp.problem(for: error, device: selectedDevice)
        lastProblem = problem
        return problem
    }

    /// „Hilfe > Fehlerbericht kopieren“.
    func copyErrorReport() {
        ErrorReport.copy(model: self)
        showNotice(String(localized: "Fehlerbericht in die Zwischenablage kopiert"))
    }

    func showNotice(_ text: String, systemImage: String = "checkmark.circle.fill", seconds: Double = 2.5) {
        notice = Notice(text: text, systemImage: systemImage)
        noticeTask?.cancel()
        noticeTask = Task {
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled else { return }
            notice = nil
        }
    }
    /// Titel, die auf die Disc übertragen werden.
    let uploads = UploadQueue()
    /// Die Audio-CD im Laufwerk des Mac.
    let cd = AudioCDModel()
    /// Der Playlist-Composer in seinem eigenen Fenster: geplante Playlists, getrennt von der
    /// Warteschlange.
    let composer = PlaylistComposer()
    /// Von Audio-CDs eingereihte Titel: Nach der Übertragung bekommen sie Disc-Titel oder Gruppe.
    @ObservationIgnored var cdBatches: [CDBatch] = []
    /// Zählt eingelegte CDs; die Seitenleiste wählt dann die CD-Seite.
    var cdInsertions = 0
    /// Zählt ins Fenster gezogene CDs; die Seitenleiste wählt dann die CD-Seite.
    var cdDropRequests = 0
    /// Zählt „CD zeigen“ (Details zur CD in der Symbolleiste); die Seitenleiste wählt die CD-Seite.
    var cdPageRequests = 0
    /// Der Dialog „Titel hinzufügen …“ ist offen.
    var isImporting = false
    /// Rückfrage für „Zwischenspeicher leeren …“, solange sie offen ist.
    var cacheCleanup: CacheCleanup?
    /// Ins Fenster gezogene Dateien, die gerade übernommen und eingereiht werden. Solange bleibt
    /// der Ordner der übernommenen Dateien beim Leeren des Zwischenspeichers, wie er ist.
    @ObservationIgnored private(set) var receivingDrops = 0

    /// Abstand der Statusabfragen im Leerlauf (Disc-Wechsel, Wiedergabe).
    static let pollInterval: Duration = .seconds(2)
    static let playingPollInterval: Duration = .seconds(1)

    @ObservationIgnored private var monitor: USBDeviceMonitor?
    /// Alle Gerätezugriffe laufen über die Warteschlange der Session, nie parallel.
    @ObservationIgnored private var session: NetMDSession?
    @ObservationIgnored private var connectedDeviceID: NetMDUSBDevice.ID?
    @ObservationIgnored private var connectTask: Task<Void, Never>?
    @ObservationIgnored private var refreshTask: Task<Void, Never>?
    @ObservationIgnored private var pollTask: Task<Void, Never>?
    /// Anzahl laufender oder wartender Schreibvorgänge.
    @ObservationIgnored private var runningEdits = 0
    /// Letzter bekannter Gerätestatus, um einen Disc-Wechsel zu erkennen.
    @ObservationIgnored private var lastStatus: DeviceStatus?
    /// Zählt Ladevorgänge, damit verspätete Fortschrittsmeldungen eines alten Vorgangs nichts überschreiben.
    @ObservationIgnored private var refreshGeneration = 0
    /// Der Undo-Verlauf, in dem die Bearbeitungen stehen. Er wird geleert, wenn seine Einträge
    /// nicht mehr passen (andere Disc, gelöschte Titel).
    @ObservationIgnored private weak var undoManagerInUse: UndoManager?
    /// Fortschritt und Anzahl offener Titel im Dock-Symbol.
    @ObservationIgnored private var dockTile: DockTileController?

    var selectedDevice: NetMDUSBDevice? {
        devices.first { $0.id == selectedDeviceID }
    }

    var isConnected: Bool {
        if case .connected = connection { return true }
        return false
    }

    var deviceInfo: DeviceInfo? {
        if case .connected(let info) = connection { return info }
        return nil
    }

    /// Lässt sich die eingelegte Disc gerade bearbeiten? Während einer Übertragung nicht.
    var canEdit: Bool {
        guard let disc, session != nil, content == .loaded, !uploads.isRunning else { return false }
        return disc.writable && !disc.writeProtected
    }

    /// Lässt sich auf die Disc übertragen? Auch während einer Übertragung (neue Titel werden
    /// angehängt) und während die Disc neu eingelesen wird. In die Warteschlange legen lassen sich
    /// Titel dagegen immer, auch ohne Player oder Disc: Sie warten dann auf „Übertragen“.
    var canUpload: Bool {
        guard let disc, session != nil else { return false }
        switch content {
        case .loaded, .loading: return disc.writable && !disc.writeProtected
        default: return false
        }
    }

    /// Warum sich die Disc nicht bearbeiten lässt, falls sie geladen ist.
    var editingBlockedReason: String? {
        guard let disc else { return nil }
        if disc.writeProtected { return String(localized: "Die Disc ist schreibgeschützt.") }
        if !disc.writable { return String(localized: "Diese Disc ist nicht beschreibbar (z. B. eine gepresste Disc).") }
        return nil
    }

    /// Warum sich die Warteschlange gerade nicht übertragen lässt, kurz für Hinweise; `nil`, wenn
    /// eine beschreibbare Disc bereitliegt.
    var transferBlockedReason: String? {
        guard !canUpload else { return nil }
        if selectedDevice == nil { return String(localized: "Kein MD-Gerät angeschlossen") }
        if let disc {
            if disc.writeProtected { return String(localized: "Die Disc ist schreibgeschützt") }
            if !disc.writable { return String(localized: "Die Disc ist nicht beschreibbar") }
        }
        if content == .noDisc { return String(localized: "Keine Disc eingelegt") }
        return String(localized: "Keine beschreibbare Disc bereit")
    }

    /// Hilfe zu „Übertragen“ und Hinweis in der Warteschlange, solange sich nichts übertragen
    /// lässt; `nil`, wenn es geht.
    var transferBlockedHelp: String? {
        guard !canUpload else { return nil }
        if selectedDevice == nil {
            return String(localized: "Kein MD-Gerät angeschlossen. Die Titel warten, bis ein Player mit beschreibbarer Disc angeschlossen ist.")
        }
        return editingBlockedReason ?? String(localized: "Es ist keine beschreibbare Disc eingelegt. Die Titel warten, bis eine bereitliegt.")
    }

    /// Gibt es etwas zu finalisieren, und geht das gerade? Nicht während einer Übertragung, der
    /// Wiedergabe oder eines anderen Schreibvorgangs.
    var canFinalize: Bool {
        guard pendingTOC.isPending, session != nil, content == .loaded, activity == nil,
              !uploads.isRunning, !isPlaying, deviceStatus?.state != .paused else { return false }
        return true
    }

    // MARK: - Geräteerkennung

    func start() {
        guard monitor == nil else { return }
        dockTile = DockTileController(uploads: uploads)
        // Der Composer sichert CD-Titel, sobald ihre CD bereitliegt und nicht spielt.
        composer.attach(cd)
        cd.onContentChanged = { [weak self] in self?.composer.cdChanged() }
        cd.player.onStopped = { [weak self] in self?.composer.saveMissingCDTracks() }
        AudioDrop.removeReceivedFiles()
        AudioCDModel.removeWorkFiles()
        uploads.removeWorkFiles()
        #if DEBUG
        // Eine Testinstanz mit eigenen Ordnern trägt sich nicht in macOS ein.
        let isTestInstance = UserDefaults.standard.string(forKey: "temporaryFolder") != nil
        #else
        let isTestInstance = false
        #endif
        if !isTestInstance { CDAutoOpen.shared.repairIfMissing() }
        uploads.onTrackUploaded = { [weak self] id, track in
            self?.trackUploaded(id, track)
        }
        uploads.onFinished = { [weak self] error in
            self?.uploadsFinished(error)
        }
        #if DEBUG
        // Testhilfe für Gerätetests ohne Mausklick: bricht die Übertragung ab wie der Knopf.
        DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name("MacMiniDisc.debug.cancelUploads"), object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.uploads.cancel() }
        }
        // Testhilfen: neu verbinden und Fehlerbericht kopieren wie über die Knöpfe.
        DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name("MacMiniDisc.debug.reconnect"), object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.reconnect() }
        }
        DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name("MacMiniDisc.debug.copyErrorReport"), object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.copyErrorReport() }
        }
        // Testhilfe: Einstellungen öffnen wie mit ⌘,.
        DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name("MacMiniDisc.debug.openSettings"), object: nil, queue: .main
        ) { _ in
            MainActor.assumeIsolated {
                guard let menu = NSApp.mainMenu?.items.first?.submenu,
                      let index = menu.items.firstIndex(where: { $0.keyEquivalent == "," }) else { return }
                menu.performActionForItem(at: index)
            }
        }
        // Testhilfe: Über-Fenster öffnen.
        DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name("MacMiniDisc.debug.about"), object: nil, queue: .main
        ) { _ in
            MainActor.assumeIsolated { AboutPanel.show() }
        }
        // Testhilfe: neu starten wie mit „Jetzt neu starten“ in den Einstellungen.
        DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name("MacMiniDisc.debug.relaunch"), object: nil, queue: .main
        ) { _ in
            MainActor.assumeIsolated { AppDelegate.shared?.relaunch() }
        }
        // Testhilfe: Tastenkürzel mit ⌘ ans Menü schicken, z. B. „q“ wie ⌘Q.
        DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name("MacMiniDisc.debug.commandKey"), object: nil, queue: .main
        ) { note in
            let key = note.object as? String ?? ""
            MainActor.assumeIsolated {
                guard !key.isEmpty, let event = NSEvent.keyEvent(
                    with: .keyDown, location: .zero, modifierFlags: .command, timestamp: ProcessInfo.processInfo.systemUptime,
                    windowNumber: NSApp.keyWindow?.windowNumber ?? 0, context: nil,
                    characters: key, charactersIgnoringModifiers: key, isARepeat: false, keyCode: 0
                ) else { return }
                let handled = NSApp.mainMenu?.performKeyEquivalent(with: event) ?? false
                appLog.info("Testhilfe ⌘\(key, privacy: .public): \(handled ? "vom Menü ausgeführt" : "nicht ausgeführt", privacy: .public)")
            }
        }
        // Testhilfe: „Auf die MiniDisc …“ im Playlist-Composer öffnen („sheet“) oder schließen
        // („close“), eine Playlist zeigen („playlist:2“), Dateien hinzufügen („add:<Pfade>“),
        // CD-Titel aufnehmen („cd:1,5“), einreihen wie „In die Warteschlange“ („enqueue“).
        DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name("MacMiniDisc.debug.composer"), object: nil, queue: .main
        ) { [weak self] notification in
            let action = notification.object as? String ?? ""
            MainActor.assumeIsolated {
                guard let self else { return }
                switch action {
                case "sheet": self.composer.isTransferSheetShown = true
                case "close": self.composer.isTransferSheetShown = false
                case let item where item.hasPrefix("add:"):
                    // „add:<Pfad>\n<Pfad>“ fügt Dateien hinzu wie beim Hineinziehen.
                    let urls = item.dropFirst(4).split(separator: "\n").map { URL(filePath: String($0)) }
                    Task { _ = await self.composer.addFiles(urls) }
                case let item where item.hasPrefix("cd:"):
                    // „cd:1,5“ nimmt Titel der eingelegten CD auf wie „Zum Playlist-Composer hinzufügen“.
                    self.composer.addCDTracks(item.dropFirst(3).split(separator: ",").compactMap { Int($0) })
                case "enqueue":
                    // Wie „In die Warteschlange“ im Dialog.
                    guard let playlist = self.composer.current else { return }
                    Task {
                        let result = await self.enqueuePlaylist(playlist, discTitle: false, transfer: false)
                        appLog.info("Testhilfe Playlist einreihen: \(String(describing: result), privacy: .public)")
                    }
                case let item where item.hasPrefix("playlist:"):
                    // „playlist:2“ zeigt die zweite Playlist.
                    if let index = Int(item.dropFirst(9)), self.composer.playlists.indices.contains(index - 1) {
                        self.composer.selectedID = self.composer.playlists[index - 1].id
                    }
                default: break
                }
            }
        }
        // Testhilfe: Quit-Apple-Event an sich selbst, wie „Beenden“ im Dock.
        DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name("MacMiniDisc.debug.quitEvent"), object: nil, queue: .main
        ) { _ in
            let event = NSAppleEventDescriptor(
                eventClass: AEEventClass(kCoreEventClass), eventID: AEEventID(kAEQuitApplication),
                targetDescriptor: NSAppleEventDescriptor(processIdentifier: ProcessInfo.processInfo.processIdentifier),
                returnID: AEReturnID(kAutoGenerateReturnID), transactionID: AETransactionID(kAnyTransactionID)
            )
            // An sich selbst kommt keine Antwort; `sendEvent` meldet dann eine Zeitüberschreitung.
            _ = try? event.sendEvent(options: [.noReply], timeout: 0)
            appLog.info("Testhilfe Quit-Event gesendet")
        }
        // Testhilfe: Menüs mit Kürzeln ins Protokoll schreiben.
        DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name("MacMiniDisc.debug.dumpMenus"), object: nil, queue: .main
        ) { _ in
            MainActor.assumeIsolated {
                for top in NSApp.mainMenu?.items ?? [] {
                    if let menu = top.submenu {
                        menu.delegate?.menuNeedsUpdate?(menu)
                        menu.update()
                    }
                    let entries = (top.submenu?.items ?? []).filter { !$0.isSeparatorItem }.map { item in
                        let key = item.keyEquivalent.unicodeScalars.map { scalar -> String in
                            switch scalar.value {
                            case 0xF700: "↑"
                            case 0xF701: "↓"
                            case 0xF702: "←"
                            case 0xF703: "→"
                            case 0x0D: "↩"
                            case 0x08, 0x7F: "⌫"
                            default: String(scalar).uppercased()
                            }
                        }.joined()
                        var mods = ""
                        if item.keyEquivalentModifierMask.contains(.control) { mods += "⌃" }
                        if item.keyEquivalentModifierMask.contains(.option) { mods += "⌥" }
                        if item.keyEquivalentModifierMask.contains(.shift) { mods += "⇧" }
                        if item.keyEquivalentModifierMask.contains(.command) { mods += "⌘" }
                        return key.isEmpty ? item.title : "\(item.title) \(mods)\(key)"
                    }
                    let hidden = top.isHidden ? " (ausgeblendet)" : ""
                    appLog.info("Menü \(top.title, privacy: .public)\(hidden, privacy: .public): \(entries.joined(separator: " | "), privacy: .public)")
                }
            }
        }
        // Testhilfe: Hauptfenster schließen wie mit dem roten Kreuz („close“), über
        // Fenster > MacMiniDisc wieder öffnen („menu“), die Symbolleiste auflisten („toolbar“) oder
        // an eine Stelle legen, etwa auf einen bestimmten Bildschirm („frame x y Breite Höhe“ in
        // Bildschirmkoordinaten von unten links).
        DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name("MacMiniDisc.debug.window"), object: nil, queue: .main
        ) { [weak self] notification in
            let action = notification.object as? String ?? ""
            MainActor.assumeIsolated {
                switch action {
                case "close":
                    let window = NSApp.windows.first { $0.isVisible && $0.identifier?.rawValue == "main" }
                    appLog.info("Testhilfe Fenster schließen: \(window == nil ? "kein Fenster" : "performClose", privacy: .public)")
                    window?.performClose(nil)
                case "menu":
                    guard let menu = NSApp.windowsMenu,
                          let index = menu.items.firstIndex(where: { $0.title == "MacMiniDisc" }) else {
                        appLog.info("Testhilfe Fenster-Menü: kein Eintrag „MacMiniDisc“")
                        return
                    }
                    menu.performActionForItem(at: index)
                case let item where item.hasPrefix("item:"):
                    // Menüeintrag wie mit der Maus wählen, z. B. „item:Titel hinzufügen …“.
                    let title = String(item.dropFirst(5))
                    for top in NSApp.mainMenu?.items ?? [] {
                        guard let menu = top.submenu else { continue }
                        // Wie beim Aufklappen: Erst dann stellt das Menü Titel und „aktiv“ nach dem
                        // aktuellen Stand ein, etwa „Seitenleiste einblenden“ statt „ausblenden“.
                        menu.delegate?.menuNeedsUpdate?(menu)
                        menu.update()
                        guard let index = menu.items.firstIndex(where: { $0.title == title }) else { continue }
                        appLog.info("Testhilfe Menüeintrag \(title, privacy: .public): aktiv \(menu.items[index].isEnabled, privacy: .public)")
                        menu.performActionForItem(at: index)
                        break
                    }
                case let frame where frame.hasPrefix("frame ") || frame.hasPrefix("frame:"):
                    // „frame:composer x y Breite Höhe“ legt ein anderes Fenster hin als das Hauptfenster.
                    let parts = frame.split(separator: " ")
                    let id = parts.first.map { $0.hasPrefix("frame:") ? String($0.dropFirst(6)) : "main" } ?? "main"
                    let values = parts.dropFirst().compactMap { Double($0) }
                    guard values.count == 4,
                          let window = NSApp.windows.first(where: { $0.identifier?.rawValue == id }) else { return }
                    window.setFrame(NSRect(x: values[0], y: values[1], width: values[2], height: values[3]), display: true)
                    appLog.info("Testhilfe Fenster: Rahmen \(String(describing: window.frame), privacy: .public)")
                case let click where click.hasPrefix("click "):
                    // „click 209 189“: Mausklick ins Hauptfenster, Punkte von oben links, ohne die
                    // echte Maus zu bewegen. Ins Protokoll kommt, welche Ansicht getroffen wird.
                    let values = click.split(separator: " ").dropFirst().compactMap { Double($0) }
                    guard values.count == 2,
                          let window = NSApp.windows.first(where: { $0.identifier?.rawValue == "main" }),
                          let content = window.contentView else { return }
                    let point = NSPoint(x: values[0], y: window.frame.height - values[1])
                    let hit = content.hitTest(point)
                    appLog.info("Testhilfe Klick: \(hit.map { String(describing: type(of: $0)) } ?? "nichts", privacy: .public), Tooltip \(hit?.toolTip ?? "keiner", privacy: .public)")
                    for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                        guard let event = NSEvent.mouseEvent(with: type, location: point, modifierFlags: [],
                                                             timestamp: ProcessInfo.processInfo.systemUptime,
                                                             windowNumber: window.windowNumber, context: nil,
                                                             eventNumber: 0, clickCount: 1, pressure: 1) else { continue }
                        window.sendEvent(event)
                    }
                case let divider where divider.hasPrefix("divider "):
                    // Trennlinie der Seitenleiste verschieben wie mit der Maus, etwa „divider 900“:
                    // Der Split View fragt dabei dieselben Grenzen ab wie beim Ziehen.
                    guard let position = Double(divider.dropFirst(8)),
                          let window = NSApp.windows.first(where: { $0.identifier?.rawValue == "main" }),
                          let split = window.contentView.flatMap(Self.firstSplitView(in:)) else { return }
                    split.setPosition(position, ofDividerAt: 0)
                    let widths = split.arrangedSubviews.map { "\(Int($0.frame.width))" }.joined(separator: " + ")
                    appLog.info("Testhilfe Trennlinie: \(widths, privacy: .public) in \(Int(window.frame.width)) pt")
                case "scroll":
                    // Höhe von Inhalt und sichtbarem Bereich jeder Scroll-Ansicht ins Protokoll, etwa
                    // um zu sehen, ob die Seitenleiste bei dieser Fensterhöhe scrollen müsste.
                    guard let window = NSApp.windows.first(where: { $0.identifier?.rawValue == "main" }),
                          let content = window.contentView else { return }
                    for scroll in Self.scrollViews(in: content) {
                        let document = scroll.documentView?.frame.height ?? 0
                        let visible = scroll.contentView.bounds.height
                        let inset = scroll.contentView.contentInsets.top + scroll.contentView.contentInsets.bottom
                        appLog.info("Testhilfe Scroll-Ansicht x \(Int(scroll.convert(scroll.bounds, to: nil).minX), privacy: .public): Inhalt \(document, privacy: .public), sichtbar \(visible - inset, privacy: .public) (Ränder \(inset, privacy: .public)) in \(Int(window.frame.height)) pt")
                    }
                case "toolbar":
                    // Elemente der Symbolleiste ins Protokoll, etwa um zu sehen, ob der flexible
                    // Abstand ein echter ist (NSToolbarFlexibleSpaceItem) oder ein schmales Element.
                    let toolbar = NSApp.windows.first { $0.identifier?.rawValue == "main" }?.toolbar
                    for (index, item) in (toolbar?.items ?? []).enumerated() {
                        let width = item.view.map { "\(Int($0.frame.width)) pt" } ?? "ohne Ansicht"
                        appLog.info("Symbolleiste \(index, privacy: .public): \(item.itemIdentifier.rawValue, privacy: .public), \(String(describing: type(of: item)), privacy: .public), \(width, privacy: .public)")
                    }
                    if toolbar == nil { appLog.info("Symbolleiste: keine") }
                default:
                    for window in NSApp.windows {
                        appLog.info("Testhilfe Fenster: id \(window.identifier?.rawValue ?? "-", privacy: .public), autosave \(window.frameAutosaveName, privacy: .public), sichtbar \(window.isVisible, privacy: .public), \(Int(window.frame.width))×\(Int(window.frame.height))")
                    }
                }
                appLog.info("Testhilfe Fenster \(action, privacy: .public): Hauptfenster \(MainWindow.isVisible ? "sichtbar" : "geschlossen", privacy: .public), Import offen: \(self?.isImporting == true, privacy: .public)")
            }
        }
        // Testhilfe für Bildschirmfotos: Mausklick ins Hauptfenster, z. B. „905 26“
        // (Punkte von oben links), etwa um ein Menü der Symbolleiste zu öffnen. „right 100 600“
        // öffnet das Kontextmenü an der Stelle wie ein Rechtsklick.
        DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name("MacMiniDisc.debug.click"), object: nil, queue: .main
        ) { notification in
            let words = (notification.object as? String ?? "").split(separator: " ")
            let right = words.first == "right"
            let parts = words.dropFirst(right ? 1 : 0).prefix(2).compactMap { Double($0) }
            guard parts.count == 2 else { return }
            MainActor.assumeIsolated {
                guard let window = NSApp.windows.first(where: { $0.isVisible && $0.toolbar != nil }) else { return }
                let point = NSPoint(x: parts[0], y: window.frame.height - parts[1])
                if right {
                    // Das Kontextmenü der Ansicht an dieser Stelle öffnen. Mit Titel dahinter
                    // („right 115 570 VFD“) den Eintrag gleich wählen, ohne dass das Menü aufgeht.
                    let pick = words.dropFirst(3).joined(separator: " ")
                    guard let event = NSEvent.mouseEvent(
                        with: .rightMouseDown, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                        windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1
                    ), let view = window.contentView?.hitTest(point), let menu = view.menu(for: event) else {
                        appLog.info("Testhilfe Rechtsklick: kein Kontextmenü")
                        return
                    }
                    menu.update()
                    let titles = menu.items.map { ($0.state == .on ? "✓ " : "") + ($0.isSeparatorItem ? "—" : $0.title) }
                    appLog.info("Testhilfe Rechtsklick: \(titles.joined(separator: " | "), privacy: .public)")
                    if pick.isEmpty {
                        NSMenu.popUpContextMenu(menu, with: event, for: view)
                    } else if let index = menu.items.firstIndex(where: { $0.title == pick }) {
                        menu.performActionForItem(at: index)
                    }
                    return
                }
                for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                    guard let event = NSEvent.mouseEvent(
                        with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                        windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1
                    ) else { continue }
                    NSApp.postEvent(event, atStart: false)
                }
            }
        }
        // Testhilfe: Pfeiltasten und Return, z. B. „down down return“, um in einem offenen Menü zu wählen.
        DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name("MacMiniDisc.debug.keys"), object: nil, queue: .main
        ) { notification in
            let keys: [String: (UInt16, Int)] = [
                "up": (126, NSUpArrowFunctionKey), "down": (125, NSDownArrowFunctionKey),
                "return": (36, 0x0D), "escape": (53, 0x1B),
            ]
            let names = (notification.object as? String ?? "").split(separator: " ").map(String.init)
            MainActor.assumeIsolated {
                for name in names {
                    guard let (code, char) = keys[name], let scalar = UnicodeScalar(char) else { continue }
                    let characters = String(Character(scalar))
                    for type in [NSEvent.EventType.keyDown, .keyUp] {
                        guard let event = NSEvent.keyEvent(
                            with: type, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                            windowNumber: NSApp.keyWindow?.windowNumber ?? 0, context: nil,
                            characters: characters, charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code
                        ) else { continue }
                        NSApp.postEvent(event, atStart: false)
                    }
                }
            }
        }
        // Testhilfe: „Übertragen“ wie der Knopf.
        DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name("MacMiniDisc.debug.startTransfer"), object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                appLog.info("Testhilfe Übertragen: \(String(describing: self.transferState), privacy: .public)")
                self.startTransfer()
            }
        }
        // Testhilfe: mehrere Titel verschieben wie per Tastatur oder Drag & Drop, z. B.
        // „shift -1 3,4“, „onto 5 0,1“ oder „group 0 2,3“ (Nummern ab 0).
        DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name("MacMiniDisc.debug.moveTracks"), object: nil, queue: .main
        ) { [weak self] notification in
            let parts = (notification.object as? String ?? "").split(separator: " ")
            guard parts.count == 3, let value = Int(parts[1]) else { return }
            let tracks = Set(parts[2].split(separator: ",").compactMap { Int($0) })
            let move: MultiMove? = switch parts[0] {
            case "shift": .shift(value)
            case "onto": .onto(value)
            case "group": .toGroup(value)
            default: nil
            }
            guard let move else { return }
            MainActor.assumeIsolated {
                let moved = self?.moveTracks(tracks, move, undoManager: nil)
                appLog.info("Testhilfe verschieben \(String(describing: tracks.sorted()), privacy: .public) → \(String(describing: moved?.sorted()), privacy: .public)")
            }
        }
        // Testhilfe für Prüfungen am Gerät: „group 0,1 Name“ (Gruppe aus Titeln anlegen),
        // „dissolve 0“ (Gruppe im Layout auflösen), „delete 1“ (Titel ohne Rückfrage löschen),
        // „mode lp2“ (Aufnahmemodus), „track 3“ (Titel anspielen), „play“, „pause“, „stop“, „next“, „previous“,
        // „finalize“, „wipe“ (ganze Disc ohne Rückfrage löschen), „list“ (Disc-Inhalt ins Protokoll,
        // Längen in Frames zu 1/512 s). Nummern ab 0.
        DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name("MacMiniDisc.debug.edit"), object: nil, queue: .main
        ) { [weak self] notification in
            let parts = (notification.object as? String ?? "").split(separator: " ", maxSplits: 2).map(String.init)
            MainActor.assumeIsolated {
                guard let self, let command = parts.first else { return }
                let numbers = parts.count > 1 ? parts[1].split(separator: ",").compactMap { Int($0) } : []
                switch command {
                case "group" where parts.count == 3:
                    let group = self.createGroup(from: numbers, title: parts[2], undoManager: nil)
                    appLog.info("Testhilfe Gruppe \(String(describing: numbers), privacy: .public): \(String(describing: group), privacy: .public)")
                case "dissolve" where numbers.count == 1:
                    self.dissolveGroup(numbers[0], undoManager: nil)
                case "delete" where !numbers.isEmpty:
                    guard let disc = self.disc, self.canEdit else { return }
                    self.performDelete(DeleteRequest(kind: .tracks(Set(numbers)), disc: disc))
                case "mode" where parts.count == 2:
                    if let mode = RecordingMode(rawValue: parts[1]) { self.uploads.mode = mode }
                case "track" where numbers.count == 1: self.control(.playTrack(numbers[0]))
                case "play": self.control(.play)
                case "pause": self.control(.pause)
                case "stop": self.control(.stop)
                case "finalize": self.finalize()
                case "wipe":
                    guard let disc = self.disc, self.canEdit else { return }
                    self.performDelete(DeleteRequest(kind: .disc, disc: disc))
                case "list":
                    guard let disc = self.disc else {
                        appLog.info("Testhilfe Disc: keine")
                        return
                    }
                    appLog.info("Testhilfe Disc: „\(disc.title, privacy: .public)“, \(disc.trackCount, privacy: .public) Titel, belegt \(formatDuration(disc.usedSeconds), privacy: .public), frei \(formatDuration(disc.leftSeconds), privacy: .public) von \(formatDuration(disc.totalSeconds), privacy: .public), Inhaltsverzeichnis \(self.pendingTOC.isPending ? "ausstehend" : "geschrieben", privacy: .public)")
                    for group in disc.groups {
                        if let title = group.title {
                            appLog.info("Testhilfe Disc: Gruppe „\(title, privacy: .public)“")
                        }
                        for track in group.tracks {
                            appLog.info("Testhilfe Disc: \(track.index + 1, privacy: .public). „\(track.title, privacy: .public)“ \(track.encoding.name, privacy: .public) \(track.duration, privacy: .public) Frames = \(String(format: "%.3f", track.durationSeconds), privacy: .public) s")
                        }
                    }
                case "next": self.control(.next)
                case "previous": self.control(.previous)
                default:
                    appLog.info("Testhilfe: unbekannt \(parts.joined(separator: " "), privacy: .public)")
                }
            }
        }
        // Testhilfe: Titel auf einen Eintrag der Seitenleiste ablegen wie per Drag & Drop,
        // z. B. „group:1 2“ oder „ungrouped 0“ (Nummern ab 0).
        DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name("MacMiniDisc.debug.dropOnSidebar"), object: nil, queue: .main
        ) { [weak self] notification in
            let parts = (notification.object as? String ?? "").split(separator: " ")
            guard parts.count == 2, let item = SidebarItem(debugName: String(parts[0])) else { return }
            let tracks = parts[1].split(separator: ",").compactMap { Int($0) }
            MainActor.assumeIsolated {
                let done = self?.dropTracks(tracks, on: item, undoManager: nil) ?? false
                appLog.info("Testhilfe ablegen \(String(describing: tracks), privacy: .public) auf \(String(parts[0]), privacy: .public): \(done, privacy: .public)")
            }
        }
        // Testhilfe: Dateien hinzufügen wie per Drag & Drop, Pfade durch Zeilenumbrüche getrennt.
        DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name("MacMiniDisc.debug.addFiles"), object: nil, queue: .main
        ) { [weak self] notification in
            let paths = (notification.object as? String ?? "").split(separator: "\n").map(String.init)
            MainActor.assumeIsolated {
                appLog.info("Testhilfe hinzufügen: \(paths.count, privacy: .public) Dateien")
                self?.addFiles(paths.map { URL(filePath: $0) })
            }
        }
        // Testhilfe für Bildschirmfotos ohne Player: erfundene Disc und Warteschlange (SidebarDemo).
        if let scenario = SidebarDemo.scenario {
            disc = SidebarDemo.disc(for: scenario)
            content = .loaded
            let demo = SidebarDemo.items(for: scenario)
            uploads.loadDemo(demo.items, running: demo.running, cancelling: scenario == .cancelling)
        }
        #endif
        let monitor = USBDeviceMonitor { [weak self] list in
            Task { @MainActor in self?.devicesChanged(list) }
        }
        self.monitor = monitor
        monitor.start()
        startAudioCD()
    }

    #if DEBUG
    /// Alle Scroll-Ansichten in der Ansicht, für die Testhilfe „scroll“.
    private static func scrollViews(in view: NSView) -> [NSScrollView] {
        (view as? NSScrollView).map { [$0] } ?? view.subviews.flatMap(scrollViews(in:))
    }

    /// Der erste Split View in der Ansicht, für die Testhilfe „divider“.
    private static func firstSplitView(in view: NSView) -> NSSplitView? {
        if let split = view as? NSSplitView { return split }
        for subview in view.subviews {
            if let split = firstSplitView(in: subview) { return split }
        }
        return nil
    }
    #endif

    private func devicesChanged(_ list: [NetMDUSBDevice]) {
        #if DEBUG
        // Testhilfe für Bildschirmfotos ohne Player: `-ignoreDevices YES` (und `-sidebarDemo`) übersieht alle Player.
        let list = UserDefaults.standard.bool(forKey: "ignoreDevices") || SidebarDemo.isOn ? [] : list
        #endif
        devices = list
        let next = Self.deviceSelection(keeping: selectedDeviceID, in: list)
        if next != selectedDeviceID { selectedDeviceID = next }
    }

    /// Welcher Player verwendet wird: der bisherige, solange er angeschlossen ist, sonst der erste.
    /// Ohne Player keiner.
    nonisolated static func deviceSelection(keeping current: NetMDUSBDevice.ID?,
                                            in list: [NetMDUSBDevice]) -> NetMDUSBDevice.ID? {
        if let current, list.contains(where: { $0.id == current }) { return current }
        return list.first?.id
    }

    // MARK: - Verbindung

    func reconnect() {
        connectToSelectedDevice(force: true)
    }

    private func connectToSelectedDevice(force: Bool = false) {
        guard force || selectedDeviceID != connectedDeviceID else { return }
        connectTask?.cancel()
        disconnect()

        guard let device = selectedDevice else {
            connection = .idle
            return
        }

        connection = .connecting
        connectTask = Task {
            do {
                let interface = try await NetMDConnector.connect(to: device)
                guard !Task.isCancelled else {
                    await interface.device.close()
                    return
                }
                // Eine Übertragungssitzung, die ein abgebrochenes Programm offen gelassen hat,
                // beenden (wie netmd-js vor jedem Upload). Ohne offene Sitzung lehnt das Gerät ab.
                await interface.endStaleSecureSession()
                let session = NetMDSession(interface: interface)
                self.session = session
                self.connectedDeviceID = device.id
                refresh()
                startPolling(session: session)
            } catch {
                guard !Task.isCancelled else { return }
                appLog.error("Verbinden fehlgeschlagen: \(String(describing: error), privacy: .public)")
                connection = .failed(failure(error))
            }
        }
    }

    private func disconnect() {
        uploads.cancel()
        pollTask?.cancel()
        pollTask = nil
        refreshTask?.cancel()
        refreshTask = nil
        isRefreshing = false
        refreshGeneration += 1
        if let session {
            // Erst den laufenden Befehl abwarten, damit kein USB-Transfer mittendrin abreißt.
            Task {
                _ = try? await session.perform { _ in }
                await session.close()
            }
        }
        session = nil
        discWillChange()
        lastStatus = nil
        connectedDeviceID = nil
        connection = .idle
        content = .unknown
        disc = nil
    }

    /// Vor dem Beenden: keine neuen Abfragen mehr, den laufenden Befehl abwarten (höchstens
    /// `timeout`) und das Gerät schließen. Reißt ein Befehl mittendrin ab, kann der Player
    /// danach hängen.
    func shutDown(timeout: Duration = .seconds(3)) async {
        composer.saveNow()
        AudioDrop.removeReceivedFiles()
        cd.cancelImport()
        AudioCDModel.removeWorkFiles()
        uploads.removeWorkFiles()
        pollTask?.cancel()
        pollTask = nil
        // Das Einlesen endet dann zwischen zwei Befehlen; ein USB-Transfer selbst läuft zu Ende.
        refreshTask?.cancel()
        refreshTask = nil
        guard let session else { return }
        self.session = nil
        await withTaskGroup(of: Void.self) { group in
            group.addTask {
                // Wartet, bis alle eingereihten Vorgänge durch sind.
                _ = try? await session.perform { _ in }
                await session.close()
            }
            group.addTask { try? await Task.sleep(for: timeout) }
            await group.next()
            group.cancelAll()
        }
    }

    // MARK: - Lesen

    /// Liest Gerätestatus und Disc-Inhalt neu. Ein laufender Ladevorgang wird abgebrochen.
    func refresh() {
        guard let session else { return }
        refreshTask?.cancel()
        refreshGeneration += 1
        let generation = refreshGeneration

        isRefreshing = true
        refreshTask = Task {
            await performRefresh(session: session, generation: generation)
            if generation == refreshGeneration {
                refreshTask = nil
                isRefreshing = false
            }
        }
    }

    private func performRefresh(session: NetMDSession, generation: Int) async {
        func isCurrent() -> Bool { generation == refreshGeneration && !Task.isCancelled }

        // 1. Gerätestatus (schnell)
        let status: DeviceStatus
        do {
            let (level, deviceStatus) = try await session.perform { interface in
                // Nicht jedes Gerät beantwortet die Level-Abfrage. Sie ist nur Zusatzinfo.
                let level = try? await interface.getNetMDLevel()
                return (level, try await interface.getDeviceStatus())
            }
            status = deviceStatus
            guard isCurrent() else { return }
            lastStatus = status
            pendingTOC.observe(status.state, changesRunning: runningEdits > 0 || uploads.isRunning)
            connection = .connected(DeviceInfo(netMDLevel: level, status: status))
        } catch {
            guard isCurrent() else { return }
            appLog.error("Statusabfrage fehlgeschlagen: \(String(describing: error), privacy: .public)")
            connection = .failed(failure(error))
            content = .unknown
            return
        }

        // 2. Disc-Inhalt (dauert pro Titel etwa eine halbe Sekunde)
        guard status.discPresent else {
            content = .noDisc
            disc = nil
            return
        }
        content = .loading(done: 0, total: 0)
        do {
            let disc = try await session.perform { interface in
                try await interface.listContent { done, total in
                    Task { @MainActor in
                        guard generation == self.refreshGeneration, case .loading = self.content else { return }
                        self.content = .loading(done: done, total: total)
                    }
                }
            }
            guard isCurrent() else { return }
            self.disc = disc
            content = .loaded
        } catch is CancellationError {
            return
        } catch {
            guard isCurrent() else { return }
            appLog.error("Disc lesen fehlgeschlagen: \(String(describing: error), privacy: .public)")
            content = .failed(failure(error))
        }
    }

    // MARK: - Statusabfrage im Leerlauf

    /// Fragt alle `pollInterval` den Gerätestatus ab, aber nur, wenn gerade kein anderer
    /// Vorgang läuft. So bemerkt die App eine eingelegte oder entnommene Disc.
    private func startPolling(session: NetMDSession) {
        pollTask?.cancel()
        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                // Während der Wiedergabe öfter, damit Titel und Zeit mitlaufen.
                let interval = self?.isPlaying == true ? Self.playingPollInterval : Self.pollInterval
                try? await Task.sleep(for: interval)
                guard !Task.isCancelled, let self else { return }
                await self.poll(session: session)
            }
        }
    }

    private func poll(session: NetMDSession) async {
        // Während des Einlesens liest `performRefresh` den Status selbst.
        guard !isRefreshing else { return }
        let status: DeviceStatus?
        do {
            status = try await session.performIfIdle { try await $0.getDeviceStatus() }
        } catch {
            appLog.debug("Statusabfrage fehlgeschlagen: \(error.localizedDescription, privacy: .public)")
            return
        }
        guard let status, session === self.session, !isRefreshing else { return }
        apply(status)
    }

    private func apply(_ status: DeviceStatus) {
        let previous = lastStatus
        lastStatus = status
        pendingTOC.observe(status.state, changesRunning: runningEdits > 0 || uploads.isRunning)
        if case .connected(var info) = connection, info.status != status {
            info.status = status
            connection = .connected(info)
        }
        guard let previous else { return }

        switch DeviceStatus.discChange(from: previous, to: status) {
        case .inserted:
            discWillChange()
            refresh()
        case .removed:
            discWillChange()
            refreshTask?.cancel()
            refreshTask = nil
            refreshGeneration += 1
            isRefreshing = false
            disc = nil
            content = .noDisc
        case .none:
            break
        }
    }

    /// Eine andere Disc: Rückfragen schließen und den Undo-Verlauf leeren, damit sich nichts
    /// auf die falsche Disc auswirkt.
    private func discWillChange() {
        renameRequest = nil
        deleteRequest = nil
        pendingTOC.reset()
        clearUndo()
    }

    private func clearUndo() {
        undoManagerInUse?.removeAllActions(withTarget: self)
    }

    // MARK: - Bearbeiten

    /// Führt einen Schreibvorgang über die Warteschlange aus. Solange einer läuft, ist `activity`
    /// gesetzt. Bei einem Fehler erscheint eine Meldung und die Disc wird neu eingelesen, damit
    /// die Anzeige wieder stimmt. `changesTOC`: Der Vorgang ändert das Inhaltsverzeichnis, danach
    /// gibt es etwas zu finalisieren (auch wenn er mittendrin scheitert). `writesTOC`: Der Vorgang
    /// schreibt das Inhaltsverzeichnis; solange ist `isWritingTOC` gesetzt.
    private func edit<T: Sendable>(
        _ label: String,
        changesTOC: Bool = true,
        writesTOC: Bool = false,
        _ operation: @escaping @Sendable (NetMDInterface) async throws -> T,
        completion: @escaping (T) -> Void
    ) {
        guard let session else { return }
        if changesTOC { pendingTOC.markChanged() }
        runningEdits += 1
        activity = label
        if writesTOC { isWritingTOC = true }
        Task {
            defer {
                runningEdits -= 1
                if runningEdits == 0 { activity = nil }
                if writesTOC { isWritingTOC = false }
            }
            do {
                let result = try await session.perform(operation)
                guard session === self.session else { return }
                completion(result)
            } catch {
                guard session === self.session else { return }
                appLog.error("\(label, privacy: .public) fehlgeschlagen: \(String(describing: error), privacy: .public)")
                show(error)
                refresh()
            }
        }
    }

    /// Ändert die Disc im Speicher, ohne neu einzulesen.
    func updateDisc(_ change: (inout Disc) -> Void) {
        guard var disc else { return }
        change(&disc)
        self.disc = disc
    }

    /// Umbenennen-Dialog, der gerade offen ist (auch aus dem Menü heraus).
    var renameRequest: RenameRequest?

    func requestDiscRename() {
        guard let disc, canEdit else { return }
        renameRequest = RenameRequest(target: .disc, title: disc.title, fullWidthTitle: disc.fullWidthTitle)
    }

    func requestTrackRename(_ index: Int) {
        guard let track = disc?.tracks.first(where: { $0.index == index }), canEdit else { return }
        renameRequest = RenameRequest(target: .track(index), title: track.title, fullWidthTitle: track.fullWidthTitle)
    }

    /// Name eines Titels in der Warteschlange ändern, bevor er übertragen wird.
    func requestQueueRename(_ id: UUID) {
        guard let item = uploads.items.first(where: { $0.id == id }), item.canRename else { return }
        renameRequest = RenameRequest(target: .queueItem(id), title: item.title, fullWidthTitle: item.fullWidthTitle)
    }

    /// Passen die Titel noch ins Inhaltsverzeichnis, wenn `target` so heißt?
    func titlesFit(_ target: RenameRequest.Target, title: String, fullWidthTitle: String?) -> Bool {
        // Namen in der Warteschlange kürzt die Übertragung auf den Platz, der dann noch frei ist.
        if case .queueItem = target { return true }
        guard var disc else { return false }
        switch target {
        case .disc:
            disc.title = title
            if let fullWidthTitle { disc.fullWidthTitle = fullWidthTitle }
        case .track(let index):
            disc.updateTrack(index) {
                $0.title = title
                if let fullWidthTitle { $0.fullWidthTitle = fullWidthTitle }
            }
        case .group(let index):
            guard let layout = try? disc.layout.renamingGroup(index, title: title, fullWidthTitle: fullWidthTitle) else {
                return false
            }
            disc = disc.withLayout(layout)
        case .queueItem:
            return true
        }
        return TitleLimits.fits(disc)
    }

    /// Benennt einen Track um. `fullWidthTitle == nil` lässt den vollbreiten Titel unverändert.
    func renameTrack(_ index: Int, title: String, fullWidthTitle: String?, undoManager: UndoManager?) {
        guard let old = disc?.tracks.first(where: { $0.index == index }),
              title != old.title || (fullWidthTitle != nil && fullWidthTitle != old.fullWidthTitle)
        else { return }
        applyTrackRename(index, title: title, fullWidthTitle: fullWidthTitle,
                         previous: (old.title, old.fullWidthTitle), undoManager: undoManager)
    }

    /// Schreibt den Titel und registriert sofort die Umkehrung, damit ⌘Z und ⇧⌘Z
    /// (Wiederholen) wie gewohnt funktionieren, auch während das Gerät noch schreibt.
    private func applyTrackRename(
        _ index: Int, title: String, fullWidthTitle: String?,
        previous: (title: String, fullWidth: String), undoManager: UndoManager?
    ) {
        if let undoManager { undoManagerInUse = undoManager }
        undoManager?.registerUndo(withTarget: self) { model in
            model.applyTrackRename(
                index, title: previous.title, fullWidthTitle: fullWidthTitle == nil ? nil : previous.fullWidth,
                previous: (title, fullWidthTitle ?? previous.fullWidth), undoManager: undoManager
            )
        }
        undoManager?.setActionName(String(localized: "Titel umbenennen"))

        edit(String(localized: "Benenne Titel \(index + 1) um …")) { interface in
            try await interface.renameTrack(index, title: title, fullWidthTitle: fullWidthTitle)
            // Zurücklesen, damit die Anzeige zeigt, was wirklich auf der Disc steht.
            let newTitle = try await interface.getTrackTitle(index)
            let newFullWidth = fullWidthTitle == nil ? nil : try await interface.getTrackTitle(index, fullWidth: true)
            return (newTitle, newFullWidth)
        } completion: { (newTitle: String, newFullWidth: String?) in
            self.updateDisc { disc in
                disc.updateTrack(index) {
                    $0.title = newTitle
                    if let newFullWidth { $0.fullWidthTitle = newFullWidth }
                }
            }
        }
    }

    /// Benennt die Disc um. Gruppen bleiben erhalten.
    func renameDisc(title: String, fullWidthTitle: String?, undoManager: UndoManager?) {
        guard let disc, title != disc.title || (fullWidthTitle != nil && fullWidthTitle != disc.fullWidthTitle)
        else { return }
        applyDiscRename(title: title, fullWidthTitle: fullWidthTitle,
                        previous: (disc.title, disc.fullWidthTitle), undoManager: undoManager)
    }

    func applyDiscRename(
        title: String, fullWidthTitle: String?, previous: (title: String, fullWidth: String), undoManager: UndoManager?
    ) {
        if let undoManager { undoManagerInUse = undoManager }
        undoManager?.registerUndo(withTarget: self) { model in
            model.applyDiscRename(
                title: previous.title, fullWidthTitle: fullWidthTitle == nil ? nil : previous.fullWidth,
                previous: (title, fullWidthTitle ?? previous.fullWidth), undoManager: undoManager
            )
        }
        undoManager?.setActionName(String(localized: "Disc umbenennen"))

        edit(String(localized: "Benenne Disc um …")) { interface in
            try await interface.renameDisc(title, fullWidthTitle: fullWidthTitle)
            return (try await interface.getDiscTitle(), try await interface.getDiscTitle(fullWidth: true))
        } completion: { (newTitle: String, newFullWidth: String) in
            self.updateDisc {
                $0.title = newTitle
                $0.fullWidthTitle = newFullWidth
            }
        }
    }

    // MARK: - Verschieben

    /// Wohin ein Track verschoben wird.
    enum MoveTarget: Equatable {
        /// An die Stelle dieses Tracks, in dessen Gruppe (oder ohne Gruppe).
        case track(Int)
        /// Ans Ende dieser Gruppe (Index in `Disc.layout.groups`).
        case endOfGroup(Int)
        /// Aus seiner Gruppe heraus, direkt hinter sie.
        case outOfGroup
    }

    func moveTrack(_ source: Int, to target: MoveTarget, undoManager: UndoManager?) {
        guard let disc, canEdit else { return }
        let layout = disc.layout
        let destination: Int
        let group: Int?
        switch target {
        case .track(let other):
            guard other != source, (0..<disc.trackCount).contains(other) else { return }
            destination = other
            group = layout.group(of: other)
        case .endOfGroup(let index):
            guard layout.groups.indices.contains(index) else { return }
            destination = layout.endOfGroup(index, whenMoving: source)
            group = index
        case .outOfGroup:
            guard let index = layout.group(of: source) else { return }
            destination = layout.endOfGroup(index, whenMoving: source)
            group = nil
        }

        do {
            let newLayout = try layout.moving(source, to: destination, group: group)
            guard destination != source || newLayout != layout else { return }
            let result = disc.movingTrack(source, to: destination, layout: newLayout)
            applyMove(source: source, destination: destination, result: result, previous: disc, undoManager: undoManager)
        } catch {
            show(error)
        }
    }

    /// Zeigt das Ergebnis sofort an und schreibt es dann. Rückgängig verschiebt zurück und
    /// stellt die vorherigen Gruppen wieder her.
    private func applyMove(source: Int, destination: Int, result: Disc, previous: Disc, undoManager: UndoManager?) {
        if let undoManager { undoManagerInUse = undoManager }
        undoManager?.registerUndo(withTarget: self) { model in
            model.applyMove(source: destination, destination: source, result: previous, previous: result,
                            undoManager: undoManager)
        }
        undoManager?.setActionName(String(localized: "Titel verschieben"))

        let rewriteGroups = previous.hasGroups || result.hasGroups
        disc = result
        edit(String(localized: "Verschiebe Titel \(source + 1) …")) { interface in
            if source != destination {
                try await interface.moveTrack(source, to: destination)
            }
            if rewriteGroups {
                try await interface.rewriteDiscGroups(result)
            }
        } completion: { _ in }
    }

    /// Wie mehrere Titel auf einmal verschoben werden.
    enum MultiMove {
        /// Jeder eine Stelle nach oben (−1) oder unten (+1).
        case shift(Int)
        /// Auf diesen Titel abgelegt.
        case onto(Int)
        /// Ans Ende dieser Gruppe (Index in `Disc.layout.groups`).
        case toGroup(Int)
    }

    /// Verschiebt mehrere Titel in einem Schritt (ein Eintrag zum Rückgängigmachen). Liefert
    /// ihre neuen Nummern, damit die Auswahl mitwandert.
    @discardableResult
    func moveTracks(_ tracks: Set<Int>, _ move: MultiMove, undoManager: UndoManager?) -> Set<Int>? {
        guard let disc, canEdit, !tracks.isEmpty else { return nil }
        let layout = disc.layout
        do {
            let plan: TrackMovePlan?
            switch move {
            case .shift(let offset): plan = try layout.shifting(tracks, by: offset)
            case .onto(let target): plan = try layout.dropping(tracks, onto: target)
            case .toGroup(let group): plan = try layout.appending(tracks, toGroup: group)
            }
            guard let plan else { return nil }
            let result = disc.rearranged(order: plan.order, layout: plan.layout)
            applyMoves(plan.steps, undo: plan.undoSteps, count: tracks.count, result: result, previous: disc,
                       undoManager: undoManager)
            return plan.newIndices(of: tracks)
        } catch {
            show(error)
            return nil
        }
    }

    private func applyMoves(_ steps: [TrackMovePlan.Step], undo: [TrackMovePlan.Step], count: Int,
                            result: Disc, previous: Disc, undoManager: UndoManager?) {
        if let undoManager { undoManagerInUse = undoManager }
        undoManager?.registerUndo(withTarget: self) { model in
            model.applyMoves(undo, undo: steps, count: count, result: previous, previous: result, undoManager: undoManager)
        }
        undoManager?.setActionName(String(localized: "Titel verschieben"))

        let rewriteGroups = previous.hasGroups || result.hasGroups
        disc = result
        edit(String(localized: "Verschiebe \(count) Titel …")) { interface in
            for step in steps {
                try await interface.moveTrack(step.source, to: step.destination)
            }
            if rewriteGroups {
                try await interface.rewriteDiscGroups(result)
            }
        } completion: { _ in }
    }

    // MARK: - Gruppen

    /// Lassen sich diese Tracks zu einer Gruppe zusammenfassen? Sie müssen zusammenhängen und
    /// dürfen noch in keiner Gruppe stehen.
    func canGroup(_ tracks: [Int]) -> Bool {
        guard let disc, !tracks.isEmpty else { return false }
        let sorted = tracks.sorted()
        let layout = disc.layout
        return sorted.last! - sorted.first! + 1 == sorted.count && sorted.allSatisfy { layout.group(of: $0) == nil }
    }

    /// Legt eine Gruppe an und liefert ihren Index in `Disc.layout.groups`.
    @discardableResult
    func createGroup(from tracks: [Int], title: String, undoManager: UndoManager?) -> Int? {
        guard let disc, canEdit, canGroup(tracks), let first = tracks.min() else { return nil }
        do {
            let layout = try disc.layout.addingGroup(first: first, count: tracks.count, title: title)
            applyGroupChange(disc.withLayout(layout), previous: disc, label: String(localized: "Lege Gruppe an …"),
                             actionName: String(localized: "Gruppe anlegen"), undoManager: undoManager)
            return layout.group(of: first)
        } catch {
            show(error)
            return nil
        }
    }

    func renameGroup(_ index: Int, title: String, fullWidthTitle: String?, undoManager: UndoManager?) {
        guard let disc, canEdit, disc.layout.groups.indices.contains(index) else { return }
        let old = disc.layout.groups[index]
        guard title != old.title || (fullWidthTitle != nil && fullWidthTitle != (old.fullWidthTitle ?? "")) else { return }
        do {
            let layout = try disc.layout.renamingGroup(index, title: title, fullWidthTitle: fullWidthTitle)
            applyGroupChange(disc.withLayout(layout), previous: disc, label: String(localized: "Benenne Gruppe um …"),
                             actionName: String(localized: "Gruppe umbenennen"), undoManager: undoManager)
        } catch {
            show(error)
        }
    }

    func dissolveGroup(_ index: Int, undoManager: UndoManager?) {
        guard let disc, canEdit else { return }
        do {
            let layout = try disc.layout.removingGroup(index)
            applyGroupChange(disc.withLayout(layout), previous: disc, label: String(localized: "Löse Gruppe auf …"),
                             actionName: String(localized: "Gruppe auflösen"), undoManager: undoManager)
        } catch {
            show(error)
        }
    }

    func requestGroupRename(_ index: Int) {
        guard let group = disc?.layout.groups[safe: index], canEdit else { return }
        renameRequest = RenameRequest(target: .group(index), title: group.title, fullWidthTitle: group.fullWidthTitle ?? "")
    }

    /// Zeigt die neue Aufteilung sofort an und schreibt dann den Disc-Titel neu.
    func applyGroupChange(
        _ result: Disc, previous: Disc, label: String, actionName: String, undoManager: UndoManager?
    ) {
        if let undoManager { undoManagerInUse = undoManager }
        undoManager?.registerUndo(withTarget: self) { model in
            model.applyGroupChange(previous, previous: result, label: label, actionName: actionName,
                                   undoManager: undoManager)
        }
        undoManager?.setActionName(actionName)

        disc = result
        edit(label) { interface in
            try await interface.rewriteDiscGroups(result)
        } completion: { _ in }
    }

    // MARK: - Löschen

    /// Rückfrage vor dem Löschen, die gerade offen ist.
    var deleteRequest: DeleteRequest?

    /// Fragt vor dem Löschen, außer die Rückfrage ist in den Einstellungen aus.
    func requestDeleteTracks(_ tracks: Set<Int>) {
        guard let disc, canEdit, !tracks.isEmpty else { return }
        let request = DeleteRequest(kind: .tracks(tracks), disc: disc)
        if AppSettings.confirmDeleteTracks {
            deleteRequest = request
        } else {
            performDelete(request)
        }
    }

    /// Fragt immer, auch wenn die Rückfrage für Titel aus ist.
    func requestWipeDisc() {
        guard let disc, canEdit else { return }
        deleteRequest = DeleteRequest(kind: .disc, disc: disc)
    }

    /// Löscht nach der Bestätigung. Vorher prüft die App am Gerät, ob noch dieselbe Disc
    /// eingelegt ist (Titelanzahl und Disc-Titel). Danach wird die Disc neu eingelesen.
    func performDelete(_ request: DeleteRequest) {
        deleteRequest = nil
        guard let disc, canEdit, disc == request.disc else {
            errorMessage = DiscChangedError().errorDescription
            return
        }
        // Gelöschte Titel machen die Nummern im Undo-Verlauf ungültig.
        clearUndo()
        edit(request.activity) { interface in
            guard try await interface.getTrackCount() == disc.trackCount,
                  try await interface.getDiscTitle() == disc.title
            else { throw DiscChangedError() }
            switch request.kind {
            case .tracks(let tracks):
                try await interface.deleteTracks(tracks, from: disc)
            case .disc:
                try await interface.wipeDisc()
            }
        } completion: { _ in
            self.refresh()
        }
    }

    // MARK: - Finalisieren

    /// „Finalisieren“: Der Player schreibt das Inhaltsverzeichnis jetzt auf die Disc, statt erst
    /// nach einigen Minuten oder nach Stopp am Gerät. Danach lässt sich die Disc entnehmen.
    func finalize() {
        guard canFinalize else { return }
        let startGeneration = pendingTOC.generation
        edit(String(localized: "Schreibe Inhaltsverzeichnis …"), changesTOC: false, writesTOC: true) { interface in
            try await interface.writeTOC()
        } completion: { result in
            self.pendingTOC.finalized(startedAt: startGeneration)
            switch result {
            case .written:
                self.showNotice(String(localized: "Inhaltsverzeichnis geschrieben · Die Disc lässt sich entnehmen"))
            case .notObserved:
                appLog.info("Finalisieren: Der Player hat kein Schreiben gemeldet")
                self.showNotice(String(localized: "Der Player meldet nichts zu schreiben · Notfalls am Player Stopp drücken"))
            }
        }
    }

    // MARK: - Wiedergabe

    enum PlaybackCommand {
        case play, pause, stop, next, previous
        /// Zu diesem Titel springen und abspielen.
        case playTrack(Int)
    }

    var deviceStatus: DeviceStatus? { deviceInfo?.status }

    /// Läuft die Wiedergabe (auch beim Spulen)?
    var isPlaying: Bool {
        guard let state = deviceStatus?.state else { return false }
        return state == .playing || state == .fastForward || state == .rewind
    }

    /// Titel, der gerade spielt oder pausiert ist.
    var currentTrack: Int? {
        guard let status = deviceStatus, isPlaying || status.state == .paused else { return nil }
        return status.track
    }

    var canControlPlayback: Bool {
        session != nil && content == .loaded && (disc?.trackCount ?? 0) > 0 && !uploads.isRunning
    }

    /// Sendet einen Wiedergabebefehl und liest wie Web MiniDisc Pro nach einer halben Sekunde
    /// den Status, damit Knöpfe und Markierung gleich stimmen.
    func control(_ command: PlaybackCommand) {
        guard let session, canControlPlayback, let disc else { return }
        let starts: Bool
        switch command {
        case .play, .playTrack:
            leaveCD()
            starts = currentTrack == nil
        default:
            starts = false
        }
        let current = deviceStatus?.track
        let trackCount = disc.trackCount
        Task {
            do {
                let status = try await session.perform { interface in
                    switch command {
                    case .play: try await interface.play()
                    case .pause: try await interface.pause()
                    case .stop: await interface.stop()
                    case .next: try await interface.skipTrack(.next, current: current, trackCount: trackCount)
                    case .previous: try await interface.skipTrack(.previous, current: current, trackCount: trackCount)
                    case .playTrack(let track):
                        try await interface.gotoTrack(track)
                        try await interface.play()
                    }
                    try? await Task.sleep(for: .milliseconds(500))
                    return try await interface.getDeviceStatus()
                }
                guard session === self.session else { return }
                apply(status)
                if starts && isPlaying { announceMiniDiscPlayback() }
            } catch {
                guard session === self.session else { return }
                appLog.error("Wiedergabe fehlgeschlagen: \(String(describing: error), privacy: .public)")
                show(error)
            }
        }
    }

    func togglePlayback() {
        control(isPlaying ? .pause : .play)
    }

    /// Die MiniDisc spielt im Player, nicht auf dem Mac: Wer nichts hört, erfährt beim Start aus
    /// dem Stopp kurz, warum. Pause, Weiter und Titelwechsel zeigen das nicht noch einmal.
    func announceMiniDiscPlayback() {
        showNotice(String(localized: "MiniDisc spielt · Ton nur am Audioausgang des Players"),
                   systemImage: "headphones", seconds: 4)
    }

    // MARK: - Titel hinzufügen

    /// „Titel hinzufügen …“: geht immer, auch ohne Player oder Disc (dann in die Warteschlange).
    func requestImport() {
        isImporting = true
    }

    /// Ins Fenster gezogen: Dateien, Ordner, Titel aus der Musik-App.
    func addDrop(_ providers: [NSItemProvider]) {
        receivingDrops += 1
        Task {
            let (urls, errors) = await AudioDrop.receive(providers)
            await addFiles(urls, errors: errors)?.value
            receivingDrops -= 1
        }
    }

    /// Reiht Audiodateien und die Audiodateien in Ordnern ein. Sie warten auf „Übertragen“;
    /// LP-Titel werden schon kodiert. Das geht auch ohne Player oder Disc. Soll die Übertragung
    /// sofort starten und liegt eine beschreibbare Disc bereit, prüft die App vorher, ob die
    /// Titel zusammen mit den schon wartenden noch auf die Disc passen, und startet sie (oder
    /// hängt sie an die laufende an).
    /// Liefert die Task, die die Dateien liest und einreiht; `nil`, wenn nichts einzureihen ist.
    @discardableResult
    func addFiles(_ urls: [URL], errors earlierErrors: [String] = []) -> Task<Void, Never>? {
        // Das CD-Symbol oder Titel von einer Audio-CD nehmen den Weg über die CD-Seite.
        let urls = takeCDFiles(urls)
        guard !urls.isEmpty else {
            if !earlierErrors.isEmpty { problem = fileProblem(earlierErrors, added: 0) }
            return nil
        }
        return Task {
            let (newItems, errors) = await uploads.makeItems(for: urls)
            let messages = earlierErrors + errors
            var full: Problem?
            if !newItems.isEmpty {
                if AppSettings.startUploadsImmediately, canUpload, let disc {
                    let tracks = (uploads.pendingItems + newItems).map { ($0.duration, $0.mode.wireformat) }
                    if let detail = UploadSpace.check(disc: disc, tracks: tracks).message {
                        full = ErrorHelp.discFull(detail, titleCount: newItems.count)
                    } else {
                        uploads.append(newItems, release: true)
                        startUploads()
                    }
                } else {
                    // Passen sie nicht, zeigt das die Warteschlange; „Übertragen“ geht dann nicht.
                    // Ohne Player oder beschreibbare Disc warten sie, bis eine bereitliegt.
                    uploads.append(newItems, release: false)
                    showQueuedNotice()
                }
            }
            if var full {
                if !messages.isEmpty { full.message += "\n\n" + messages.joined(separator: "\n") }
                problem = full
            } else if !messages.isEmpty {
                problem = fileProblem(messages, added: newItems.count)
            }
        }
    }

    /// Hinweis, nachdem Titel in die Warteschlange gekommen sind: wie viele warten, und ob sie
    /// sich übertragen lassen oder woran es fehlt.
    func showQueuedNotice() {
        let waiting = uploads.heldItems.count
        guard waiting > 0 else { return }
        if let reason = transferBlockedReason {
            showNotice(waiting == 1 ? String(localized: "1 Titel wartet in der Warteschlange · \(reason)")
                       : String(localized: "\(waiting) Titel warten in der Warteschlange · \(reason)"))
        } else {
            showNotice(waiting == 1 ? String(localized: "1 Titel wartet in der Warteschlange · Übertragen mit ⌘↩")
                       : String(localized: "\(waiting) Titel warten in der Warteschlange · Übertragen mit ⌘↩"))
        }
    }

    /// Meldung für Dateien, die sich nicht hinzufügen ließen.
    private func fileProblem(_ messages: [String], added: Int) -> Problem {
        var problem = ErrorHelp.audioFile(messages.joined(separator: "\n"))
        if messages.count > 1 { problem.title = String(localized: "\(messages.count) Dateien lassen sich nicht übertragen") }
        if added > 0 {
            problem.message += "\n\n" + (added == 1 ? String(localized: "Ein Titel wurde hinzugefügt.")
                                                   : String(localized: "\(added) Titel wurden hinzugefügt."))
        }
        return problem
    }

    /// Ob sich die wartenden Titel jetzt übertragen lassen.
    var transferState: StartState { uploads.startState(disc: disc) }

    var canStartTransfer: Bool {
        guard canUpload, !uploads.isCancelling, case .ready = transferState else { return false }
        return true
    }

    /// „Übertragen“: gibt die wartenden Titel frei und startet die Übertragung. Läuft schon
    /// eine, kommen sie dort hinten dran.
    func startTransfer() {
        guard canStartTransfer else { return }
        uploads.releaseWaiting()
        startUploads()
    }

    func startUploads() {
        guard let session, let disc, canUpload, !uploads.isRunning, uploads.hasReleasedWaitingItems else { return }
        // Rückgängig würde mit dem Stand vor den neuen Titeln arbeiten.
        clearUndo()
        if case .queueItem = renameRequest?.target {} else { renameRequest = nil }
        deleteRequest = nil
        cacheCleanup = nil
        uploads.start(session: session, disc: disc)
        Task { await Notifier.shared.requestAuthorizationIfNeeded() }
    }

    private func uploadsFinished(_ error: Error?) {
        // Die Übertragung endet mit `release`; darauf schreibt der Player das Inhaltsverzeichnis
        // selbst. Nach einem Fehler kann noch etwas ausstehen.
        if error == nil { pendingTOC.reset() } else { pendingTOC.markChanged() }
        if let error {
            appLog.error("Übertragung fehlgeschlagen: \(String(describing: error), privacy: .public)")
            show(error, context: String(localized: "Die Übertragung wurde abgebrochen."))
        } else if uploads.hasReleasedWaitingItems {
            // Während des Abschlusses freigegeben.
            startUploads()
            return
        }
        Notifier.shared.uploadsFinished(uploads.takeRunSummary(), error: error, discTitle: disc?.title,
                                        stillWaiting: uploads.heldItems.count)
        // Titel von Audio-CDs: Disc-Titel oder Gruppe aus dem Album, vor dem Neueinlesen.
        if error == nil { nameCDAlbums() }
        // Zeigt, was wirklich auf der Disc steht.
        refresh()
    }
}



extension Array {
    subscript(safe index: Int) -> Element? {
        indices.contains(index) ? self[index] : nil
    }
}



extension Disc {
    /// Ändert einen Track in seiner Gruppe.
    mutating func updateTrack(_ index: Int, _ change: (inout DiscTrack) -> Void) {
        for g in groups.indices {
            if let t = groups[g].tracks.firstIndex(where: { $0.index == index }) {
                change(&groups[g].tracks[t])
                return
            }
        }
    }
}
