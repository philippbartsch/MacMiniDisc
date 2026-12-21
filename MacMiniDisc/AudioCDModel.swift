import AppKit
import AudioCD
import Foundation
import Observation

/// Die Audio-CD im Laufwerk des Mac: Inhaltsverzeichnis, Namen, Auswahl und das Einlesen.
///
/// Eine eingelegte CD wird nur angezeigt (Seitenleiste „Im CD-Laufwerk“ und CD-Seite); in die
/// Warteschlange kommt sie erst mit „In die Warteschlange“ oder „Einlesen und übertragen“. Die
/// App wirft sie nie von selbst aus, außer mit der Einstellung „Nach dem Einlesen auswerfen“.
///
/// Eingelesene Titel bleiben im Zwischenspeicher (`CDTrackCache`), solange die CD im Laufwerk
/// liegt: Wer sie noch einmal einreiht, auch in einem anderen Modus, wartet nicht noch einmal auf
/// das Laufwerk.
@MainActor
@Observable
final class AudioCDModel {
    /// Ein Titel der CD auf der CD-Seite.
    struct Track: Identifiable, Equatable {
        let number: Int
        var id: Int { number }
        var title: String
        /// Interpret des Titels, falls er vom Albuminterpreten abweicht (Sampler); sonst leer.
        var artist: String = ""
        /// Länge in Sektoren (1/75 s).
        let sectors: Int
        let hasPreEmphasis: Bool
        /// In der Auswahl zum Einlesen; anfangs alle.
        var isSelected = true
        var progress: Progress = .idle

        var duration: TimeInterval { Double(sectors) / Double(cdSectorsPerSecond) }
    }

    /// Stand des Einlesens eines Titels.
    enum Progress: Equatable {
        case idle
        /// Gewählt, kommt noch dran.
        case waiting
        /// Wird gelesen, Anteil 0…1.
        case reading(Double)
        /// Eingelesen: Die Datei liegt im Zwischenspeicher.
        case done
        case failed(String)
    }

    enum Phase: Equatable {
        /// Inhaltsverzeichnis und Dateien werden gelesen.
        case reading
        case ready
        case failed(String)
        /// macOS lässt die App nicht auf Wechselmedien zugreifen.
        case accessDenied
    }

    /// Die eingelegte Audio-CD; `nil` ohne CD.
    private(set) var volume: CDVolume?
    private(set) var phase: Phase = .reading
    private(set) var content: CDVolumeContent?
    var album = ""
    var artist = ""
    var tracks: [Track] = []
    /// Woher die Namen stammen; `.manual`, sobald etwas von Hand geändert ist.
    private(set) var namesSource: CDNames.Source?
    /// Namen werden noch gesucht (CD-Text, MusicBrainz).
    private(set) var isLookingUpNames = false
    /// Ausgaben der CD bei MusicBrainz; mehrere zur Auswahl auf der CD-Seite.
    private(set) var releases: [MusicBrainzRelease] = []
    /// Die Ausgabe, deren Namen gelten.
    private(set) var selectedReleaseID: String?
    /// Warum MusicBrainz nichts geliefert hat (nicht erreichbar, überlastet); `nil` sonst.
    private(set) var lookupProblem: String?
    /// Cover der gewählten Ausgabe aus dem Cover Art Archive; `nil` ohne Cover oder solange es lädt.
    private(set) var cover: NSImage?
    /// Dasselbe Cover in 1200 Pixeln für die vergrößerte Ansicht; lädt erst, wenn sie aufgeht.
    private(set) var largeCover: NSImage?
    /// Das Cover der gewählten Ausgabe lädt gerade aus dem Cover Art Archive.
    private(set) var isLoadingCover = false

