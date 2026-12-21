import AppKit
import AudioCD
import AudioPipeline
import AVFoundation
import Foundation
import Observation
import SwiftUI

/// Der Playlist-Composer: ein Notizzettel für MiniDisc-Playlists, getrennt von Player und
/// Warteschlange. Titel aus Dateien und von Audio-CDs kommen per Ziehen hinein, dazu Notizen als
/// Platzhalter. Erst „Auf die MiniDisc …“ legt die Titel in die Warteschlange.
///
/// Titel einer Audio-CD sichert der Composer gleich beim Hineinziehen verlustfrei (Apple
/// Lossless) in seinem Ordner, damit die Playlist die CD später nicht mehr braucht. Fehlt einer
/// noch, etwa weil die CD vorher ausgeworfen wurde, holt der Composer ihn nach, sobald die CD
/// wieder im Laufwerk liegt.
///
/// Die Playlists speichert er selbst als JSON („Application Support/MacMiniDisc/Playlists“),
/// kurz nach jeder Änderung und beim Beenden.
@MainActor
@Observable
final class PlaylistComposer {
    /// Stand eines Eintrags.
    enum Status: Equatable {
        /// Datei da oder CD-Titel gesichert.
        case ready
        case note
        /// Die CD liegt im Laufwerk; der Titel wird gleich gesichert.
        case waiting
        /// Wird von der CD gelesen und gesichert, Anteil 0…1.
        case saving(Double)
        /// Die CD fehlt im Laufwerk.
        case needsCD
        case missingFile
        case failed(String)
    }

    private(set) var playlists: [Playlist] = []
    /// Die gezeigte Playlist.
    var selectedID: Playlist.ID? {
        didSet { if selectedID != oldValue { scheduleSave() } }
    }
    /// Gesicherte CD-Titel, deren Datei im Ordner liegt.
    private(set) var savedKeys: Set<CDTrackKey> = []
    /// CD-Titel, die der laufende Durchgang liest oder sichert.
    private(set) var savingKeys: Set<CDTrackKey> = []
    /// CD-Titel, die sich nicht sichern ließen, mit dem Grund. Beim nächsten Einlegen der CD
    /// versucht der Composer es noch einmal.
    private(set) var failures: [CDTrackKey: String] = [:]
    /// Dateieinträge, deren Datei nicht mehr zu finden ist.
    private(set) var missingFiles: Set<PlaylistEntry.ID> = []
    /// Kurzer Hinweis im Fuß des Fensters, etwa nach „In die Warteschlange“.
    private(set) var notice: String?
    /// „Auf die MiniDisc …“ ist offen.
    var isTransferSheetShown = false

    /// Ordner mit `Playlists.json`, den gesicherten CD-Titeln (`CD/<Disc-ID>/<Nummer>.m4a`) und
    /// Dateien, die erst beim Ablegen entstanden sind (`Dateien`).
    @ObservationIgnored let folder: URL
    @ObservationIgnored private weak var cd: AudioCDModel?
    @ObservationIgnored private var saveTask: Task<Void, Never>?
    @ObservationIgnored private var noticeTask: Task<Void, Never>?
    /// Ein Durchgang zum Sichern läuft: Einlesen und Kodieren.
    @ObservationIgnored private var isSavingRun = false
    @ObservationIgnored private var runReadingDone = false
    @ObservationIgnored private var encodingKeys: Set<CDTrackKey> = []
    /// Testhilfe für Bildschirmfotos: nur im Speicher, mit festen Zuständen.
    @ObservationIgnored private var isDemo = false
    @ObservationIgnored private var demoStatus: [PlaylistEntry.ID: Status] = [:]

    static var defaultFolder: URL {
        // Als Gastgeber der Unit-Tests nicht die echten Playlists.
        if AppEnvironment.isRunningTests {
            return FileManager.default.temporaryDirectory.appending(path: "MacMiniDisc-Playlists-Tests", directoryHint: .isDirectory)
        }
        #if DEBUG
        // Testhilfe: Eine zweite Instanz mit `-temporaryFolder` lässt die Playlists der laufenden App in Ruhe.
        if let path = UserDefaults.standard.string(forKey: "temporaryFolder"), !path.isEmpty {
            return WorkFolders.base.appending(path: "MacMiniDisc-Playlists", directoryHint: .isDirectory)
        }
        #endif
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return support.appending(path: "MacMiniDisc/Playlists", directoryHint: .isDirectory)
    }

