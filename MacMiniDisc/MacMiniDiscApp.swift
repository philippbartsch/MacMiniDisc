import AudioCD
import SwiftUI

@main
struct MacMiniDiscApp: App {
    @NSApplicationDelegateAdaptor private var appDelegate: AppDelegate
    @State private var model = AppModel()

    init() {
        ToolTips.register()
    }

    var body: some Scene {
        Window("MacMiniDisc", id: "main") {
            ContentView()
                .environment(model)
                .frame(minWidth: WindowLayout.minWidth, minHeight: WindowLayout.minHeight)
                .themedRoot()
                .task {
                    // Unter Unit-Tests läuft die App nur als Gastgeber; sie greift nicht aufs Gerät zu.
                    guard !AppEnvironment.isRunningTests else { return }
                    appDelegate.model = model
                    model.start()
                }
        }
        // Größe beim allerersten Öffnen; danach stellt macOS die zuletzt gewählte Größe und Position her.
        .defaultSize(width: 800, height: 600)
        .commands {
            SidebarMenuCommands(model: model)
            // Das Fenster hat keinen Titel (die Symbolleiste nennt den Player), deshalb führt macOS es
            // nicht im Fenster-Menü. Dieser Eintrag öffnet es wieder, wenn es geschlossen ist.
            CommandGroup(after: .windowArrangement) {
                Divider()
                MainWindowButton {} label: {
                    Text("MacMiniDisc")
                }
                .keyboardShortcut("0")
            }
            CommandGroup(replacing: .help) {
                Button("Fehlerbericht kopieren") {
                    model.copyErrorReport()
                }
            }
            CommandGroup(replacing: .appTermination) {
                // Eigener Eintrag: Mit offener Meldung ignoriert AppKit das übliche „Beenden“.
                Button("MacMiniDisc beenden") {
                    appDelegate.quit()
                }
                .keyboardShortcut("q")
            }
            CommandGroup(replacing: .appInfo) {
                Button("Über MacMiniDisc") {
                    AboutPanel.show()
                }
            }
            CommandGroup(replacing: .newItem) {
                MainWindowButton {
                    model.requestImport()
                } label: {
                    Text("Titel hinzufügen …")
                }
                .keyboardShortcut("o")

                Divider()

                // Eingelesene CD-Titel und übrige Dateien der App im temporären Ordner; Titel in
                // der Warteschlange behalten ihre Dateien.
                MainWindowButton {
                    model.requestCacheCleanup()
                } label: {
                    Text("Zwischenspeicher leeren …")
                }
                .disabled(!model.canClearCache)
            }
            DiscMenuCommands(model: model)
        }

        // Der Playlist-Composer: ein eigenes Fenster neben dem Hauptfenster, über
        // Fenster > Playlist-Composer (⌥⌘P), den Knopf in der Symbolleiste oder das Kontextmenü
        // eines CD-Titels. Fest breit, nur die Höhe lässt sich ziehen.
        Window("Playlist-Planer", id: PlaylistComposerView.windowID) {
            PlaylistComposerView()
                .environment(model)
                .frame(width: PlaylistComposerView.width)
                .frame(minHeight: PlaylistComposerView.minHeight, maxHeight: .infinity)
                .themedRoot()
        }
        .defaultSize(width: PlaylistComposerView.width, height: 720)
        .windowResizability(.contentSize)
        .keyboardShortcut("p", modifiers: [.command, .option])

        Settings {
            SettingsView()
                .environment(model)
                .themedRoot()
        }
        // Wächst mit, wenn z. B. der Hinweis zu ausgeschalteten Mitteilungen dazukommt.
        .windowResizability(.contentSize)
    }
}

/// Menüeintrag, der zuerst das Hauptfenster öffnet oder nach vorn holt. Dateiauswahl, Umbenennen
/// und die Rückfrage vor dem Löschen hängen an diesem Fenster; ist es geschlossen, erschienen sie
/// sonst erst beim nächsten Öffnen.
struct MainWindowButton<Label: View>: View {
    @Environment(\.openWindow) private var openWindow
    let action: () -> Void
    @ViewBuilder let label: () -> Label