    /// Ob ein Cover von MusicBrainz unterwegs sein kann: Die Suche nach den Ausgaben läuft noch
    /// (das Cover kommt mit ihnen), oder das Bild selbst lädt. Die CD-Seite zeigt dann eine
    /// Ladeanimation im Cover.
    var isFetchingCover: Bool {
        isLoadingCover || (isLookingUpNames && cover == nil && AppSettings.cdLookUpMusicBrainz)
    }
    /// Spielt die CD über den Mac ab (Mini-Player, wenn er die CD zeigt).
    let player = CDPlayer()
    private(set) var isImporting = false
    private(set) var isEjecting = false
    /// Titel, die das laufende Einlesen von der CD liest; die aus dem Zwischenspeicher zählen nicht.
    private(set) var readingNumbers: [Int] = []
    /// Wofür das laufende Einlesen ist: für die Warteschlange oder zum Sichern für den
    /// Playlist-Composer.
    private(set) var importPurpose = ImportPurpose.queue

    enum ImportPurpose {
        case queue
        case composer
    }

    /// Eingelesene Titel dieser CD.
    @ObservationIgnored private(set) var cache: CDTrackCache
    /// Ordner für eingelesene Titel und die Abschnitte für die Warteschlange.
    @ObservationIgnored let workFolder: URL

    /// Eine Audio-CD ist eingelegt (oder die Testhilfe zeigt eine).
    var isPresent: Bool { volume != nil }
    /// Die CD lässt sich abspielen: gelesen, mit Titeln, und es wird gerade nichts eingelesen.
    var canPlay: Bool { isPresent && phase == .ready && player.hasTracks && !isImporting && !isEjecting }
    var selectedTracks: [Track] { tracks.filter(\.isSelected) }
    var selectedDuration: TimeInterval { selectedTracks.reduce(0) { $0 + $1.duration } }
    var totalDuration: TimeInterval { tracks.reduce(0) { $0 + $1.duration } }
    /// Laufender Titel beim Einlesen: Nummer unter den Titeln, die von der CD gelesen werden
    /// (ab 1), Anzahl, Anteil.
    var importStatus: (current: Int, total: Int, fraction: Double)? {
        guard isImporting else { return nil }
        let chosen = tracks.filter { readingNumbers.contains($0.number) }
        guard let index = chosen.firstIndex(where: { if case .reading = $0.progress { true } else { false } }) else {
            return nil
        }
        guard case .reading(let fraction) = chosen[index].progress else { return nil }
        return (index + 1, chosen.count, fraction)
    }

    /// Eine CD ist erschienen (zum Anzeigen der CD-Seite).
    @ObservationIgnored var onInserted: (() -> Void)?
    /// Das Inhaltsverzeichnis einer CD ist gelesen, oder die CD ist fort: Der Playlist-Composer
    /// sichert dann Titel, die ihm noch fehlen.
    @ObservationIgnored var onContentChanged: (() -> Void)?
    @ObservationIgnored private var monitor: CDMonitor?
    @ObservationIgnored private var readTask: Task<Void, Never>?
    @ObservationIgnored private var importTask: Task<Void, Never>?
    /// Antworten von MusicBrainz je Disc-ID in „Application Support/MacMiniDisc/CD-Infos“.
    @ObservationIgnored private lazy var musicBrainz = MusicBrainzClient(cacheFolder: Self.cacheFolder)
    /// Cover je Ausgabe, im selben Ordner.
    @ObservationIgnored private lazy var coverArt = CoverArtClient(cacheFolder: Self.cacheFolder)
    /// Die Ausgabe, deren Cover `cover` zeigt oder gerade lädt.
    @ObservationIgnored private var coverReleaseID: String?
    @ObservationIgnored private var coverTask: Task<Void, Never>?
    /// Die Ausgabe, deren großes Cover `largeCover` zeigt oder gerade lädt.
    @ObservationIgnored private var largeCoverReleaseID: String?

