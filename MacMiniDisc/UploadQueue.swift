import AudioPipeline
import Foundation
import NetMDKit
import Observation
import UniformTypeIdentifiers

/// Aufnahmemodus für neue Titel. SP kodiert das Gerät selbst, LP2 und LP4 kodiert die App mit
/// atracdenc nach ATRAC3, wie Web MiniDisc Pro.
enum RecordingMode: String, CaseIterable, Identifiable {
    case sp, lp2, lp4

    var id: Self { self }

    var label: String {
        switch self {
        case .sp: return "SP"
        case .lp2: return "LP2"
        case .lp4: return "LP4"
        }
    }

    var detail: String {
        switch self {
        case .sp: return String(localized: "Stereo in voller Qualität (ATRAC, kodiert vom Gerät)")
        case .lp2: return String(localized: "Doppelte Spielzeit (ATRAC3, 132 kbit/s, kodiert von atracdenc)")
        case .lp4: return String(localized: "Vierfache Spielzeit (ATRAC3, 66 kbit/s, Joint Stereo, kodiert von atracdenc)")
        }
    }

    /// Bitrate auf der Disc, kurz für das Dropdown der Symbolleiste.
    var bitrate: String {
        switch self {
        case .sp: return "292 kbit/s"
        case .lp2: return "132 kbit/s"
        case .lp4: return "66 kbit/s"
        }
    }

    /// Format der Daten auf dem Weg zum Gerät.
    var wireformat: Wireformat {
        switch self {
        case .sp: return .pcm
        case .lp2: return .lp2
        case .lp4: return .lp4
        }
    }

    /// Samples einer Sound Group auf der Disc (SP 512, LP2 1024, LP4 2048): Titel enden immer
    /// auf einer ganzen Sound Group, der Rest wird mit Stille aufgefüllt.
    var samplesPerSoundGroup: Int {
        Wireformat.samplesPerFrame * wireformat.framesPerSoundGroup
    }

    /// Encoder-Modus für LP2/LP4, `nil` bei SP.
    var lpMode: LPMode? {
        switch self {
        case .sp: return nil
        case .lp2: return .lp2
        case .lp4: return .lp4
        }
    }
}

/// Ein Titel in der Warteschlange.
struct UploadItem: Identifiable, Equatable {
    enum State: Equatable {
        case waiting
        /// Audio wird dekodiert (bei LP2/LP4 auch kodiert), Anteil 0…1.
        case preparing(Double)
        /// Anteil der übertragenen Daten, 0…1.
        case transferring(Double)
        /// Alle Daten sind beim Gerät; es schreibt den Titel.
        case finishing
        /// Auf der Disc als Titel `track` (ab 0).
        case done(track: Int)
        case failed(String)
        case cancelled
    }

    let id: UUID
    let url: URL
    var title: String
    /// Vollbreiter Titel (Japanisch), leer wenn keiner.
    var fullWidthTitle: String = ""
    /// Dauer laut Datei in Sekunden.
    var duration: TimeInterval
    var mode: RecordingMode = .sp
    var state: State = .waiting
    /// Zur Übertragung freigegeben: mit „Übertragen“ oder, wenn die Übertragung sofort
    /// startet, schon beim Hinzufügen.
    var isReleased = false
    /// Wie weit der Titel im Voraus aufbereitet ist, solange er wartet (0…1); `nil`, solange
    /// das nicht begonnen hat.
    var preparedFraction: Double?
    /// Album und Albuminterpret, für das Angleichen pro Album; `nil` ohne Album-Tag.
    var albumKey: String?
    /// Lautheitsmessung, beginnt beim Einreihen.
    var loudness: LoudnessState = .pending
    /// Die Anpassung, mit der der Titel übertragen wird oder wurde, sobald seine Übertragung
    /// begonnen hat.
    var appliedAdjustment: LoudnessAdjustment?
    /// Die Datei ist eine Kopie der App (z. B. ein Abschnitt aus einem eingelesenen Titel der
    /// Audio-CD) und wird gelöscht, sobald der Titel übertragen oder aus der Liste entfernt ist.
    /// Der eingelesene Titel selbst bleibt im Zwischenspeicher der CD.
    var isTemporaryCopy = false

    var isFinished: Bool {
        switch state {
        case .done, .failed, .cancelled: return true
        default: return false
        }
    }

    var isActive: Bool {
        switch state {
        case .preparing, .transferring, .finishing: return true
        default: return false
        }
    }

    /// Wartet auf „Übertragen“.
    var isHeld: Bool { state == .waiting && !isReleased }

    /// Der Name lässt sich noch ändern, bis die Übertragung des Titels beginnt.
    var canRename: Bool {
        switch state {
        case .waiting, .preparing: return true
        default: return false
        }
    }
}

/// Ob sich die wartenden Titel übertragen lassen („Übertragen“).
enum StartState: Equatable {
    case nothingWaiting
    case ready(count: Int, duration: TimeInterval)
    /// Die Titel passen zusammen mit den schon laufenden nicht auf die Disc.
    case doesNotFit(count: Int, duration: TimeInterval, message: String)
}