    init(folder: URL = PlaylistComposer.defaultFolder, cd: AudioCDModel? = nil) {
        self.folder = folder
        self.cd = cd
        #if DEBUG
        if UserDefaults.standard.bool(forKey: "composerDemo") {
            loadDemo()
            return
        }
        #endif
        load()
    }

    // MARK: - Playlists

    var current: Playlist? {
        playlists.first { $0.id == selectedID } ?? playlists.first
    }

    private var currentIndex: Int? {
        playlists.firstIndex { $0.id == selectedID } ?? (playlists.isEmpty ? nil : 0)
    }

    /// Ändert die gezeigte Playlist und speichert.
    func updateCurrent(_ change: (inout Playlist) -> Void) {
        guard let index = currentIndex else { return }
        change(&playlists[index])
        scheduleSave()
    }

    /// Legt eine leere Playlist an und zeigt sie: „Playlist 2“ usw.
    @discardableResult
    func newPlaylist() -> Playlist.ID {
        var number = playlists.count + 1
        let names = Set(playlists.map(\.name))
        while names.contains(Self.defaultName(number)) { number += 1 }
        let playlist = Playlist(name: Self.defaultName(number), target: current?.target ?? .standard,
                                mode: current?.mode ?? Self.initialMode)
        playlists.append(playlist)
        selectedID = playlist.id
        scheduleSave()
        return playlist.id
    }

    static func defaultName(_ number: Int) -> String {
        String(localized: "Playlist \(number)")
    }

    /// Modus einer neuen Playlist: der Aufnahmemodus für neue Titel.
    private static var initialMode: RecordingMode {
        UserDefaults.standard.string(forKey: SettingsKey.recordingMode).flatMap(RecordingMode.init(rawValue:)) ?? .sp
    }

    func rename(_ id: Playlist.ID, to name: String) {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, let index = playlists.firstIndex(where: { $0.id == id }) else { return }
        playlists[index].name = name
        scheduleSave()
    }

    /// Löscht eine Playlist samt ihrer gesicherten CD-Titel, soweit keine andere sie braucht.
    /// Die letzte wird durch eine leere ersetzt.
    func deletePlaylist(_ id: Playlist.ID) {
        let index = playlists.firstIndex { $0.id == id }
        playlists.removeAll { $0.id == id }
        if playlists.isEmpty {
            newPlaylist()
        } else if selectedID == id, let index {
            selectedID = playlists[min(index, playlists.count - 1)].id
        }
        cleanUpFiles()
        scheduleSave()
    }

    // MARK: - Einträge

    /// Fügt Einträge vor `index` ein (`nil`: ans Ende).
    func insert(_ entries: [PlaylistEntry], at index: Int? = nil) {
        guard !entries.isEmpty else { return }
        updateCurrent { playlist in
            let position = min(max(index ?? playlist.entries.count, 0), playlist.entries.count)
            playlist.entries.insert(contentsOf: entries, at: position)
        }
        refreshFiles()
        saveMissingCDTracks()
    }

    func move(fromOffsets source: IndexSet, toOffset destination: Int) {
        updateCurrent { $0.entries.move(fromOffsets: source, toOffset: destination) }
    }

    func remove(_ ids: Set<PlaylistEntry.ID>) {
        guard !ids.isEmpty else { return }
        updateCurrent { $0.entries.removeAll { ids.contains($0.id) } }
        cleanUpFiles()
    }

    func renameEntry(_ id: PlaylistEntry.ID, to title: String) {
        updateCurrent { playlist in
            guard let index = playlist.entries.firstIndex(where: { $0.id == id }) else { return }
            playlist.entries[index].title = title
        }
    }

    /// Geschätzte Dauer einer Notiz.
    func setDuration(_ id: PlaylistEntry.ID, _ duration: TimeInterval) {
        updateCurrent { playlist in
            guard let index = playlist.entries.firstIndex(where: { $0.id == id }), playlist.entries[index].isNote else { return }
            playlist.entries[index].duration = max(0, duration)
        }
    }