    static var cacheFolder: URL? {
        #if DEBUG
        // Testhilfe: Mit `-temporaryFolder` schreibt eine zweite Instanz nicht in die Antworten
        // und Cover der laufenden App.
        if let path = UserDefaults.standard.string(forKey: "temporaryFolder"), !path.isEmpty {
            return WorkFolders.base.appending(path: "MacMiniDisc-CD-Infos", directoryHint: .isDirectory)
        }
        #endif
        return FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
            .appending(path: "MacMiniDisc/CD-Infos", directoryHint: .isDirectory)
    }

    /// Ordner für eingelesene Titel; wird beim Start und Beenden geleert.
    static let workFolder = WorkFolders.cd

    static func removeWorkFiles() {
        try? FileManager.default.removeItem(at: workFolder)
    }

    /// `workFolder`: eigener Ordner für Tests.
    init(workFolder: URL = AudioCDModel.workFolder) {
        self.workFolder = workFolder
        cache = CDTrackCache(root: workFolder)
    }

    /// Nummern der eingelesenen Titel, deren Datei noch im Zwischenspeicher liegt.
    var cachedNumbers: [Int] {
        cache.numbers.filter { cache.track($0) != nil }
    }

    /// Ordner der eingelesenen Titel dieser CD.
    var cacheFolder: URL { cache.folder }

    /// „Zwischenspeicher leeren“: Die eingelesenen Titel sind gelöscht und gelten auf der CD-Seite
    /// nicht mehr als eingelesen. Wer sie wieder einreiht, wartet wieder auf das Laufwerk.
    func clearCache() {
        guard !isImporting else { return }
        cache.clear()
        for index in tracks.indices where tracks[index].progress == .done {
            tracks[index].progress = .idle
        }
    }

    func start() {
        guard monitor == nil else { return }
        #if DEBUG
        if let scenario = CDDemo.scenario {
            loadDemo(scenario)
            return
        }
        #endif
        let monitor = CDMonitor { [weak self] volumes in
            Task { @MainActor in self?.volumesChanged(volumes) }
        }
        self.monitor = monitor
        monitor.start()
    }

    private func volumesChanged(_ volumes: [CDVolume]) {
        let next = volumes.first { $0 == volume } ?? volumes.first
        guard next != volume else { return }
        replaceVolume(next)
        guard let next else {
            appLog.info("Audio-CD entnommen")
            phase = .reading
            return
        }
        appLog.info("Audio-CD eingelegt: \(next.name, privacy: .public) (\(next.bsdName, privacy: .public))")
        read(next)
        onInserted?()
    }

    /// Eine andere CD liegt im Laufwerk, oder keine mehr: Alles von der vorigen ist vergessen,
    /// auch ihre eingelesenen Titel.
    private func replaceVolume(_ next: CDVolume?) {
        readTask?.cancel()
        importTask?.cancel()
        player.load([:])
        volume = next
        content = nil
        tracks = []
        album = ""
        artist = ""
        namesSource = nil
        isLookingUpNames = false
        releases = []
        selectedReleaseID = nil
        lookupProblem = nil
        coverTask?.cancel()
        coverReleaseID = nil
        cover = nil
        isLoadingCover = false
        largeCoverReleaseID = nil
        largeCover = nil
        isEjecting = false
        onContentChanged?()
        if !cache.numbers.isEmpty {
            appLog.info("Audio-CD: Zwischenspeicher mit \(self.cache.numbers.count, privacy: .public) Titeln gelöscht")
        }
        cache.clear()
    }

    /// Inhaltsverzeichnis und Dateien sind gelesen. Titel aus dem Zwischenspeicher gelten als
    /// eingelesen.
    private func take(_ content: CDVolumeContent) {
        self.content = content
        tracks = content.toc.audioTracks.map { track in
            Track(number: track.number, title: "", sectors: content.toc.sectors(of: track),
                  hasPreEmphasis: track.hasPreEmphasis,
                  progress: cache.track(track.number) == nil ? .idle : .done)
        }
        player.load(content.files)
        phase = .ready
        onContentChanged?()
    }