/// Upload-Warteschlange: Dateien einlesen, nacheinander in SP, LP2 oder LP4 übertragen,
/// Fortschritt je Titel, Abbrechen zwischen zwei Titeln.
///
/// Neue Titel warten, bis sie freigegeben werden („Übertragen“, oder gleich beim Hinzufügen,
/// wenn die Übertragung sofort starten soll). LP-Titel kodiert die Warteschlange schon im
/// Voraus, einen nach dem anderen; SP-Titel dekodiert sie erst kurz vor der Übertragung, das
/// geht schnell. Während ein Titel übertragen wird, wird der nächste aufbereitet. Während der
/// Übertragung geht der Mac nicht in den Ruhezustand.
@MainActor
@Observable
final class UploadQueue {
    private(set) var items: [UploadItem] = [] {
        didSet { updateRemainingMinutes() }
    }
    private(set) var isRunning = false {
        didSet { updateRemainingMinutes() }
    }
    /// Geschätzte Restzeit der laufenden Übertragung in ganzen Minuten, 0 heißt weniger als eine;
    /// `nil` ohne Übertragung.
    private(set) var remainingMinutes: Int?
    /// Das Tempo des Players. Es gilt auch für die nächste Übertragung weiter.
    @ObservationIgnored private var speed = TransferSpeed()
    /// Abbruch angefordert: Der laufende Titel wird noch fertig übertragen, danach keiner mehr.
    private(set) var isCancelling = false
    /// Modus für neu eingereihte Titel; die App merkt ihn sich.
    var mode: RecordingMode {
        didSet { defaults.set(mode.rawValue, forKey: SettingsKey.recordingMode) }
    }
    /// Lautstärke angleichen: aus, pro Titel oder pro Album; die App merkt es sich.
    var loudnessMode: LoudnessMode {
        didSet {
            defaults.set(loudnessMode.rawValue, forKey: SettingsKey.loudnessMode)
            if loudnessMode != oldValue { loudnessSettingsChanged() }
        }
    }
    /// Ziel-Lautheit in LUFS.
    var loudnessTarget: Double {
        didSet {
            defaults.set(loudnessTarget, forKey: SettingsKey.loudnessTarget)
            if loudnessTarget != oldValue { loudnessSettingsChanged() }
        }
    }
    /// Wo die Einstellungen liegen; Tests nehmen eigene.
    @ObservationIgnored private let defaults: UserDefaults

    /// Ein Titel ist fertig und steht auf der Disc: welcher Eintrag, als welcher Titel.
    @ObservationIgnored var onTrackUploaded: ((UUID, DiscTrack) -> Void)?
    /// Die Übertragung ist beendet, mit dem Fehler des Geräts, falls einer auftrat.
    @ObservationIgnored var onFinished: ((Error?) -> Void)?
    /// Titel, die seit dem letzten `takeRunSummary()` an der Reihe waren.
    @ObservationIgnored private var runItemIDs: [UUID] = []
    /// Angekündigte Titel, die noch eingelesen werden (Audio-CD) und dann gleich zur Übertragung
    /// freigegeben werden. Solange welche fehlen, wartet eine laufende Übertragung auf sie,
    /// statt zu enden.
    private(set) var incomingCount = 0
    /// Spielzeit der angekündigten Titel, die noch fehlen, und ihr Modus, für die Restzeit.
    @ObservationIgnored private var incomingSeconds: TimeInterval = 0
    @ObservationIgnored private var incomingMode = RecordingMode.sp
    /// Wer in `nextJobWaitingForIncoming` auf einen angekündigten Titel wartet.
    @ObservationIgnored private var incomingWaiters: [CheckedContinuation<Void, Never>] = []
    /// Alben, die gerade von einer Audio-CD eingelesen werden. Beim Angleichen „Pro Album“ steht
    /// ihre gemeinsame Anpassung erst fest, wenn alle Titel da sind; vorher im Voraus zu kodieren
    /// hieße, die ersten Titel mit jedem weiteren noch einmal zu kodieren.
    @ObservationIgnored private var arrivingAlbums: Set<String> = []

    @ObservationIgnored private var runner: Task<Void, Never>?
    @ObservationIgnored private var sleepActivity: NSObjectProtocol?
    /// Aufbereitung je Titel. Einmal begonnen, nutzen das Kodieren im Voraus und die
    /// Übertragung dieselbe.
    @ObservationIgnored private var preparations: [UUID: Task<URL, Error>] = [:]
    /// Der Titel, der gerade im Voraus aufbereitet wird.
    @ObservationIgnored private(set) var preparingAhead: Task<Void, Never>?
    /// Mit welcher Lautheitsanpassung die vorhandene Aufbereitung je Titel entsteht (`nil`: ohne).
    @ObservationIgnored private var preparedAdjustments: [UUID: LoudnessAdjustment?] = [:]
    /// Laufende Lautheitsmessungen.
    @ObservationIgnored private var measurements: [UUID: Task<Void, Never>] = [:]
    /// So viele Titel werden gleichzeitig gemessen.
    static let parallelMeasurements = 2
    /// Ordner für aufbereitete Daten, je Titel eine Datei.
    let workFolder: URL

    init(workFolder: URL = WorkFolders.upload, defaults: UserDefaults = .standard) {
        self.workFolder = workFolder
        self.defaults = defaults
        mode = RecordingMode(rawValue: defaults.string(forKey: SettingsKey.recordingMode) ?? "") ?? .sp
        loudnessMode = LoudnessMode(rawValue: defaults.string(forKey: SettingsKey.loudnessMode) ?? "") ?? .off
        let target = defaults.object(forKey: SettingsKey.loudnessTarget) as? Double ?? LoudnessAdjustment.defaultTarget
        loudnessTarget = min(max(target, LoudnessPlanner.targetRange.lowerBound), LoudnessPlanner.targetRange.upperBound)
    }