    /// Neue Notiz hinter `after` (ohne: am Ende); liefert ihre ID.
    @discardableResult
    func addNote(after id: PlaylistEntry.ID? = nil) -> PlaylistEntry.ID {
        let note = PlaylistEntry.note(String(localized: "Notiz"))
        let index = id.flatMap { id in current?.entries.firstIndex { $0.id == id } }.map { $0 + 1 }
        updateCurrent { playlist in
            playlist.entries.insert(note, at: min(index ?? playlist.entries.count, playlist.entries.count))
        }
        return note.id
    }

    // MARK: - Hineinziehen

    /// Titel der eingelegten CD, wie auf der CD-Seite benannt, vor `index`.
    func addCDTracks(_ numbers: [Int], at index: Int? = nil) {
        guard let cd, let discID = cd.discID else { return }
        let entries = numbers.compactMap { number -> PlaylistEntry? in
            guard let track = cd.tracks.first(where: { $0.number == number }) else { return nil }
            let album = cd.album.trimmingCharacters(in: .whitespaces)
            let albumArtist = cd.artist.trimmingCharacters(in: .whitespaces)
            return PlaylistEntry(source: .cd(discID: discID, number: number), title: cd.displayTitle(track),
                                 artist: track.artist.isEmpty ? albumArtist : track.artist,
                                 album: album, albumArtist: albumArtist, trackNumber: number,
                                 duration: track.duration)
        }
        insert(entries, at: index)
    }

    /// Abgelegt: Titel der CD-Seite, Dateien und Ordner aus dem Finder, Titel aus der Musik-App.
    /// Liefert Meldungen zu dem, was sich nicht aufnehmen ließ.
    func receive(_ providers: [NSItemProvider], at index: Int?) async -> [String] {
        var cdNumbers: [Int] = []
        var others: [NSItemProvider] = []
        for provider in providers {
            if let text = await Self.dragText(provider), let drag = CDTrackDrag(text: text) {
                // Nur von der eingelegten CD: Namen und Längen kommen von der CD-Seite.
                if drag.discID == cd?.discID { cdNumbers += drag.numbers.filter { !cdNumbers.contains($0) } }
            } else {
                others.append(provider)
            }
        }
        if !cdNumbers.isEmpty { addCDTracks(cdNumbers, at: index) }
        guard !others.isEmpty else { return [] }
        let (urls, errors) = await AudioDrop.receive(others, into: folder.appending(path: "Dateien", directoryHint: .isDirectory))
        let more = await addFiles(urls, at: index.map { $0 + cdNumbers.count })
        return errors + more
    }