    #if DEBUG
    /// Testhilfe für Unit-Tests: eine CD einlegen (`nil`: entnehmen), ohne Laufwerk; `content`
    /// gilt als gelesen.
    func insertForTests(_ volume: CDVolume?, content: CDVolumeContent?) {
        replaceVolume(volume)
        if let content { take(content) }
    }
    #endif

    /// Liest Inhaltsverzeichnis und Dateiliste, danach die Namen.
    private func read(_ volume: CDVolume) {
        phase = .reading
        isLookingUpNames = true
        readTask = Task {
            let result = await Task.detached(priority: .userInitiated) {
                Result { try CDVolumeContent.read(volume) }
            }.value
            guard !Task.isCancelled, self.volume == volume else { return }
            switch result {
            case .success(let content):
                take(content)
                appLog.info("Audio-CD: \(content.toc.audioTracks.count, privacy: .public) Titel, \(formatDuration(content.toc.audioDuration), privacy: .public)")
                apply(content.names)
                await lookUpNames(volume, content: content)
            case .failure(CDTOCError.accessDenied):
                appLog.error("Audio-CD: macOS erlaubt keinen Zugriff auf Wechselmedien")
                phase = .accessDenied
            case .failure(let error):
                appLog.error("Audio-CD lässt sich nicht lesen: \(error.localizedDescription, privacy: .public)")
                phase = .failed(error.localizedDescription)
            }
            guard self.volume == volume else { return }
            isLookingUpNames = false
        }
    }

    /// Sucht bessere Namen als die Dateinamen: zuerst den CD-Text vom Laufwerk, dann MusicBrainz.
    /// MusicBrainz fragt die App auch bei CD-Text mit allen Titelnamen, des Covers wegen; die Namen
    /// aus dem CD-Text gelten trotzdem zuerst.
    private func lookUpNames(_ volume: CDVolume, content: CDVolumeContent) async {
        #if DEBUG
        if CDDemo.isOn { return }
        #endif
        let text = await Task.detached(priority: .userInitiated) { CDText.read(bsdName: volume.bsdName) }.value
        guard !Task.isCancelled, self.volume == volume else { return }
        if let text {
            appLog.info("Audio-CD: CD-Text mit \(text.titles.count, privacy: .public) Namen")
            apply(text.names.filled(from: content.names))
        }
        guard AppSettings.cdLookUpMusicBrainz, let disc = MusicBrainzDisc(toc: content.toc) else { return }
        do {
            let found = try await musicBrainz.releases(for: disc, contact: AppSettings.musicBrainzContact)
            guard !Task.isCancelled, self.volume == volume else { return }
            appLog.info("Audio-CD: MusicBrainz \(disc.id, privacy: .public): \(found.count, privacy: .public) Ausgaben")
            takeReleases(found, fileNames: content.names, cdText: text?.names)
        } catch {
            guard self.volume == volume else { return }
            appLog.error("Audio-CD: MusicBrainz: \(error.localizedDescription, privacy: .public)")
            lookupProblem = error.localizedDescription
        }
    }

    /// Mindestens ein Titel ist mit Pre-Emphasis gemastert.
    var hasPreEmphasis: Bool { tracks.contains(where: \.hasPreEmphasis) }

    /// Übernimmt die Ausgaben von MusicBrainz; die Namen der ersten gelten, Lücken füllen die
    /// Dateinamen. CD-Text ohne Titelnamen (nur Album) gilt weiter, MusicBrainz füllt die Titel.
    func takeReleases(_ found: [MusicBrainzRelease], fileNames: CDNames, cdText: CDNames?) {
        releases = found
        guard let first = found.first else { return }
        selectedReleaseID = first.id
        let names = first.names.filled(from: fileNames)
        apply(cdText.map { $0.filled(from: names) } ?? names)
        loadCover()
    }

