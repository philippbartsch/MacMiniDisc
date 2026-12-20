import Foundation
import Observation

/// Was macOS beim Einlegen einer Musik-CD tut, eingestellt unter Systemeinstellungen > CDs & DVDs.
///
/// macOS speichert das in der Domäne `com.apple.digihub` unter `com.apple.digihub.cd.music.appeared`:
/// ein Wörterbuch mit `action` (1 keine Aktion, 2 Aktion erfragen, 5 andere App, 6 Skript,
/// 101 Musik öffnen) und bei 5 `otherapp` mit der App als Datei-URL (`_CFURLString`,
/// `_CFURLStringType` 15), bei 6 `otherscript`. Fehlt der Schlüssel, gilt „Musik öffnen“.
enum CDInsertAction: Equatable {
    /// „Musik öffnen“; gilt auch, wenn nichts eingestellt ist.
    case openMusic
    /// „Keine Aktion“.
    case ignore
    /// „Aktion erfragen“.
    case ask
    /// „Andere App öffnen …“ mit dieser App.
    case openApp(URL)
    /// „Skript ausführen …“.
    case runScript(URL?)
    /// Ein Wert, den MacMiniDisc nicht kennt.
    case other(Int)

    static let musicCDKey = "com.apple.digihub.cd.music.appeared"

    init(_ value: [String: Any]?) {
        guard let value else {
            self = .openMusic
            return
        }
        let action = (value["action"] as? NSNumber)?.intValue ?? 101
        switch action {
        case 1: self = .ignore
        case 2: self = .ask
        case 5: self = Self.url(value["otherapp"]).map { .openApp($0) } ?? .other(5)
        case 6: self = .runScript(Self.url(value["otherscript"]))
        case 101: self = .openMusic
        default: self = .other(action)
        }
    }

    /// Der Wert, den die Systemeinstellungen für „Andere App öffnen …“ schreiben.
    static func value(opening app: URL) -> [String: Any] {
        ["action": 5, "otherapp": ["_CFURLString": app.absoluteString, "_CFURLStringType": 15]]
    }

    /// `_CFURLString` als Datei-URL (`_CFURLStringType` 15) oder als Pfad (0).
    static func url(_ value: Any?) -> URL? {
        guard let entry = value as? [String: Any], let string = entry["_CFURLString"] as? String, !string.isEmpty else {
            return nil
        }
        return string.hasPrefix("file:") ? URL(string: string) : URL(filePath: string)
    }

    /// Wie in den Systemeinstellungen: „Musik öffnen“, „MacMiniDisc öffnen“, „Keine Aktion“.
    var label: String {
        switch self {
        case .openMusic: String(localized: "Musik öffnen")
        case .ignore: String(localized: "Keine Aktion")
        case .ask: String(localized: "Aktion erfragen")
        case .openApp(let url): String(localized: "\(Self.appName(url)) öffnen")
        case .runScript(let url?): String(localized: "\(url.deletingPathExtension().lastPathComponent) ausführen")
        case .runScript(nil): String(localized: "Skript ausführen")
        case .other: String(localized: "Andere Aktion")
        }
    }

    /// Name einer App ohne „.app“, z. B. „MacMiniDisc“ oder „MacMiniDisc-audio-cd-komfort“.
    static func appName(_ url: URL) -> String {
        url.deletingPathExtension().lastPathComponent
    }
}

/// Wo die Einstellung von macOS liegt. Tests setzen eine Attrappe ein.
protocol CDInsertSettingStore: AnyObject {
    var value: [String: Any]? { get set }
}

/// Die Einstellung in den Einstellungen von macOS, gelesen und geschrieben wie von den
/// Systemeinstellungen: über CFPreferences und mit der Meldung `com.apple.digihub.prefchanged`,
/// auf die der SystemUIServer sie neu liest. Er öffnet beim Einlegen die eingestellte App.
/// Eine offizielle Schnittstelle dafür gibt es nicht; ein künftiges macOS kann das ändern.
final class DigiHubSettingStore: CDInsertSettingStore {
    static let domain = "com.apple.digihub"
    static let changedNotification = Notification.Name("com.apple.digihub.prefchanged")

    var value: [String: Any]? {
        get {
            CFPreferencesAppSynchronize(Self.domain as CFString)
            return CFPreferencesCopyAppValue(CDInsertAction.musicCDKey as CFString, Self.domain as CFString) as? [String: Any]
        }
        set {
            CFPreferencesSetAppValue(CDInsertAction.musicCDKey as CFString, newValue.map { $0 as NSDictionary }, Self.domain as CFString)
            CFPreferencesAppSynchronize(Self.domain as CFString)
            DistributedNotificationCenter.default().postNotificationName(
                Self.changedNotification, object: nil, userInfo: nil, deliverImmediately: true
            )
        }
    }
}

/// Einstellung „Beim Einlegen einer Audio-CD MacMiniDisc öffnen“: setzt in macOS „Beim Einlegen
/// einer Musik-CD“ auf diese Kopie von MacMiniDisc und merkt sich, was vorher galt. Ausschalten
/// stellt das wieder her.
///
/// Ob die Einstellung an ist, steht nur in macOS: Wer sie dort ändert, sieht das auch hier. Eine
/// andere Kopie von MacMiniDisc (etwa der Build eines anderen Branches) zählt als an; die
/// Einstellungen bieten dann an, diese Kopie zu nehmen.
@MainActor
@Observable
final class CDAutoOpen {
    static let shared = CDAutoOpen()