    /// Der Text eines gezogenen Objekts, falls es einen hat und keine Datei ist.
    private static func dragText(_ provider: NSItemProvider) async -> String? {
        guard !provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier),
              provider.canLoadObject(ofClass: String.self) else { return nil }
        return await withCheckedContinuation { continuation in
            _ = provider.loadObject(ofClass: String.self) { text, _ in
                continuation.resume(returning: text)
            }
        }
    }

    /// Audiodateien und Ordner vor `index`. Titel der eingelegten Audio-CD (oder die ganze CD aus
    /// dem Finder) werden zu CD-Titeln, die der Composer sichert.
    func addFiles(_ urls: [URL], at index: Int? = nil) async -> [String] {
        var urls = urls
        var position = index
        if let cd, let volume = cd.volume {
            let drop = CDDrop(urls: urls, volumeURL: volume.url)
            if !drop.isEmpty {
                let numbers = drop.wholeCD ? cd.tracks.map(\.number) : cd.tracks.map(\.number).filter(drop.numbers.contains)
                addCDTracks(numbers, at: position)
                position = position.map { $0 + numbers.count }
                urls = drop.rest
            }
        }
        guard !urls.isEmpty else { return [] }
        let (files, errors) = await UploadQueue.readFiles(urls)
        let entries = files.map { file in
            let metadata = file.metadata
            let title = (metadata.title?.trimmingCharacters(in: .whitespaces)).flatMap { $0.isEmpty ? nil : $0 }
                ?? metadata.fileName
            return PlaylistEntry(source: .file(path: file.url.path(percentEncoded: false),
                                               bookmark: try? file.url.bookmarkData()),
                                 title: title, artist: metadata.artist ?? "", album: metadata.album ?? "",
                                 albumArtist: metadata.albumArtist ?? "", trackNumber: metadata.trackNumber,
                                 duration: metadata.duration)
        }
        insert(entries, at: position)
        return errors
    }

    // MARK: - Stand der Einträge

    func status(of entry: PlaylistEntry) -> Status {
        if let status = demoStatus[entry.id] { return status }
        switch entry.source {
        case .note:
            return .note
        case .file:
            return missingFiles.contains(entry.id) ? .missingFile : .ready
        case .cd(let discID, let number):
            let key = CDTrackKey(discID: discID, number: number)
            if savedKeys.contains(key) { return .ready }
            if savingKeys.contains(key) {
                if encodingKeys.contains(key) { return .saving(1) }
                switch cd?.tracks.first(where: { $0.number == number })?.progress {
                case .reading(let fraction): return .saving(fraction)
                case .done: return .saving(1)
                default: return .waiting
                }
            }
            if let failure = failures[key] { return .failed(failure) }
            return cd?.discID == discID && cd?.phase == .ready ? .waiting : .needsCD
        }
    }

    /// Ob ein Titel bereit für die Übertragung ist.
    func isReady(_ entry: PlaylistEntry) -> Bool {
        entry.isTrack && status(of: entry) == .ready
    }

    /// Die Datei, die für einen bereiten Titel übertragen wird.
    func audioFile(for entry: PlaylistEntry) -> URL? {
        if let key = entry.cdKey { return savedKeys.contains(key) ? audioURL(for: key) : nil }
        return entry.fileURL
    }

    func audioURL(for key: CDTrackKey) -> URL {
        folder.appending(path: "CD/\(key.discID)/\(String(format: "%02d", key.number)).m4a")
    }

    /// Prüft, ob die Dateien der Einträge noch da sind; verschobene findet das Lesezeichen.
    func refreshFiles() {
        var missing: Set<PlaylistEntry.ID> = []
        var changed = false
        for p in playlists.indices {
            for e in playlists[p].entries.indices {
                guard case .file(let path, let bookmark) = playlists[p].entries[e].source else { continue }
                if FileManager.default.fileExists(atPath: path) { continue }
                var isStale = false
                if let bookmark, let url = try? URL(resolvingBookmarkData: bookmark, bookmarkDataIsStale: &isStale),
                   FileManager.default.fileExists(atPath: url.path(percentEncoded: false)) {
                    playlists[p].entries[e].source = .file(path: url.path(percentEncoded: false),
                                                          bookmark: isStale ? (try? url.bookmarkData()) ?? bookmark : bookmark)
                    changed = true
                } else {
                    missing.insert(playlists[p].entries[e].id)
                }
            }
        }
        if missingFiles != missing { missingFiles = missing }
        if changed { scheduleSave() }
    }

    // MARK: - CD-Titel sichern

    /// Verbindet den Composer mit der Audio-CD der App.
    func attach(_ cd: AudioCDModel) {
        self.cd = cd
    }

    /// Die CD im Laufwerk hat gewechselt: Fehlgeschlagene Titel bekommen eine neue Chance, und
    /// was dieser CD noch fehlt, wird gesichert.
    func cdChanged() {
        if !isSavingRun { failures = [:] }
        saveMissingCDTracks()
    }

    /// „Erneut sichern“: vergisst die Fehler und versucht es noch einmal.
    func retrySaving() {
        guard !isSavingRun else { return }
        failures = [:]
        saveMissingCDTracks()
    }

    /// Liest die Titel der eingelegten CD, die einer Playlist noch fehlen, und sichert sie. Wartet,
    /// solange die CD gelesen, eingelesen oder abgespielt wird; danach geht es von selbst weiter.
    func saveMissingCDTracks() {
        // Nicht, während die CD spielt oder pausiert: Das Einlesen hielte die Wiedergabe an.
        guard !isDemo, !isSavingRun, let cd, cd.phase == .ready, !cd.isImporting, !cd.isEjecting,
              !cd.player.isActive, let discID = cd.discID else { return }
        var numbers: [Int] = []
        for playlist in playlists {
            for entry in playlist.entries {
                guard let key = entry.cdKey, key.discID == discID, !savedKeys.contains(key), failures[key] == nil,
                      !numbers.contains(key.number), cd.tracks.contains(where: { $0.number == key.number }) else { continue }
                numbers.append(key.number)
            }
        }
        guard !numbers.isEmpty else { return }
        isSavingRun = true
        runReadingDone = false
        savingKeys = Set(numbers.map { CDTrackKey(discID: discID, number: $0) })
        appLog.info("Playlist-Composer: sichere \(numbers.count, privacy: .public) Titel von \(discID, privacy: .public)")
        cd.readForComposer(numbers) { [weak self] track, section in
            self?.encode(section, as: CDTrackKey(discID: discID, number: track.number))
        } completion: { [weak self] error in
            self?.readingFinished(error)
        }
        // Nichts zu lesen (etwa Dateien fehlen auf der CD): Der Durchgang endet gleich.
        if !cd.isImporting && !runReadingDone { readingFinished(nil) }
    }

    private func encode(_ section: CDImportedTrack, as key: CDTrackKey) {
        encodingKeys.insert(key)
        let destination = audioURL(for: key)
        Task {
            let result = await Task.detached(priority: .utility) {
                Result { try LosslessAudio.encode(from: section.url, to: destination) }
            }.value
            try? FileManager.default.removeItem(at: section.url)
            switch result {
            case .success:
                savedKeys.insert(key)
                failures[key] = nil
                // Die genaue Länge aus den Samples.
                for p in playlists.indices {
                    for e in playlists[p].entries.indices where playlists[p].entries[e].cdKey == key {
                        playlists[p].entries[e].duration = section.duration
                    }
                }
                scheduleSave()
            case .failure(let error):
                appLog.error("Playlist-Composer: Titel \(key.number, privacy: .public) nicht gesichert: \(error.localizedDescription, privacy: .public)")
                failures[key] = error.localizedDescription
            }
            encodingKeys.remove(key)
            savingKeys.remove(key)
            finishRunIfDone()
        }
    }

    private func readingFinished(_ error: Error?) {
        guard isSavingRun, !runReadingDone else { return }
        runReadingDone = true
        // Was nicht gelesen wurde, gilt bis zum nächsten Einlegen als fehlgeschlagen, auch ohne
        // Fehler (etwa wenn die Datei auf der CD fehlt); sonst finge der nächste Durchgang gleich
        // wieder damit an. Abgebrochen auf der CD-Seite heißt ebenso: nicht gleich weitermachen.
        let unread = savingKeys.subtracting(encodingKeys).subtracting(savedKeys)
        let reason = switch error {
        case nil: String(localized: "Nicht von der CD gelesen")
        case is CancellationError: String(localized: "Abgebrochen")
        case let error?: error.localizedDescription
        }
        for key in unread { failures[key] = reason }
        savingKeys = encodingKeys
        finishRunIfDone()
    }

    private func finishRunIfDone() {
        guard isSavingRun, runReadingDone, encodingKeys.isEmpty else { return }
        isSavingRun = false
        savingKeys = []
        cleanUpFiles()
        // Inzwischen dazugekommen?
        saveMissingCDTracks()
    }

    // MARK: - Aufräumen

    /// Löscht gesicherte CD-Titel und übernommene Dateien, die keine Playlist mehr braucht.
    func cleanUpFiles() {
        guard !isDemo else { return }
        let entries = playlists.flatMap(\.entries)
        let keys = Set(entries.compactMap(\.cdKey))
        let manager = FileManager.default
        let cdFolder = folder.appending(path: "CD", directoryHint: .isDirectory)
        for disc in (try? manager.contentsOfDirectory(at: cdFolder, includingPropertiesForKeys: nil)) ?? [] {
            for file in (try? manager.contentsOfDirectory(at: disc, includingPropertiesForKeys: nil)) ?? [] {
                let name = file.deletingPathExtension().lastPathComponent
                let key = Int(name).map { CDTrackKey(discID: disc.lastPathComponent, number: $0) }
                if let key, keys.contains(key) || encodingKeys.contains(key) { continue }
                // Auch halb geschriebene Reste („…partial.m4a“) eines abgebrochenen Durchgangs.
                if key == nil, isSavingRun { continue }
                try? manager.removeItem(at: file)
            }
            if (try? manager.contentsOfDirectory(atPath: disc.path(percentEncoded: false)))?.isEmpty == true {
                try? manager.removeItem(at: disc)
            }
        }
        savedKeys = savedKeys.intersection(keys)
        // Übernommene Dateien (aus der Musik-App) je in einem eigenen Ordner.
        let files = Set(entries.compactMap { $0.fileURL?.deletingLastPathComponent().standardizedFileURL.path(percentEncoded: false) })
        let drops = folder.appending(path: "Dateien", directoryHint: .isDirectory)
        for item in (try? manager.contentsOfDirectory(at: drops, includingPropertiesForKeys: [.creationDateKey])) ?? []
        where !files.contains(item.standardizedFileURL.path(percentEncoded: false)) {
            // Was eben erst ankommt, gehört vielleicht gleich zu einem Eintrag.
            let created = (try? item.resourceValues(forKeys: [.creationDateKey]))?.creationDate ?? .distantPast
            guard Date().timeIntervalSince(created) > 120 else { continue }
            try? manager.removeItem(at: item)
        }
    }

    // MARK: - Speichern

    private struct Stored: Codable {
        var version = 1
        var selectedID: Playlist.ID?
        var playlists: [Playlist]
    }

    private var storeURL: URL { folder.appending(path: "Playlists.json") }

    private func load() {
        do {
            let data = try Data(contentsOf: storeURL)
            let stored = try JSONDecoder().decode(Stored.self, from: data)
            playlists = stored.playlists
            selectedID = stored.selectedID
        } catch CocoaError.fileReadNoSuchFile {
        } catch {
            appLog.error("Playlist-Composer: Playlists nicht lesbar: \(error.localizedDescription, privacy: .public)")
            // Nicht überschreiben: Die Datei bleibt zur Rettung liegen.
            try? FileManager.default.moveItem(at: storeURL, to: folder.appending(path: "Playlists-unlesbar-\(Int(Date().timeIntervalSince1970)).json"))
        }
        if playlists.isEmpty {
            playlists = [Playlist(name: Self.defaultName(1), mode: Self.initialMode)]
        }
        if selectedID.map({ id in !playlists.contains { $0.id == id } }) ?? true {
            selectedID = playlists.first?.id
        }
        savedKeys = Set(playlists.flatMap(\.entries).compactMap(\.cdKey).filter {
            FileManager.default.fileExists(atPath: audioURL(for: $0).path(percentEncoded: false))
        })
        refreshFiles()
        cleanUpFiles()
    }

    /// Speichert kurz nach der letzten Änderung, damit Tippen nicht bei jedem Zeichen schreibt.
    func scheduleSave() {
        guard !isDemo else { return }
        saveTask?.cancel()
        saveTask = Task {
            try? await Task.sleep(for: .milliseconds(400))
            guard !Task.isCancelled else { return }
            saveNow()
        }
    }

    /// Speichert sofort, etwa beim Beenden.
    func saveNow() {
        guard !isDemo else { return }
        saveTask?.cancel()
        saveTask = nil
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            let data = try encoder.encode(Stored(selectedID: selectedID, playlists: playlists))
            try data.write(to: storeURL, options: .atomic)
        } catch {
            appLog.error("Playlist-Composer: Speichern fehlgeschlagen: \(error.localizedDescription, privacy: .public)")
        }
    }

    // MARK: - Hinweis

    func showNotice(_ text: String) {
        notice = text
        noticeTask?.cancel()
        noticeTask = Task {
            try? await Task.sleep(for: .seconds(5))
            guard !Task.isCancelled else { return }
            notice = nil
        }
    }

    // MARK: - Testhilfe

    #if DEBUG
    /// `-composerDemo YES`: eine erfundene Playlist mit allen Zuständen, nur im Speicher.
    private func loadDemo() {
        isDemo = true
        let whispers = "demo-japanese-whispers"
        let nachtfahrt = "demo-nachtfahrt"
        func cd(_ disc: String, _ number: Int, _ title: String, _ artist: String, _ album: String, _ seconds: Int) -> PlaylistEntry {
            PlaylistEntry(source: .cd(discID: disc, number: number), title: title, artist: artist, album: album,
                          albumArtist: artist, trackNumber: number, duration: TimeInterval(seconds))
        }
        func file(_ title: String, _ seconds: Int) -> PlaylistEntry {
            PlaylistEntry(source: .file(path: "/tmp/\(title).flac", bookmark: nil), title: title, artist: "Kai Sommer",
                          album: "Feldrauschen", albumArtist: "Kai Sommer", duration: TimeInterval(seconds))
        }
        let entries = [
            cd(whispers, 1, "Let's Go to Bed", "The Cure", "Japanese Whispers", 214),
            file("Abendrot", 252),
            cd(nachtfahrt, 2, "Tunnelblick", "Die Lichter", "Nachtfahrt", 284),
            PlaylistEntry.note("noch was Ruhiges", duration: 240),
            cd(whispers, 5, "The Walk", "The Cure", "Japanese Whispers", 210),
            file("Sandbank", 228),
            cd(nachtfahrt, 6, "Kilometer 412", "Die Lichter", "Nachtfahrt", 236),
            file("Polarlicht", 244),
            cd(nachtfahrt, 10, "Ankunft", "Die Lichter", "Nachtfahrt", 402),
        ]
        demoStatus = [
            entries[0].id: .ready, entries[1].id: .ready, entries[2].id: .saving(0.62), entries[4].id: .ready,
            entries[5].id: .ready, entries[6].id: .needsCD, entries[7].id: .ready, entries[8].id: .ready,
        ]
        let main = Playlist(name: "Sommermix", entries: entries, target: .blank(minutes: 80), mode: .sp)
        playlists = [main, Playlist(name: "Roadtrip 99", entries: [], target: .blank(minutes: 74), mode: .lp2)]
        selectedID = main.id
    }
    #endif
}