    /// Nimmt die Namen einer anderen Ausgabe von MusicBrainz, auch über von Hand Geändertes.
    func chooseRelease(_ id: String) {
        guard let release = releases.first(where: { $0.id == id }) else { return }
        selectedReleaseID = id
        apply(content.map { release.names.filled(from: $0.names) } ?? release.names, force: true)
        loadCover()
    }

    // MARK: - Cover

    /// Die Ausgabe, deren Cover die CD-Seite zeigt: die gewählte, hat sie keins, die erste mit Cover.
    /// Ausgaben derselben CD haben fast immer dasselbe Bild.
    static func coverRelease(in releases: [MusicBrainzRelease], selected: String?) -> MusicBrainzRelease? {
        if let chosen = releases.first(where: { $0.id == selected }), chosen.hasFrontCover { return chosen }
        return releases.first(where: \.hasFrontCover)
    }

    /// Lädt das Cover zur gewählten Ausgabe, wenn das ein anderes ist als das gezeigte. Das bisherige
    /// bleibt stehen, bis das neue da ist; ohne Cover oder bei einem Fehler zeigt die Seite keins.
    private func loadCover() {
        let release = Self.coverRelease(in: releases, selected: selectedReleaseID)
        guard release?.id != coverReleaseID else { return }
        coverTask?.cancel()
        coverReleaseID = release?.id
        largeCoverReleaseID = nil
        largeCover = nil
        guard let release else {
            cover = nil
            isLoadingCover = false
            return
        }
        let volume = volume
        isLoadingCover = true
        coverTask = Task {
            let image: NSImage?
            do {
                image = try await coverArt.frontCover(release: release.id, contact: AppSettings.musicBrainzContact)
                    .flatMap(NSImage.init(data:))
            } catch {
                guard !Task.isCancelled else { return }
                appLog.error("Audio-CD: Cover \(release.id, privacy: .public): \(error.localizedDescription, privacy: .public)")
                image = nil
            }
            guard !Task.isCancelled, self.volume == volume, coverReleaseID == release.id else { return }
            cover = image
            isLoadingCover = false
            // Nach einem Fehler versucht es die nächste Wahl einer Ausgabe oder „Erneut suchen“ noch einmal.
            if image == nil { coverReleaseID = nil }
        }
    }

    /// Lädt das Cover in 1200 Pixeln für die vergrößerte Ansicht, einmal je Ausgabe. Bis es da ist,
    /// zeigt sie das kleine; hat das Archiv keins oder klappt es nicht, bleibt es dabei.
    func loadLargeCover() async {
        guard cover != nil, let release = coverReleaseID, largeCoverReleaseID != release else { return }
        largeCoverReleaseID = release
        let volume = volume
        let image: NSImage?
        do {
            image = try await coverArt.frontCover(release: release, size: .large, contact: AppSettings.musicBrainzContact)
                .flatMap(NSImage.init(data:))
        } catch {
            appLog.error("Audio-CD: großes Cover \(release, privacy: .public): \(error.localizedDescription, privacy: .public)")
            image = nil
        }
        guard self.volume == volume, coverReleaseID == release, largeCoverReleaseID == release else { return }
        largeCover = image
        // Nach einem Fehler versucht es das nächste Vergrößern noch einmal.
        if image == nil { largeCoverReleaseID = nil }
    }

    /// Sucht bei MusicBrainz noch einmal, etwa nach einem Netzfehler.
    func retryLookup() {
        guard let volume, let content, !isLookingUpNames else { return }
        lookupProblem = nil
        isLookingUpNames = true
        readTask = Task {
            await lookUpNames(volume, content: content)
            if self.volume == volume { isLookingUpNames = false }
        }
    }

    /// Liest die CD noch einmal, etwa nachdem der Zugriff erlaubt wurde.
    func reread() {
        guard let volume, !isImporting else { return }
        readTask?.cancel()
        read(volume)
    }

    // MARK: - Namen