    #if DEBUG
    /// Testhilfe für Bildschirmfotos (SidebarDemo): Titel einsetzen, ohne sie zu lesen, zu messen
    /// oder zu übertragen. `running` zeigt sie als laufende Übertragung, `cancelling` als
    /// abgebrochene, deren laufender Titel noch fertig übertragen wird.
    func loadDemo(_ items: [UploadItem], running: Bool, cancelling: Bool = false) {
        self.items = items
        isRunning = running
        isCancelling = cancelling
        runItemIDs = running ? items.filter { $0.isReleased }.map(\.id) : []
    }

    /// Testhilfe für Unit-Tests: so tun, als liefe eine Übertragung, ohne Gerät. Die Tests
    /// spielen den Ablauf mit `nextJob`, `prepare` und `beginTransfer` selbst durch.
    func beginRunForTests() {
        isRunning = true
        isCancelling = false
    }
    #endif

    static let supportedTypes: [UTType] = [.audio]
    /// Im Dialog „Titel hinzufügen …“ wählbar: Audiodateien und Ordner.
    static let importableTypes: [UTType] = [.audio, .folder]

    var pendingItems: [UploadItem] { items.filter { !$0.isFinished } }
    /// Freigegeben und noch nicht an der Reihe.
    var hasReleasedWaitingItems: Bool { items.contains { $0.state == .waiting && $0.isReleased } }
    /// Warten auf „Übertragen“.
    var heldItems: [UploadItem] { items.filter(\.isHeld) }
    var hasFinishedItems: Bool { items.contains(where: \.isFinished) }
    var activeItem: UploadItem? { items.first(where: \.isActive) }
    /// Titel der laufenden Übertragung, die noch fehlen.
    var remainingCount: Int { items.count { !$0.isFinished && $0.isReleased } }

    /// Lassen sich die wartenden Titel übertragen? Geprüft wird der Platz für sie zusammen mit
    /// den Titeln, die gerade übertragen werden; `disc` ist der aktuelle Stand.
    func startState(disc: Disc?) -> StartState {
        let held = heldItems
        guard !held.isEmpty else { return .nothingWaiting }
        let duration = held.reduce(0) { $0 + $1.duration }
        if let disc, let problem = UploadSpace.check(disc: disc, tracks: pendingItems.map { ($0.duration, $0.mode.wireformat) }).message {
            return .doesNotFit(count: held.count, duration: duration, message: problem)
        }
        return .ready(count: held.count, duration: duration)
    }

    /// Titel der laufenden Übertragung: wie viele fertig sind und wie viele es insgesamt werden
    /// (ohne fehlgeschlagene und abgebrochene).
    var runCounts: (done: Int, total: Int) {
        var done = 0, total = 0
        for item in items {
            switch item.state {
            case .failed, .cancelled: continue
            case .waiting: if item.isReleased { total += 1 }
            case .done:
                if runItemIDs.contains(item.id) { done += 1; total += 1 }
            default:
                if runItemIDs.contains(item.id) { total += 1 }
            }
        }
        return (done, total)
    }

    /// Fortschritt der laufenden Übertragung über alle offenen und in ihr fertig gewordenen
    /// Titel, gewichtet nach Dauer. Titel aus früheren Übertragungen zählen nicht mit.
    var overallProgress: Double {
        let relevant = items.filter { item in
            switch item.state {
            case .failed, .cancelled: return false
            case .waiting: return item.isReleased
            default: return runItemIDs.contains(item.id)
            }
        }
        let total = relevant.reduce(0) { $0 + $1.duration }
        guard total > 0 else { return 0 }
        let done = relevant.reduce(0.0) { sum, item in
            switch item.state {
            case .done: return sum + item.duration
            case .transferring(let fraction): return sum + item.duration * fraction
            case .finishing: return sum + item.duration
            default: return sum
            }
        }
        return done / total
    }

    // MARK: - Restzeit

    /// Eine Audio-CD wird etwa fünfmal so schnell eingelesen, wie sie spielt.
    private static let cdReadingSpeed = 5.0

    /// Wie lange die laufende Übertragung noch dauert, mit den Titeln, die noch von der CD kommen.
    /// Titel, die auf „Übertragen“ warten, zählen nicht mit. Dekodieren und Kodieren laufen neben
    /// der Übertragung her und halten sie kaum auf.
    private var remainingSeconds: TimeInterval {
        var seconds = items.reduce(0.0) { sum, item in
            switch item.state {
            case .done, .failed, .cancelled:
                return sum
            case .waiting:
                return item.isReleased ? sum + speed.transferTime(item.duration, mode: item.mode) : sum
            case .preparing:
                return sum + speed.transferTime(item.duration, mode: item.mode)
            case .transferring(let fraction):
                return sum + speed.transferTime(item.duration * (1 - fraction), mode: item.mode)
            case .finishing:
                return sum + speed.transferTime(0, mode: item.mode)
            }
        }
        if incomingCount > 0 {
            seconds += speed.transferTime(incomingSeconds, mode: incomingMode, tracks: incomingCount)
            // In LP ist die Übertragung schneller als das Laufwerk; dann bestimmt das Einlesen.
            seconds = max(seconds, incomingSeconds / Self.cdReadingSpeed)
        }
        return seconds
    }

    private func updateRemainingMinutes() {
        let minutes = isRunning ? RemainingTime.minutes(remainingSeconds, shown: remainingMinutes) : nil
        if minutes != remainingMinutes { remainingMinutes = minutes }
    }

    /// Meldet, wie weit ein Titel beim Player ist; daraus ergibt sich das Tempo.
    func measureSpeed(_ id: UUID, fraction: Double, at date: Date = .now) {
        guard let item = items.first(where: { $0.id == id }) else { return }
        speed.observe(id, mode: item.mode, played: item.duration * fraction, at: date)
    }