    var body: some View {
        Button {
            let wasOpen = MainWindow.isVisible
            openWindow(id: "main")
            guard !wasOpen else {
                action()
                return
            }
            // Erst wenn das Fenster zu sehen ist: Ein Dialog, der schon beim Öffnen ansteht, hielte
            // es sonst unsichtbar, und die Dateiauswahl erschiene gar nicht.
            Task { @MainActor in
                for _ in 0..<50 where !MainWindow.isVisible {
                    try? await Task.sleep(for: .milliseconds(20))
                }
                try? await Task.sleep(for: .milliseconds(100))
                action()
            }
        } label: {
            label()
        }
    }
}

enum MainWindow {
    /// Das Hauptfenster (Szene „main“) ist offen und nicht im Dock abgelegt.
    @MainActor
    static var isVisible: Bool {
        NSApp.windows.contains { $0.identifier?.rawValue == "main" && $0.isVisible }
    }
}

enum AppEnvironment {
    /// Die App läuft als Gastgeber für Unit-Tests.
    static let isRunningTests = ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
        || ProcessInfo.processInfo.environment["XCTestBundlePath"] != nil
        || NSClassFromString("XCTestCase") != nil
}

/// Beenden: Solange Titel übertragen werden, fragt die App nach; ein abgebrochener Titel fehlt
/// sonst auf der Disc. Sonst gibt sie das Gerät sauber frei, bevor sie endet.
///
/// Alle Wege zum Beenden laufen über `quit(onCancel:)`: ⌘Q und „MacMiniDisc beenden“ im Menü,
/// „Beenden“ im Dock und das Abmelden (Apple Event) sowie `kill` (SIGTERM). Hängt ein Sheet am
/// Fenster – die Fehlermeldung, „Umbenennen“, die Rückfrage vor dem Löschen oder die
/// Dateiauswahl –, ignoriert AppKit `terminate(_:)` nämlich stillschweigend; die App ließ sich
/// dann nur noch hart beenden. Deshalb schließt `quit` solche Sheets zuerst (jedes bedeutet hier
/// „Abbrechen“) und beendet dann wie gewohnt.
///
/// Dateien, die mit MacMiniDisc geöffnet werden („Öffnen mit“, `open -a`), kommen in die
/// Upload-Warteschlange. Eine ganze Audio-CD zeigt nur die CD-Seite.
/// Tooltips der App: schneller und etwas größer als die von macOS (1,5 s, 11 pt). Die Werte stehen
/// nur in der Registrierung; wer sie global mit `defaults write -g` setzt, behält seine eigenen.
/// AppKit liest sie beim ersten Tooltip, deshalb so früh wie möglich.
enum ToolTips {
    /// Millisekunden, bis ein Tooltip erscheint.
    static let initialDelay = 300
    /// Schriftgröße in Punkt.
    static let fontSize = 12