    /// Übernimmt Namen einer Quelle, wenn sie mindestens so viel gilt wie die bisherige (CD-Text vor
    /// MusicBrainz vor den Dateinamen). Von Hand Geändertes bleibt; leere Namen ersetzen nichts.
    /// `force`: vom Nutzer gewählt (etwa eine Ausgabe bei MusicBrainz), gilt immer.
    func apply(_ names: CDNames, force: Bool = false) {
        guard !names.isEmpty else { return }
        if !force {
            guard namesSource != .manual, names.source.rank >= (namesSource?.rank ?? -1) else { return }
        }
        if !names.album.isEmpty { album = names.album }
        if !names.artist.isEmpty { artist = names.artist }
        for index in tracks.indices {
            guard let name = names.tracks[tracks[index].number] else { continue }
            if !name.title.isEmpty { tracks[index].title = name.title }
            tracks[index].artist = name.artist == artist ? "" : name.artist
        }
        namesSource = names.source
    }

    /// Name eines Titels, wie er eingelesen wird: ohne Namen „Titel 3“.
    func displayTitle(_ track: Track) -> String {
        let title = track.title.trimmingCharacters(in: .whitespaces)
        return title.isEmpty ? String(localized: "Titel \(track.number)") : title
    }

    /// Von Hand geändert: Spätere Quellen überschreiben nichts mehr.
    func markEdited() {
        namesSource = .manual
    }

    // MARK: - Auswahl

    func setSelected(_ number: Int, _ selected: Bool) {
        guard !isImporting, let index = tracks.firstIndex(where: { $0.number == number }) else { return }
        tracks[index].isSelected = selected
    }

    func selectAll(_ selected: Bool) {
        guard !isImporting else { return }
        for index in tracks.indices { tracks[index].isSelected = selected }
    }

    // MARK: - Einlesen

    /// Reiht die gewählten Titel ein: Was schon im Zwischenspeicher liegt, kommt sofort, die
    /// übrigen werden nacheinander von der CD gelesen. Jeder fertige Abschnitt geht sofort an
    /// `trackDone` (auf dem Main Actor), noch während die nächsten Titel gelesen werden.
    /// `completion` meldet am Ende den ersten Fehler; nach einem Abbruch `CancellationError`.
    /// - Parameter alignment: Sound Group des Aufnahmemodus in Samples; Grenzen zwischen
    ///   aufeinanderfolgenden Titeln landen auf ihren Vielfachen (lückenlos).
    func importSelected(
        alignment: Int = 1,
        trackDone: @escaping @MainActor (Track, CDImportedTrack) -> Void,
        completion: @escaping @MainActor (Error?) -> Void
    ) {
        importTracks(selectedTracks, alignment: alignment, purpose: .queue, trackDone: trackDone, completion: completion)
    }

    /// Liest Titel für den Playlist-Composer ein, ohne die Auswahl der CD-Seite zu ändern. Jeder
    /// Titel kommt einzeln, mit unveränderten Grenzen, an `trackDone`; schon eingelesene kommen aus
    /// dem Zwischenspeicher.
    func readForComposer(
        _ numbers: [Int],
        trackDone: @escaping @MainActor (Track, CDImportedTrack) -> Void,
        completion: @escaping @MainActor (Error?) -> Void
    ) {
        let chosen = numbers.sorted().compactMap { number in tracks.first { $0.number == number } }
        importTracks(chosen, alignment: 1, purpose: .composer, trackDone: trackDone, completion: completion)
    }