/// Verlustfreie Kopie eines eingelesenen CD-Titels: Apple Lossless (ALAC) in einer M4A-Datei,
/// 16 Bit, 44,1 kHz, Stereo, etwa halb so groß wie WAV.
enum LosslessAudio {
    nonisolated static func encode(from source: URL, to destination: URL) throws {
        try FileManager.default.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
        // Erst unter anderem Namen, damit nie eine halbe Datei als gesichert gilt. Die Endung
        // bleibt „.m4a“: AVAudioFile wählt das Format danach.
        let partial = destination.deletingPathExtension().appendingPathExtension("partial.m4a")
        try? FileManager.default.removeItem(at: partial)
        let input = try AVAudioFile(forReading: source)
        let format = input.processingFormat
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatAppleLossless,
            AVSampleRateKey: format.sampleRate,
            AVNumberOfChannelsKey: format.channelCount,
            AVEncoderBitDepthHintKey: 16,
        ]
        do {
            let output = try AVAudioFile(forWriting: partial, settings: settings, commonFormat: format.commonFormat,
                                         interleaved: format.isInterleaved)
            guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 65_536) else {
                throw CocoaError(.fileWriteUnknown)
            }
            while input.framePosition < input.length {
                try input.read(into: buffer)
                if buffer.frameLength == 0 { break }
                try output.write(from: buffer)
            }
            output.close()
            try? FileManager.default.removeItem(at: destination)
            try FileManager.default.moveItem(at: partial, to: destination)
        } catch {
            try? FileManager.default.removeItem(at: partial)
            throw error
        }
    }
}