    /// Was macOS gerade beim Einlegen einer Musik-CD tut.
    private(set) var action: CDInsertAction = .openMusic
    /// Was beim Ausschalten wieder gilt.
    private(set) var restoredAction: CDInsertAction = .openMusic
    /// Diese Kopie von MacMiniDisc.
    let app: URL
    @ObservationIgnored private let bundleIdentifier: String?
    @ObservationIgnored private let store: CDInsertSettingStore
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private var observer: NSObjectProtocol?

    init(app: URL = Bundle.main.bundleURL, bundleIdentifier: String? = Bundle.main.bundleIdentifier,
         store: CDInsertSettingStore = DigiHubSettingStore(), defaults: UserDefaults = .standard,
         observesChanges: Bool = true) {
        self.app = app
        self.bundleIdentifier = bundleIdentifier
        self.store = store
        self.defaults = defaults
        refresh()
        guard observesChanges else { return }
        // Auch Änderungen in den Systemeinstellungen, solange die Einstellungen offen sind.
        observer = DistributedNotificationCenter.default().addObserver(
            forName: DigiHubSettingStore.changedNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
    }

    /// macOS öffnet beim Einlegen MacMiniDisc, diese oder eine andere Kopie.
    var isOn: Bool {
        guard case .openApp(let url) = action else { return false }
        return isMacMiniDisc(url)
    }

    /// macOS öffnet eine andere Kopie von MacMiniDisc als diese.
    var otherCopy: URL? {
        guard case .openApp(let url) = action, isMacMiniDisc(url), !Self.samePath(url, app) else { return nil }
        return url
    }

    /// Liest die Einstellung von macOS neu.
    func refresh() {
        action = CDInsertAction(store.value)
        restoredAction = CDInsertAction(restoreValue)
    }

    /// Beim Einlegen diese Kopie öffnen. Was vorher galt, merkt sich MacMiniDisc, außer es war
    /// schon MacMiniDisc (dann bleibt das Gemerkte).
    func enable() {
        let current = store.value
        if !opensMacMiniDisc(current) {
            defaults.set(current.map { ["value": $0] } ?? [String: Any](), forKey: SettingsKey.cdAutoOpenPrevious)
        }
        store.value = CDInsertAction.value(opening: app)
        defaults.set(app.path(percentEncoded: false), forKey: SettingsKey.cdAutoOpenApp)
        appLog.info("Beim Einlegen einer Audio-CD: \(self.app.path(percentEncoded: false), privacy: .public) öffnen")
        refresh()
    }

    /// Stellt wieder her, was vor dem Einschalten galt; ohne Gemerktes die Vorgabe von macOS
    /// („Musik öffnen“).
    func disable() {
        store.value = restoreValue
        defaults.removeObject(forKey: SettingsKey.cdAutoOpenPrevious)
        defaults.removeObject(forKey: SettingsKey.cdAutoOpenApp)
        refresh()
        appLog.info("Beim Einlegen einer Audio-CD: wieder \(self.action.label, privacy: .public)")
    }

    /// Beim Start: Öffnet macOS noch die Kopie, die MacMiniDisc selbst eingetragen hat, und gibt es
    /// die nicht mehr (etwa der Build eines Branches, der im Papierkorb liegt), gilt diese Kopie.
    /// Eine andere Kopie, die es noch gibt, bleibt.
    func repairIfMissing() {
        guard case .openApp(let url) = action, !Self.samePath(url, app),
              let recorded = defaults.string(forKey: SettingsKey.cdAutoOpenApp),
              Self.samePath(url, URL(filePath: recorded)),
              !FileManager.default.fileExists(atPath: url.path(percentEncoded: false)) else { return }
        appLog.info("Beim Einlegen einer Audio-CD: \(url.path(percentEncoded: false), privacy: .public) fehlt, jetzt diese Kopie")
        store.value = CDInsertAction.value(opening: app)
        defaults.set(app.path(percentEncoded: false), forKey: SettingsKey.cdAutoOpenApp)
        refresh()
    }

    /// Der gemerkte Wert von vor dem Einschalten; `nil` heißt „war nicht gesetzt“. Zeigt er selbst
    /// auf MacMiniDisc, gilt er nicht.
    private var restoreValue: [String: Any]? {
        let saved = defaults.dictionary(forKey: SettingsKey.cdAutoOpenPrevious)?["value"] as? [String: Any]
        return opensMacMiniDisc(saved) ? nil : saved
    }

    private func opensMacMiniDisc(_ value: [String: Any]?) -> Bool {
        guard case .openApp(let url) = CDInsertAction(value) else { return false }
        return isMacMiniDisc(url)
    }

    /// Die App unter `url` ist MacMiniDisc: diese Kopie, die von MacMiniDisc eingetragene (auch wenn
    /// es sie nicht mehr gibt) oder eine App mit derselben Kennung.
    func isMacMiniDisc(_ url: URL) -> Bool {
        if Self.samePath(url, app) { return true }
        if let recorded = defaults.string(forKey: SettingsKey.cdAutoOpenApp), Self.samePath(url, URL(filePath: recorded)) {
            return true
        }
        guard let bundleIdentifier, let other = Bundle(url: url)?.bundleIdentifier else { return false }
        return other == bundleIdentifier
    }

    static func samePath(_ a: URL, _ b: URL) -> Bool {
        func path(_ url: URL) -> String {
            var path = url.standardizedFileURL.resolvingSymlinksInPath().path(percentEncoded: false)
            while path.count > 1 && path.hasSuffix("/") { path.removeLast() }
            return path
        }
        return path(a) == path(b)
    }
}