    private func importTracks(
        _ chosen: [Track],
        alignment: Int,
        purpose: ImportPurpose,
        trackDone: @escaping @MainActor (Track, CDImportedTrack) -> Void,
        completion: @escaping @MainActor (Error?) -> Void
    ) {
        guard let content, !isImporting else { return }
        guard !chosen.isEmpty else { return }
        try? FileManager.default.createDirectory(at: cache.folder, withIntermediateDirectories: true)
        var jobs: [CDImportTrack] = []
        var missing: [Int] = []
        for track in chosen {
            let cached = cache.track(track.number)
            if cached == nil { cache.forget(track.number) }
            guard let source = content.files[track.number] ?? cached?.url else {
                missing.append(track.number)
                continue
            }
            let previous = tracks.first { $0.number == track.number - 1 }
            jobs.append(CDImportTrack(
                number: track.number, source: source,
                cacheFile: cached?.url ?? cache.file(for: track.number), cachedSampleCount: cached?.sampleCount,
                destination: workFolder.appending(path: "\(UUID().uuidString).wav"),
                hasPreEmphasis: track.hasPreEmphasis,
                previousSource: track.hasPreEmphasis && previous?.hasPreEmphasis == true
                    ? content.files[track.number - 1] : nil
            ))
        }
        let toRead = jobs.filter { $0.cachedSampleCount == nil }.map(\.number)
        readingNumbers = toRead
        for index in tracks.indices {
            let number = tracks[index].number
            tracks[index].progress = cache.track(number) != nil ? .done : toRead.contains(number) ? .waiting : .idle
        }
        for number in missing {
            update(number, .failed(String(localized: "Datei fehlt auf der CD")))
        }
        guard !jobs.isEmpty else {
            completion(nil)
            return
        }
        // Das Laufwerk kann nicht zugleich für die Wiedergabe und das Einlesen lesen.
        player.stop()
        isImporting = true
        importPurpose = purpose
        let emphasized = jobs.filter { $0.hasPreEmphasis && $0.cachedSampleCount == nil }.count
        appLog.info("Audio-CD: lese \(toRead.count, privacy: .public) Titel ein\(jobs.count > toRead.count ? ", \(jobs.count - toRead.count) aus dem Zwischenspeicher" : "", privacy: .public), Grenzen auf \(alignment, privacy: .public) Samples\(emphasized > 0 ? ", De-Emphasis für \(emphasized)" : "", privacy: .public)")
        let start = Date()
        let cacheFolder = cache.folder
        importTask = Task {
            var failure: Error?
            do {
                try await CDImporter.importTracks(jobs, alignment: alignment) { number, fraction in
                    Task { @MainActor in self.update(number, .reading(fraction), onlyWhileReading: true) }
                } trackRead: { raw in
                    Task { @MainActor in
                        // Nur in den Zwischenspeicher dieser CD, nicht in den einer später eingelegten.
                        guard self.cache.store(raw) else { return }
                        self.update(raw.number, .done)
                    }
                } trackDone: { section in
                    Task { @MainActor in
                        if self.cache.folder == cacheFolder, let track = self.tracks.first(where: { $0.number == section.number }) {
                            trackDone(track, section)
                        } else {
                            // Die CD ist inzwischen eine andere.
                            try? FileManager.default.removeItem(at: section.url)
                        }
                    }
                }
            } catch {
                failure = error
            }
            // Erst wenn alle Meldungen der Titel durch sind.
            await Task.yield()
            for index in tracks.indices {
                switch tracks[index].progress {
                case .waiting, .reading:
                    tracks[index].progress = failure is CancellationError || failure == nil
                        ? .idle : .failed(failure?.localizedDescription ?? "")
                default: break
                }
            }
            isImporting = false
            readingNumbers = []
            importTask = nil
            appLog.info("Audio-CD eingelesen in \(String(format: "%.1f", Date().timeIntervalSince(start)), privacy: .public) s\(failure.map { ", Fehler: \($0.localizedDescription)" } ?? "", privacy: .public)")
            completion(failure)
        }
    }

    func cancelImport() {
        importTask?.cancel()
    }

    private func update(_ number: Int, _ progress: Progress, onlyWhileReading: Bool = false) {
        guard let index = tracks.firstIndex(where: { $0.number == number }) else { return }
        if onlyWhileReading {
            switch tracks[index].progress {
            case .waiting, .reading: break
            default: return
            }
        }
        tracks[index].progress = progress
    }