    // MARK: - Einreihen

    /// Prüft die Dateien und liest Titel und Dauer. Aus Ordnern kommen alle Audiodateien
    /// darin, in der Reihenfolge des Albums. Liefert die neuen Einträge und eine Meldung je
    /// Datei, die sich nicht übertragen lässt.
    func makeItems(for urls: [URL]) async -> (items: [UploadItem], errors: [String]) {
        let template = TrackTitleTemplate.current
        let (files, errors) = await Self.readFiles(urls)
        return (files.map { makeItem($0.url, $0.metadata, template) }, errors)
    }

    /// Die Audiodateien unter `urls` mit ihren Metadaten: Dateien direkt, aus Ordnern alle
    /// Audiodateien darin in der Reihenfolge des Albums. Dazu eine Meldung je Datei, die sich
    /// nicht übertragen lässt. Auch für den Playlist-Composer.
    static func readFiles(_ urls: [URL]) async -> (files: [(url: URL, metadata: AudioMetadata)], errors: [String]) {
        var found: [(url: URL, metadata: AudioMetadata)] = []
        var errors: [String] = []
        for url in urls {
            if (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true,
               (try? url.resourceValues(forKeys: [.isPackageKey]))?.isPackage != true {
                let files = AudioFolder.audioFiles(in: url)
                guard !files.isEmpty else {
                    errors.append(String(localized: "Im Ordner „\(url.lastPathComponent)“ sind keine Audiodateien."))
                    continue
                }
                var entries: [(url: URL, metadata: AudioMetadata)] = []
                for file in files {
                    switch await readMetadata(file) {
                    case .success(let metadata): entries.append((file, metadata))
                    case .failure(let message): errors.append(message.text)
                    }
                }
                found += AudioFolder.albumOrder(entries, url: \.url, metadata: \.metadata)
                continue
            }
            let type = (try? url.resourceValues(forKeys: [.contentTypeKey]))?.contentType
                ?? UTType(filenameExtension: url.pathExtension)
            guard let type, supportedTypes.contains(where: { type.conforms(to: $0) }) else {
                errors.append(String(localized: "„\(url.lastPathComponent)“ ist keine Audiodatei."))
                continue
            }
            switch await readMetadata(url) {
            case .success(let metadata): found.append((url, metadata))
            case .failure(let message): errors.append(message.text)
            }
        }
        return (found, errors)
    }

    private struct Message: Error {
        let text: String
    }

    /// Metadaten einer Datei, die sich übertragen lässt: Sie hat Audiodaten und ist nicht
    /// kopiergeschützt.
    private static func readMetadata(_ url: URL) async -> Result<AudioMetadata, Message> {
        let name = url.lastPathComponent
        do {
            let metadata = try await AudioPipeline.metadata(of: url)
            if metadata.isProtected {
                return .failure(Message(text: String(localized:
                    "„\(name)“ ist kopiergeschützt (etwa aus Apple Music oder dem iTunes Store) und lässt sich nicht übertragen.")))
            }
            guard metadata.duration > 0 else {
                return .failure(Message(text: String(localized: "„\(name)“ enthält keine Audiodaten.")))
            }
            return .success(metadata)
        } catch {
            let reason = error.localizedDescription
            return .failure(Message(text: String(localized: "„\(name)“: \(reason)")))
        }
    }

    private func makeItem(_ url: URL, _ metadata: AudioMetadata, _ template: TrackTitleTemplate) -> UploadItem {
        makeItem(url: url, metadata: metadata, mode: mode, template: template)
    }

    /// Ein Eintrag mit fertigen Metadaten (Titel, Interpret, Album, Albuminterpret, Nummer), ohne
    /// die Datei zu lesen, z. B. für Titel einer Audio-CD. Der Name entsteht wie bei Dateien nach
    /// der Vorlage; „Pro Album“ fasst die Titel über Album und Albuminterpret zusammen.
    func makeItem(url: URL, metadata: AudioMetadata, mode: RecordingMode,
                  template: TrackTitleTemplate = .current, isTemporaryCopy: Bool = false) -> UploadItem {
        let titles = metadata.trackTitles(template)
        var item = UploadItem(id: UUID(), url: url, title: titles.title, fullWidthTitle: titles.fullWidthTitle,
                              duration: metadata.duration, mode: mode)
        item.albumKey = LoudnessPlanner.albumKey(album: metadata.album, albumArtist: metadata.albumArtist)
        item.isTemporaryCopy = isTemporaryCopy
        return item
    }

    /// Reiht Titel ein und beginnt, LP-Titel im Voraus zu kodieren. `release`: gleich zur
    /// Übertragung freigeben.
    func append(_ newItems: [UploadItem], release: Bool) {
        items.append(contentsOf: newItems.map { item in
            var item = item
            item.isReleased = release
            return item
        })
        startMeasurements()
        // Ein neuer Titel eines Albums ändert dessen gemeinsame Anpassung.
        refreshPreparations()
    }

    /// Gibt alle wartenden Titel zur Übertragung frei („Übertragen“). Läuft schon eine
    /// Übertragung, kommen sie dort hinten dran.
    func releaseWaiting() {
        for index in items.indices where items[index].isHeld {
            items[index].isReleased = true
        }
    }

    /// Gibt nur diese wartenden Titel frei, z. B. die eben von einer CD eingelesenen.
    func release(_ ids: Set<UUID>) {
        for index in items.indices where items[index].isHeld && ids.contains(items[index].id) {
            items[index].isReleased = true
        }
        wakeIncomingWaiters()
    }

    // MARK: - Angekündigte Titel (Audio-CD)

    /// Kündigt Titel an, die gerade eingelesen werden und gleich übertragen werden sollen; 0
    /// nimmt die Ankündigung zurück (Einlesen beendet oder abgebrochen). `seconds` ist ihre
    /// Spielzeit zusammen, für die Restzeit.
    func expectIncoming(_ count: Int, seconds: TimeInterval = 0, mode: RecordingMode = .sp) {
        incomingCount = max(0, count)
        incomingSeconds = seconds
        incomingMode = mode
        updateRemainingMinutes()
        wakeIncomingWaiters()
    }

    /// Ein eingelesener Titel kommt dazu: freigegeben, solange die Ankündigung gilt, sonst
    /// wartet er auf „Übertragen“. Liefert, ob er freigegeben ist.
    @discardableResult
    func appendIncoming(_ item: UploadItem) -> Bool {
        let release = incomingCount > 0 && !isCancelling
        if incomingCount > 0 {
            incomingCount -= 1
            incomingSeconds = max(0, incomingSeconds - item.duration)
        }
        append([item], release: release)
        wakeIncomingWaiters()
        return release
    }

    private func wakeIncomingWaiters() {
        let waiters = incomingWaiters
        incomingWaiters = []
        for waiter in waiters { waiter.resume() }
    }

    /// Wie `nextJob`, wartet aber auf angekündigte Titel, die noch eingelesen werden. So bleibt
    /// die Übertragung offen, bis der letzte Titel der CD da ist.
    func nextJobWaitingForIncoming() async -> UploadBatch.Job? {
        var waitingSince: Date?
        while true {
            if let job = nextJob() {
                if let waitingSince {
                    appLog.info("Übertragung: nach \(String(format: "%.1f", Date().timeIntervalSince(waitingSince)), privacy: .public) s Warten auf die CD weiter")
                }
                return job
            }
            guard !isCancelling, incomingCount > 0 else { return nil }
            if waitingSince == nil {
                waitingSince = Date()
                appLog.info("Übertragung: wartet auf \(self.incomingCount, privacy: .public) Titel von der CD")
            }
            await withCheckedContinuation { incomingWaiters.append($0) }
        }
    }

    /// Entfernt einen wartenden oder fertigen Eintrag.
    func remove(_ id: UUID) {
        guard let item = items.first(where: { $0.id == id }), !item.isActive else { return }
        items.removeAll { $0.id == id }
        discardPreparation(id)
        measurements.removeValue(forKey: id)?.cancel()
        removeTemporaryCopy(item)
        startMeasurements()
        refreshPreparations()
    }

    /// Löscht die Kopie eines Titels, die nur für die Übertragung angelegt wurde.
    private func removeTemporaryCopy(_ item: UploadItem) {
        guard item.isTemporaryCopy else { return }
        try? FileManager.default.removeItem(at: item.url)
    }

    /// Bricht alle Aufbereitungen ab und löscht die Daten, beim Start (Reste) und beim Beenden.
    func removeWorkFiles() {
        for task in preparations.values { task.cancel() }
        preparations = [:]
        preparedAdjustments = [:]
        for task in measurements.values { task.cancel() }
        measurements = [:]
        try? FileManager.default.removeItem(at: workFolder)
    }

    func clearFinished() {
        for item in items where item.isFinished { removeTemporaryCopy(item) }
        items.removeAll(where: \.isFinished)
        refreshPreparations()
    }

    /// Ändert den Namen eines Titels, solange seine Übertragung noch nicht begonnen hat.
    func rename(_ id: UUID, title: String, fullWidthTitle: String) {
        guard let index = items.firstIndex(where: { $0.id == id }), items[index].canRename else { return }
        items[index].title = title
        items[index].fullWidthTitle = fullWidthTitle
    }

    /// Verschiebt einen wartenden Titel vor einen anderen wartenden oder ans Ende (`nil`).
    func move(_ id: UUID, before target: UUID?) {
        guard id != target, let from = items.firstIndex(where: { $0.id == id }), items[from].state == .waiting else { return }
        if let target, items.first(where: { $0.id == target })?.state != .waiting { return }
        let item = items.remove(at: from)
        if let target, let to = items.firstIndex(where: { $0.id == target }) {
            items.insert(item, at: to)
        } else {
            items.append(item)
        }
    }

    /// Name, mit dem ein Titel gerade übertragen wird.
    private func currentTitles(_ id: UUID) -> (title: String, fullWidthTitle: String)? {
        items.first(where: { $0.id == id }).map { ($0.title, $0.fullWidthTitle) }
    }

    // MARK: - Aufbereiten

    /// Kodiert wartende LP-Titel nacheinander im Voraus, damit die Übertragung gleich
    /// beginnen kann. SP-Titel kommen erst kurz vor der Übertragung dran: Das Dekodieren geht
    /// schnell, und die Daten wären zehnmal so groß.
    func prepareAhead() {
        guard preparingAhead == nil,
              let item = items.first(where: {
                  $0.state == .waiting && $0.mode.lpMode != nil && preparations[$0.id] == nil
                      && adjustmentStatus(for: $0) != .waiting && !isStillArriving($0)
              })
        else { return }
        let task = preparation(for: item)
        let id = item.id
        preparingAhead = Task {
            let result = await task.result
            if let index = items.firstIndex(where: { $0.id == id }), items[index].state == .waiting {
                switch result {
                case .success:
                    items[index].preparedFraction = 1
                case .failure(let error) where !(error is CancellationError):
                    appLog.error("Im Voraus kodieren: \(error.localizedDescription, privacy: .public)")
                    items[index].state = .failed(error.localizedDescription)
                    discardPreparation(id)
                case .failure:
                    break
                }
            }
            preparingAhead = nil
            prepareAhead()
        }
    }

    /// Ein Album wird von der CD eingelesen (`key` wie `UploadItem.albumKey`; `nil`: ohne Album).
    func albumArriving(_ key: String?) {
        if let key { arrivingAlbums.insert(key) }
    }

    /// Alle Titel des Albums sind eingelesen (oder das Einlesen endete vorzeitig): Jetzt steht
    /// die gemeinsame Anpassung fest, das Kodieren im Voraus kann beginnen.
    func albumArrived(_ key: String?) {
        guard let key, arrivingAlbums.remove(key) != nil else { return }
        prepareAhead()
    }

    /// Gehört zu einem Album, das beim Angleichen „Pro Album“ noch eingelesen wird.
    private func isStillArriving(_ item: UploadItem) -> Bool {
        guard loudnessMode == .album, let key = item.albumKey else { return false }
        return arrivingAlbums.contains(key)
    }

    /// Die Aufbereitung eines Titels: Dekodieren, für LP2/LP4 auch Kodieren, in eine Datei im
    /// Arbeitsordner. Läuft in einer eigenen Task, damit sich nur das Aufbereiten abbrechen
    /// lässt, nicht die Sitzung mit dem Gerät.
    func preparation(for item: UploadItem) -> Task<URL, Error> {
        if let task = preparations[item.id] { return task }
        try? FileManager.default.createDirectory(at: workFolder, withIntermediateDirectories: true)
        let destination = preparedFile(for: item.id)
        let id = item.id
        let progress: @Sendable (Double) -> Void = { fraction in
            Task { @MainActor in self.updatePreparation(id, fraction) }
        }
        let adjustment = adjustmentStatus(for: item).adjustment
        let task = Task.detached(priority: .userInitiated) {
            let start = Date()
            let url: URL
            let report: AdjustmentReport?
            if let lpMode = item.mode.lpMode {
                let encoded = try await AudioPipeline.encodeForLP(item.url, mode: lpMode, to: destination,
                                                                  adjustment: adjustment, progress: progress)
                (url, report) = (encoded.url, encoded.report)
            } else {
                let decoded = try await AudioPipeline.decodeForSP(item.url, to: destination,
                                                                  adjustment: adjustment, progress: progress)
                (url, report) = (decoded.url, decoded.report)
            }
            appLog.info("Aufbereitet in \(item.mode.label, privacy: .public): \(String(format: "%.1f", Date().timeIntervalSince(start)), privacy: .public) s")
            if let report { Self.log(report, title: item.title) }
            return url
        }
        preparations[id] = task
        preparedAdjustments[id] = .some(adjustment)
        return task
    }

    /// Wohin die Aufbereitung eines Titels schreibt.
    func preparedFile(for id: UUID) -> URL {
        workFolder.appendingPathComponent(id.uuidString)
    }

    private func discardPreparation(_ id: UUID) {
        preparations.removeValue(forKey: id)?.cancel()
        preparedAdjustments.removeValue(forKey: id)
        try? FileManager.default.removeItem(at: preparedFile(for: id))
    }

    // MARK: - Lautheit

    /// Was beim Aufbereiten von `item` mit der Lautstärke geschieht.
    func adjustmentStatus(for item: UploadItem) -> AdjustmentStatus {
        LoudnessPlanner.status(for: item, in: items, mode: loudnessMode, target: loudnessTarget)
    }

    /// Titel, die noch gemessen werden oder darauf warten.
    var measuringCount: Int { items.count { !$0.loudness.isDone } }

    /// Misst wartende Titel im Hintergrund, höchstens `parallelMeasurements` gleichzeitig.
    func startMeasurements() {
        for item in items where item.loudness == .pending {
            guard measurements.count < Self.parallelMeasurements else { return }
            startMeasurement(item.id)
        }
    }

    private func startMeasurement(_ id: UUID) {
        guard measurements[id] == nil, let index = items.firstIndex(where: { $0.id == id }),
              items[index].loudness == .pending else { return }
        items[index].loudness = .measuring
        let url = items[index].url
        measurements[id] = Task {
            let result: LoudnessState
            do {
                let measurement = try await AudioPipeline.measureLoudness(url)
                result = .measured(measurement)
                let loudness = measurement.integratedLoudness.map { String(format: "%.1f LUFS", $0) } ?? "Stille"
                appLog.info("Lautheit gemessen: \(loudness, privacy: .public), True Peak \(String(format: "%.1f", measurement.truePeakDB), privacy: .public) dBTP")
            } catch is CancellationError {
                return
            } catch {
                appLog.error("Lautheit nicht messbar: \(error.localizedDescription, privacy: .public)")
                result = .failed(error.localizedDescription)
            }
            measurements[id] = nil
            if let index = items.firstIndex(where: { $0.id == id }) {
                items[index].loudness = result
            }
            startMeasurements()
            refreshPreparations()
        }
    }

    /// Wartet, bis alle Messungen da sind, die `id` braucht; startet sie notfalls sofort.
    private func waitForMeasurements(of id: UUID) async throws {
        while true {
            guard let item = items.first(where: { $0.id == id }) else { throw CancellationError() }
            let missing = LoudnessPlanner.dependencies(of: item, in: items, mode: loudnessMode)
                .compactMap { dependency in items.first { $0.id == dependency && !$0.loudness.isDone } }
            guard let next = missing.first else { return }
            if isCancelling || Task.isCancelled { throw CancellationError() }
            startMeasurement(next.id)
            guard let task = measurements[next.id] else {
                // Sollte nicht vorkommen; dann lieber unverändert übertragen als hängen bleiben.
                if let index = items.firstIndex(where: { $0.id == next.id }) {
                    items[index].loudness = .failed(String(localized: "Messung ließ sich nicht starten"))
                }
                continue
            }
            await task.value
        }
    }

    /// Modus oder Ziel geändert.
    private func loudnessSettingsChanged() {
        appLog.info("Lautstärke angleichen: \(self.loudnessMode.label, privacy: .public), Ziel \(self.loudnessTarget, privacy: .public) LUFS")
        refreshPreparations()
    }

    /// Verwirft Aufbereitungen wartender Titel, deren Lautheitsanpassung nicht mehr stimmt, und
    /// bereitet sie neu auf.
    private func refreshPreparations() {
        for item in items where item.state == .waiting {
            guard let prepared = preparedAdjustments[item.id] else { continue }
            let status = adjustmentStatus(for: item)
            if status == .waiting || prepared != status.adjustment {
                discardPreparation(item.id)
                if let index = items.firstIndex(where: { $0.id == item.id }) { items[index].preparedFraction = nil }
            }
        }
        prepareAhead()
    }

    nonisolated private static func log(_ report: AdjustmentReport, title: String) {
        let adjustment = report.adjustment
        let result = report.result.integratedLoudness.map { String(format: "%.1f LUFS", $0) } ?? "Stille"
        appLog.info("""
            Lautheit angepasst: \(String(format: "%+.1f", adjustment.gain), privacy: .public) dB, \
            Begrenzer \(adjustment.ceiling == nil ? "aus" : String(format: "bis %.1f dB", report.limiterReduction), privacy: .public), \
            Ergebnis \(result, privacy: .public), True Peak \(String(format: "%.1f", report.result.truePeakDB), privacy: .public) dBTP
            """)
    }

    // MARK: - Übertragen

    /// Überträgt alle freigegebenen Titel, auch die, die währenddessen freigegeben werden.
    /// `disc` ist der aktuelle Inhalt der Disc.
    func start(session: NetMDSession, disc: Disc) {
        guard !isRunning, hasReleasedWaitingItems else { return }
        appLog.info("Übertragung startet: \(self.items.count { $0.state == .waiting && $0.isReleased }, privacy: .public) Titel")
        isRunning = true
        isCancelling = false
        sleepActivity = ProcessInfo.processInfo.beginActivity(
            options: [.userInitiated, .idleSystemSleepDisabled],
            reason: "Titel werden auf die MiniDisc übertragen"
        )

        runner = Task {
            var failure: Error?
            do {
                _ = try await session.perform { interface in
                    try await UploadBatch.run(on: interface, disc: disc) {
                        await self.nextJobWaitingForIncoming()
                    } nextIfReady: {
                        await self.nextJob()
                    } prepare: { job in
                        try await self.prepare(job)
                    } events: { event in
                        Task { @MainActor in self.handle(event) }
                    } currentTitles: { job in
                        await self.currentTitles(job.id) ?? (job.title, job.fullWidthTitle)
                    } shouldTransfer: { job in
                        await self.beginTransfer(job.id)
                    }
                }
            } catch {
                failure = error
            }
            finish(error: failure)
        }
    }

    /// Bricht nach dem laufenden Titel ab: Ein Titel, der gerade übertragen wird, läuft zu Ende,
    /// denn das Gerät erwartet alle angekündigten Daten. Kein weiterer Titel wird mehr übertragen,
    /// auch keiner, der schon fertig aufbereitet ist; seine Daten werden verworfen. Wird nur
    /// aufbereitet, endet die Übertragung sofort. Titel, die auf „Übertragen“ warten, bleiben in
    /// der Warteschlange.
    func cancel() {
        // Titel, die noch von der CD kommen, warten danach auf „Übertragen“.
        expectIncoming(0)
        for index in items.indices where items[index].state == .waiting && items[index].isReleased {
            items[index].state = .cancelled
            discardPreparation(items[index].id)
        }
        guard isRunning else { return }
        appLog.info("Übertragung abbrechen angefordert\(self.isTransferringTrack ? ", der laufende Titel wird noch fertig übertragen" : "", privacy: .public)")
        isCancelling = true
        // Titel, die aufbereitet werden oder schon fertig aufbereitet auf ihre Übertragung warten.
        // `beginTransfer` lässt sie danach nicht mehr durch.
        for index in items.indices {
            guard case .preparing = items[index].state else { continue }
            items[index].state = .cancelled
            discardPreparation(items[index].id)
        }
    }

    /// Ein Titel wird gerade übertragen oder vom Gerät geschrieben.
    var isTransferringTrack: Bool {
        items.contains { item in
            switch item.state {
            case .transferring, .finishing: return true
            default: return false
            }
        }
    }

    /// Direkt bevor die Übertragung eines Titels beginnt: `false`, wenn inzwischen abgebrochen
    /// wurde. Sonst gilt der Titel ab jetzt als „wird übertragen“, ein Abbruch lässt ihn zu Ende
    /// laufen. Prüfen und Umstellen geschehen zusammen auf dem Main Actor, ein Klick auf
    /// „Abbrechen“ kann nicht dazwischenkommen.
    func beginTransfer(_ id: UUID) -> Bool {
        guard !isCancelling, let index = items.firstIndex(where: { $0.id == id }),
              case .preparing = items[index].state else { return false }
        items[index].state = .transferring(0)
        return true
    }

    /// Der nächste freigegebene Titel in der Reihenfolge der Warteschlange.
    func nextJob() -> UploadBatch.Job? {
        guard !isCancelling, let index = items.firstIndex(where: { $0.state == .waiting && $0.isReleased }) else { return nil }
        items[index].state = .preparing(items[index].preparedFraction ?? 0)
        let item = items[index]
        runItemIDs.append(item.id)
        return UploadBatch.Job(id: item.id, title: item.title, fullWidthTitle: item.fullWidthTitle, format: item.mode.wireformat)
    }

    /// Die Daten eines Titels für die Übertragung. Ist er schon im Voraus aufbereitet, sofort;
    /// läuft das noch, wartet es darauf.
    func prepare(_ job: UploadBatch.Job) async throws -> Data {
        guard items.contains(where: { $0.id == job.id }) else { throw CancellationError() }
        try await waitForMeasurements(of: job.id)
        guard let item = items.first(where: { $0.id == job.id }) else { throw CancellationError() }
        let adjustment = adjustmentStatus(for: item).adjustment
        if let prepared = preparedAdjustments[item.id], prepared != adjustment {
            appLog.info("Aufbereitung mit anderer Lautheitsanpassung verworfen")
            discardPreparation(item.id)
        }
        if let index = items.firstIndex(where: { $0.id == job.id }) {
            items[index].appliedAdjustment = adjustment ?? (loudnessMode == .off ? nil : LoudnessAdjustment(gain: 0))
        }
        let task = preparation(for: item)
        if isCancelling { task.cancel() }
        let url = try await withTaskCancellationHandler {
            try await task.value
        } onCancel: {
            task.cancel()
        }
        return try Data(contentsOf: url, options: .alwaysMapped)
    }

    private func updatePreparation(_ id: UUID, _ fraction: Double) {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return }
        switch items[index].state {
        case .preparing: items[index].state = .preparing(fraction)
        case .waiting: items[index].preparedFraction = min(fraction, 0.999)
        default: break
        }
    }