/// Titel der CD-Seite, gezogen in den Playlist-Composer: Disc-ID der CD und die Nummern der
/// Titel, der angefasste oder alle ausgewählten, wenn er dazugehört.
struct CDTrackDrag: Transferable, Equatable {
    static let prefix = "macminidisc-cd:"
    let discID: String
    let numbers: [Int]

    init(discID: String, numbers: [Int]) {
        self.discID = discID
        self.numbers = numbers.sorted()
    }

    /// „macminidisc-cd:<Disc-ID>/3,4,7“.
    init?(text: String) {
        guard text.hasPrefix(Self.prefix) else { return nil }
        let rest = text.dropFirst(Self.prefix.count)
        guard let slash = rest.lastIndex(of: "/") else { return nil }
        let discID = String(rest[..<slash])
        let numbers = rest[rest.index(after: slash)...].split(separator: ",").compactMap { Int($0) }
        guard !discID.isEmpty, !numbers.isEmpty, numbers.allSatisfy({ $0 > 0 }) else { return nil }
        self.init(discID: discID, numbers: numbers)
    }

    var text: String {
        "\(Self.prefix)\(discID)/" + numbers.map(String.init).joined(separator: ",")
    }

    struct NotACDTrack: Error {}

    static var transferRepresentation: some TransferRepresentation {
        ProxyRepresentation { (drag: CDTrackDrag) in
            drag.text
        } importing: { (text: String) in
            guard let drag = CDTrackDrag(text: text) else { throw NotACDTrack() }
            return drag
        }
    }
}