    static func register() {
        UserDefaults.standard.register(defaults: [
            "NSInitialToolTipDelay": initialDelay,
            "NSToolTipsFontSize": fontSize,
        ])
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    /// Für die Einstellungen („Jetzt neu starten“).
    @MainActor static weak var shared: AppDelegate?
    weak var model: AppModel?
    private var terminationSignal: DispatchSourceSignal?
    /// Beim Beenden mit offenem Dialog schon bestätigt, dass die Übertragung abbrechen darf.
    private var quitWhileUploadingConfirmed = false
    /// Die Sheets werden gerade fürs Beenden geschlossen.
    private var isClosingSheets = false
    /// Wird gerufen, wenn das Beenden doch nicht stattfindet.
    private var quitCancelled: (() -> Void)?

    @MainActor
    func applicationWillFinishLaunching(_ notification: Notification) {
        Self.shared = self
        // Vor dem Start, damit auch ein Klick auf eine Mitteilung ankommt.
        Notifier.shared.setUp()
        // Vor dem ersten Fenster, damit es nicht erst in der Systemdarstellung aufblitzt.
        AppAppearance.current().apply()
        AppIconStyle.current().apply()
    }

    @MainActor
    func applicationDidFinishLaunching(_ notification: Notification) {
        // `kill` soll denselben Weg nehmen wie ⌘Q, damit kein USB-Befehl mittendrin abreißt.
        signal(SIGTERM, SIG_IGN)
        let source = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
        source.setEventHandler { [weak self] in
            MainActor.assumeIsolated { self?.quit() }
        }
        source.resume()
        terminationSignal = source
        // „Beenden“ im Dock, Abmelden, Neustart: nach AppKits eigenem Handler, damit dieser ersetzt wird.
        NSAppleEventManager.shared().setEventHandler(
            self, andSelector: #selector(handleQuitEvent(_:withReplyEvent:)),
            forEventClass: AEEventClass(kCoreEventClass), andEventID: AEEventID(kAEQuitApplication)
        )
    }

    /// Menüs ohne Einträge ausblenden. Gemeint ist „Darstellung“: Seit „Seitenleiste“ im Menü
    /// „Fenster“ steht, ist es leer, SwiftUI legt es aber trotzdem an. Weil SwiftUI die Menüleiste
    /// bei Änderungen neu aufbaut, vor jedem Ereignis.
    @MainActor
    func applicationWillUpdate(_ notification: Notification) {
        for item in NSApp.mainMenu?.items ?? [] {
            guard let menu = item.submenu else { continue }
            let isEmpty = menu.items.allSatisfy { $0.isSeparatorItem || $0.isHidden }
            if item.isHidden != isEmpty { item.isHidden = isEmpty }
        }
    }

    /// Das rote Kreuz schließt nur das Fenster; die App läuft weiter, wie bei den meisten Mac-Apps.
    /// SwiftUI beendet eine App mit einer einzelnen `Window`-Szene sonst mit ihrem Fenster.
    /// Wieder auf geht das Fenster mit einem Klick aufs Dock-Symbol oder über Fenster > MacMiniDisc (⌘0).
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    @MainActor
    func application(_ application: NSApplication, open urls: [URL]) {
        let files = urls.filter(\.isFileURL)
        // Öffnet macOS MacMiniDisc beim Einlegen einer Musik-CD, kann die CD als Dokument dabei
        // sein. Sie soll dann nicht gleich ganz in die Warteschlange, auch nicht, wenn die App sie
        // noch nicht kennt (gerade gestartet); die CD-Seite zeigt sie.
        let cds = files.filter(CDVolume.isAudioCDRoot)
        if !cds.isEmpty {
            appLog.info("Mit der Audio-CD geöffnet: \(cds.map { $0.path(percentEncoded: false) }, privacy: .public)")
            model?.cdOpened()
        }
        model?.addFiles(files.filter { !CDVolume.isAudioCDRoot($0) })
    }

    @MainActor
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let model else { return .terminateNow }
        if model.uploads.isRunning {
            // Mit offenem Dialog hat `quit` schon gefragt.
            if quitWhileUploadingConfirmed { return .terminateNow }
            return confirmQuitWhileUploading() ? .terminateNow : .terminateCancel
        }
        Task { @MainActor in
            await model.shutDown()
            appLog.info("Beenden: Gerät freigegeben")
            sender.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }

    // MARK: - Beenden

    /// Beendet die App; offene Sheets schließt sie vorher. `onCancel` läuft, wenn die App doch
    /// bleibt (z. B. „Weiter übertragen“).
    @MainActor
    func quit(onCancel: (() -> Void)? = nil) {
        guard !isClosingSheets else { return }
        guard Self.hasAttachedSheet else {
            scheduleTerminate(onCancel: onCancel)
            return
        }
        // Wer die Übertragung weiterlaufen lässt, behält auch seinen Dialog.
        guard confirmQuitWhileUploading() else {
            onCancel?()
            return
        }
        isClosingSheets = true
        appLog.info("Beenden: offene Dialoge werden geschlossen")
        model?.dismissDialogsForQuit()
        Task { @MainActor in
            // SwiftUI blendet die Sheets animiert aus.
            await Self.waitForSheets(seconds: 1)
            // Was dann noch hängt, direkt schließen.
            for window in NSApp.windows {
                if let sheet = window.attachedSheet { window.endSheet(sheet, returnCode: .cancel) }
            }
            await Self.waitForSheets(seconds: 0.5)
            if Self.hasAttachedSheet { appLog.error("Beenden: ein Dialog ließ sich nicht schließen") }
            isClosingSheets = false
            scheduleTerminate(onCancel: onCancel)
        }
    }

    /// `terminate` nicht aus einem Block der Haupt-Queue heraus aufrufen (Signal, Task): Bei
    /// `.terminateLater` wartet AppKit in einer inneren Ereignisschleife, und solange der Block
    /// läuft, kämen die Tasks fürs Aufräumen nie dran. Ein `perform` läuft dagegen aus der
    /// Ereignisschleife.
    @MainActor
    private func scheduleTerminate(onCancel: (() -> Void)?) {
        quitCancelled = onCancel
        perform(#selector(terminateFromRunLoop), with: nil, afterDelay: 0)
    }

    @MainActor @objc private func terminateFromRunLoop() {
        NSApp.terminate(nil)
        // Kehrt `terminate` zurück, bleibt die App.
        let cancelled = quitCancelled
        quitCancelled = nil
        quitWhileUploadingConfirmed = false
        cancelled?()
    }

    /// Quit-Apple-Event. Die Antwort wartet, bis feststeht, ob die App endet; bleibt sie, erfährt
    /// der Absender (z. B. das Abmelden) es als „abgebrochen“.
    @MainActor @objc private func handleQuitEvent(_ event: NSAppleEventDescriptor, withReplyEvent reply: NSAppleEventDescriptor) {
        let manager = NSAppleEventManager.shared()
        guard let suspension = manager.suspendCurrentAppleEvent() else {
            quit()
            return
        }
        quit {
            manager.replyAppleEvent(forSuspensionID: suspension)
                .setParam(NSAppleEventDescriptor(int32: Int32(userCanceledErr)), forKeyword: AEKeyword(keyErrorNumber))
            manager.resume(withSuspensionID: suspension)
        }
    }

    /// Neu starten, z. B. für eine andere Sprache: Ein kleiner Helfer wartet, bis diese Instanz
    /// beendet ist (auf dem üblichen Weg, mit sauberer Freigabe des Geräts), und öffnet die App
    /// dann wieder. Während einer Übertragung nicht; bleibt die App doch, endet der Helfer.
    @MainActor
    func relaunch() {
        guard model?.uploads.isRunning != true else { return }
        let helper = Process()
        helper.executableURL = URL(fileURLWithPath: "/bin/sh")
        helper.arguments = [
            "-c", "while /bin/kill -0 \(ProcessInfo.processInfo.processIdentifier) 2>/dev/null; do /bin/sleep 0.2; done; /usr/bin/open \"$0\"",
            Bundle.main.bundlePath,
        ]
        do {
            try helper.run()
        } catch {
            appLog.error("Neustart: Helfer startet nicht: \(error.localizedDescription, privacy: .public)")
            return
        }
        appLog.info("Neustart")
        quit { helper.terminate() }
    }

    /// Hängt gerade an einem Fenster ein Sheet?
    @MainActor
    static var hasAttachedSheet: Bool { NSApp.windows.contains { $0.attachedSheet != nil } }

    @MainActor
    private static func waitForSheets(seconds: Double) async {
        let deadline = Date().addingTimeInterval(seconds)
        while hasAttachedSheet, Date() < deadline {
            try? await Task.sleep(for: .milliseconds(20))
        }
    }

    /// Fragt nach, solange Titel übertragen werden; ohne Übertragung `true`.
    @MainActor
    func confirmQuitWhileUploading() -> Bool {
        guard let model, model.uploads.isRunning else { return true }
        let alert = NSAlert()
        alert.messageText = String(localized: "Es werden gerade Titel übertragen.")
        alert.informativeText = String(localized: "Wenn du MacMiniDisc jetzt beendest, fehlt der laufende Titel auf der Disc. Mit „Disc > Übertragung abbrechen“ endet sie sauber nach diesem Titel.")
        alert.alertStyle = .warning
        alert.addButton(withTitle: String(localized: "Weiter übertragen"))
        alert.addButton(withTitle: String(localized: "Trotzdem beenden"))
        let confirmed = alert.runModal() == .alertSecondButtonReturn
        quitWhileUploadingConfirmed = confirmed
        return confirmed
    }
}