    private func handle(_ event: UploadBatch.Event) {
        func update(_ id: UUID, _ change: (inout UploadItem) -> Void) {
            guard let index = items.firstIndex(where: { $0.id == id }) else { return }
            change(&items[index])
        }
        switch event {
        case .preparing(let id):
            update(id) { item in
                // Schon abgebrochen: Die Meldung kommt verspätet und ändert daran nichts.
                if item.isFinished { return }
                if case .preparing = item.state { return }
                item.state = .preparing(0)
            }
        case .transferring(let id, let fraction):
            measureSpeed(id, fraction: fraction)
            update(id) { item in
                switch item.state {
                case .preparing:
                    item.state = .transferring(fraction)
                case .transferring(let old) where fraction - old >= 0.002 || fraction < old:
                    item.state = .transferring(fraction)
                default:
                    break
                }
            }
        case .finishing(let id):
            update(id) { if !$0.isFinished { $0.state = .finishing } }
        case .done(let id, let track):
            appLog.info("Übertragen: Titel \(track.index + 1, privacy: .public) „\(track.title, privacy: .public)“")
            update(id) { $0.state = .done(track: track.index) }
            discardPreparation(id)
            if let item = items.first(where: { $0.id == id }) { removeTemporaryCopy(item) }
            onTrackUploaded?(id, track)
        case .failed(let id, let message):
            appLog.error("Nicht übertragen: \(message, privacy: .public)")
            update(id) { $0.state = .failed(message) }
            discardPreparation(id)
        case .cancelled(let id):
            appLog.info("Titel wegen Abbruch nicht übertragen")
            update(id) { $0.state = .cancelled }
            discardPreparation(id)
        }
    }