    // MARK: - Auswerfen

    func eject() async throws {
        guard let volume, !isImporting, !isEjecting else { return }
        // Offene Dateien der Wiedergabe verhindern das Auswerfen.
        player.stop()
        #if DEBUG
        if CDDemo.isOn {
            self.volume = nil
            return
        }
        #endif
        isEjecting = true
        defer { isEjecting = false }
        try await CDMonitor.eject(volume)
    }

    #if DEBUG
    /// Testhilfe für Bildschirmfotos ohne Laufwerk (`-cdDemo`).
    private func loadDemo(_ scenario: CDDemo.Scenario) {
        let demo = CDDemo.cd(for: scenario)
        volume = demo.volume
        content = demo.content
        tracks = demo.tracks
        album = scenario == .reading ? "" : demo.names.album
        artist = scenario == .reading ? "" : demo.names.artist
        namesSource = scenario == .reading ? nil : demo.names.source
        phase = .ready
        isLookingUpNames = scenario == .reading
        releases = scenario == .names ? CDDemo.releases(demo.names) : []
        selectedReleaseID = releases.first?.id
        if !releases.isEmpty { namesSource = .musicBrainz }
        loadCover()
        lookupProblem = scenario == .offline ? MusicBrainzError.http(503).localizedDescription : nil
        isImporting = scenario == .importing
        readingNumbers = isImporting ? tracks.filter { $0.progress != .idle }.map(\.number) : []
        player.load(demo.content.files)
    }
    #endif
}

/// Eingelesene Titel der eingelegten CD: je Titelnummer eine WAV-Datei mit den unveränderten
/// Samples (nach De-Emphasis, ohne ausgerichtete Grenzen). Erneutes Einreihen schneidet die
/// Abschnitte für die Warteschlange daraus, statt die CD noch einmal zu lesen; die Abschnitte
/// sind eigene Dateien, die die Warteschlange nach der Übertragung löscht.
///
/// Jede eingelegte CD bekommt einen eigenen Ordner. Er verschwindet, wenn die CD ausgeworfen
/// oder entnommen wird, wenn eine andere CD erscheint, beim Start und Beenden der App und mit
/// „Ablage > Zwischenspeicher leeren …“.
struct CDTrackCache {
    let root: URL
    private(set) var folder: URL
    private var tracks: [Int: CDImportedTrack] = [:]

    init(root: URL) {
        self.root = root
        folder = Self.newFolder(in: root)
    }

    private static func newFolder(in root: URL) -> URL {
        root.appending(path: "CD-\(UUID().uuidString)", directoryHint: .isDirectory)
    }

    /// Wohin Titel `number` beim Einlesen kommt.
    func file(for number: Int) -> URL {
        folder.appending(path: "\(number).wav")
    }

    var numbers: Set<Int> { Set(tracks.keys) }

    /// Der eingelesene Titel, wenn seine Datei noch da ist.
    func track(_ number: Int) -> CDImportedTrack? {
        guard let track = tracks[number], FileManager.default.fileExists(atPath: track.url.path(percentEncoded: false)) else {
            return nil
        }
        return track
    }

    /// Nimmt einen eben eingelesenen Titel auf. Liegt er nicht im Ordner dieser CD (das Einlesen
    /// lief noch für eine frühere), `false`.
    @discardableResult
    mutating func store(_ track: CDImportedTrack) -> Bool {
        guard track.url.deletingLastPathComponent().lastPathComponent == folder.lastPathComponent else { return false }
        tracks[track.number] = track
        return true
    }

    mutating func forget(_ number: Int) {
        tracks[number] = nil
    }

    /// Löscht alle Titel; danach gilt ein neuer Ordner.
    mutating func clear() {
        try? FileManager.default.removeItem(at: folder)
        tracks = [:]
        folder = Self.newFolder(in: root)
    }
}