    private func finish(error: Error?) {
        appLog.info("Übertragung beendet\(error.map { ": \($0)" } ?? "", privacy: .public)")
        if let error {
            expectIncoming(0)
            let message = error.localizedDescription
            for index in items.indices {
                if items[index].isActive {
                    items[index].state = .failed(message)
                    discardPreparation(items[index].id)
                } else if items[index].state == .waiting && items[index].isReleased {
                    items[index].state = .cancelled
                    discardPreparation(items[index].id)
                }
            }
        }
        if isCancelling {
            for index in items.indices where items[index].state == .waiting && items[index].isReleased {
                items[index].state = .cancelled
                discardPreparation(items[index].id)
            }
        }
        isRunning = false
        isCancelling = false
        runner = nil
        if let sleepActivity {
            ProcessInfo.processInfo.endActivity(sleepActivity)
            self.sleepActivity = nil
        }
        onFinished?(error)
    }

    /// Ergebnis der Titel, die seit dem letzten Aufruf an der Reihe waren, für eine Mitteilung.
    struct RunSummary: Equatable {
        var done: [String] = []
        var failed: [String] = []
        var cancelled = 0
    }

    func takeRunSummary() -> RunSummary {
        var summary = RunSummary()
        for id in runItemIDs {
            guard let item = items.first(where: { $0.id == id }) else { continue }
            switch item.state {
            case .done: summary.done.append(item.title)
            case .failed: summary.failed.append(item.title)
            case .cancelled: summary.cancelled += 1
            default: break
            }
        }
        runItemIDs = []
        return summary
    }
}
