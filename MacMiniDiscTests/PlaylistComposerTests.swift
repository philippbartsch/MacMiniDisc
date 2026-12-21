import AVFoundation
import Foundation
import NetMDKit
import Testing
@testable import MacMiniDisc

/// Der Playlist-Composer ohne Laufwerk: Zeit und Ziel-MD, Speichern, Einträge, gesicherte
/// CD-Titel, die verlustfreie Kopie und „In die Warteschlange“.
@MainActor
@Suite("Playlist-Composer")
final class PlaylistComposerTests {
    let folder: URL

    init() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("MacMiniDiscTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    deinit {
        try? FileManager.default.removeItem(at: folder)
    }

    private var composerFolder: URL { folder.appending(path: "Playlists", directoryHint: .isDirectory) }

    private func track(_ title: String, seconds: TimeInterval, path: String? = nil) -> PlaylistEntry {
        PlaylistEntry(source: .file(path: path ?? "/tmp/\(title).wav", bookmark: nil), title: title, duration: seconds)
    }

    private func cdTrack(_ number: Int, disc: String = "abc", seconds: TimeInterval = 200) -> PlaylistEntry {
        PlaylistEntry(source: .cd(discID: disc, number: number), title: "Titel \(number)", album: "Nachtfahrt",
                      trackNumber: number, duration: seconds)
    }

    private func disc(leftSeconds: Int, trackCount: Int = 0) -> Disc {
        Disc(title: "Roadtrip", fullWidthTitle: "", writable: true, writeProtected: false,
             usedFrames: 0, totalFrames: 80 * 60 * 512, leftFrames: leftSeconds * 512, trackCount: trackCount, groups: [])
    }

    /// Sinuston, Stereo, 44,1 kHz, 16 Bit wie von der CD.
    private func sine(_ name: String, seconds: Double) throws -> URL {
        let url = folder.appendingPathComponent(name)
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 44_100, AVNumberOfChannelsKey: 2,
            AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false,
        ]
        let file = try AVAudioFile(forWriting: url, settings: settings)
        let format = file.processingFormat
        let count = AVAudioFrameCount(seconds * 44_100)
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: count)!
        buffer.frameLength = count
        for channel in 0..<2 {
            let samples = buffer.floatChannelData![channel]
            for i in 0..<Int(count) {
                // Genau darstellbare 16-Bit-Werte, im rechten Kanal anders als im linken.
                let value = (0.4 + 0.1 * Double(channel)) * sin(2 * .pi * 440 * Double(i) / 44_100)
                samples[i] = Float((value * 32_768).rounded() / 32_768)
            }
        }
        try file.write(from: buffer)
        return url
    }

    private func samples(_ url: URL) throws -> [[Float]] {
        let file = try AVAudioFile(forReading: url)
        let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length))!
        try file.read(into: buffer)
        return (0..<Int(buffer.format.channelCount)).map { channel in
            Array(UnsafeBufferPointer(start: buffer.floatChannelData![channel], count: Int(buffer.frameLength)))
        }
    }

    // MARK: - Zeit und Ziel

    @Test("Spielzeit: Titel und Notizen, MD 80 in SP, LP2 und LP4")
    func fitOnBlankDisc() {
        var playlist = Playlist(name: "Sommermix", entries: [
            track("A", seconds: 600), .note("noch was Ruhiges", duration: 240), track("B", seconds: 1_200),
        ])
        #expect(playlist.trackDuration == 1_800)
        #expect(playlist.noteDuration == 240)
        var fit = PlaylistFit(playlist: playlist, insertedDisc: nil)
        #expect(fit.capacity == 4_800)
        #expect(fit.total == 2_040)
        #expect(fit.remaining == 2_760)
        #expect(fit.fits)

        playlist.target = .blank(minutes: 60)
        playlist.mode = .lp2
        fit = PlaylistFit(playlist: playlist, insertedDisc: nil)
        #expect(fit.capacity == 7_200)
        playlist.mode = .lp4
        #expect(PlaylistFit(playlist: playlist, insertedDisc: nil).capacity == 14_400)

        playlist.mode = .sp
        playlist.entries.append(track("C", seconds: 2_000))
        fit = PlaylistFit(playlist: playlist, insertedDisc: nil)
        #expect(!fit.fits)
        #expect(fit.remaining == 3_600 - 4_040)
    }

    @Test("Eingelegte MD: ihre freie Zeit, ohne MD keine")
    func fitOnInsertedDisc() {
        let playlist = Playlist(name: "X", entries: [track("A", seconds: 600)], target: .inserted, mode: .lp2)
        #expect(PlaylistFit(playlist: playlist, insertedDisc: nil).capacity == 0)
        #expect(!PlaylistFit(playlist: playlist, insertedDisc: nil).fits)
        let fit = PlaylistFit(playlist: playlist, insertedDisc: disc(leftSeconds: 1_000))
        #expect(fit.capacity == 2_000)
        #expect(fit.fits)
    }

    @Test("Nummern zählen nur Titel, keine Notizen")
    func trackNumbers() {
        let a = track("A", seconds: 1), note = PlaylistEntry.note("x"), b = cdTrack(3)
        let playlist = Playlist(name: "X", entries: [a, note, b])
        #expect(playlist.trackNumber(of: a.id) == 1)
        #expect(playlist.trackNumber(of: note.id) == nil)
        #expect(playlist.trackNumber(of: b.id) == 2)
        #expect(PlaylistComposerView.trackNumbers(playlist) == [a.id: 1, b.id: 2])
    }

    // MARK: - Ziehen

    @Test("CD-Titel ziehen: Text hin und zurück, Unsinn wird abgelehnt")
    func cdDragText() {
        let drag = CDTrackDrag(discID: "ql_MdQxl5OUI7M7bWT0iwVCPhkc-", numbers: [5, 1])
        #expect(drag.text == "macminidisc-cd:ql_MdQxl5OUI7M7bWT0iwVCPhkc-/1,5")
        #expect(CDTrackDrag(text: drag.text) == drag)
        #expect(CDTrackDrag(text: "macminidisc-track:1,2") == nil)
        #expect(CDTrackDrag(text: "macminidisc-cd:/1") == nil)
        #expect(CDTrackDrag(text: "macminidisc-cd:abc/") == nil)
        #expect(CDTrackDrag(text: "macminidisc-cd:abc/0") == nil)
    }

    // MARK: - Speichern

    @Test("Speichern und wieder laden: Playlists, Reihenfolge, Ziel, Modus, Auswahl")
    func saveAndLoad() throws {
        let composer = PlaylistComposer(folder: composerFolder)
        #expect(composer.playlists.count == 1)
        composer.updateCurrent { $0.name = "Sommermix" }
        composer.insert([cdTrack(2), track("Abendrot", seconds: 252)])
        composer.addNote()
        composer.insert([cdTrack(1)], at: 0)
        let second = composer.newPlaylist()
        composer.updateCurrent {
            $0.target = .inserted
            $0.mode = .lp4
        }
        #expect(composer.playlists.map(\.name) == ["Sommermix", "Playlist 2"])
        composer.saveNow()

        let loaded = PlaylistComposer(folder: composerFolder)
        #expect(loaded.playlists == composer.playlists)
        #expect(loaded.current?.id == second)
        #expect(loaded.current?.target == .inserted)
        #expect(loaded.current?.mode == .lp4)
        let titles = loaded.playlists[0].entries.map(\.title)
        #expect(titles == ["Titel 1", "Titel 2", "Abendrot", String(localized: "Notiz")])
    }

    @Test("Unlesbare Datei bleibt liegen, die App fängt mit einer leeren Playlist an")
    func unreadableStore() throws {
        try FileManager.default.createDirectory(at: composerFolder, withIntermediateDirectories: true)
        try Data("kein JSON".utf8).write(to: composerFolder.appending(path: "Playlists.json"))
        let composer = PlaylistComposer(folder: composerFolder)
        #expect(composer.playlists.count == 1)
        let files = try FileManager.default.contentsOfDirectory(atPath: composerFolder.path(percentEncoded: false))
        #expect(files.contains { $0.hasPrefix("Playlists-unlesbar-") })
    }

    // MARK: - Einträge

    @Test("Verschieben, Entfernen, Umbenennen, Dauer einer Notiz")
    func editEntries() {
        let composer = PlaylistComposer(folder: composerFolder)
        let a = track("A", seconds: 10), b = track("B", seconds: 20), c = track("C", seconds: 30)
        composer.insert([a, b, c])
        composer.move(fromOffsets: IndexSet(integer: 2), toOffset: 0)
        #expect(composer.current?.entries.map(\.title) == ["C", "A", "B"])
        let note = composer.addNote(after: a.id)
        #expect(composer.current?.entries.map(\.id) == [c.id, a.id, note, b.id])
        composer.setDuration(note, 360)
        composer.setDuration(a.id, 1)
        #expect(composer.current?.noteDuration == 360)
        #expect(composer.current?.trackDuration == 60)
        composer.renameEntry(note, to: "was Langsames")
        composer.remove([a.id, c.id])
        #expect(composer.current?.entries.map(\.title) == ["was Langsames", "B"])
    }

    @Test("Letzte Playlist gelöscht: eine neue, leere kommt")
    func deleteLastPlaylist() {
        let composer = PlaylistComposer(folder: composerFolder)
        let first = composer.current!.id
        composer.insert([track("A", seconds: 10)])
        composer.deletePlaylist(first)
        #expect(composer.playlists.count == 1)
        #expect(composer.current?.id != first)
        #expect(composer.current?.entries.isEmpty == true)
    }

    @Test("Dateien hinzufügen: Name, Dauer, Stand; fehlt die Datei, sagt der Composer das")
    func addFiles() async throws {
        let composer = PlaylistComposer(folder: composerFolder)
        let url = try sine("Abendrot.wav", seconds: 1.5)
        let errors = await composer.addFiles([url, folder.appendingPathComponent("keine.txt")])
        #expect(errors.count == 1)
        let entry = try #require(composer.current?.entries.first)
        #expect(entry.title == "Abendrot")
        #expect(abs(entry.duration - 1.5) < 0.01)
        #expect(composer.status(of: entry) == .ready)
        #expect(composer.audioFile(for: entry) == url)

        try FileManager.default.removeItem(at: url)
        composer.refreshFiles()
        #expect(composer.status(of: entry) == .missingFile)
        #expect(!composer.isReady(entry))
    }

    // MARK: - Gesicherte CD-Titel

    @Test("CD-Titel: ohne CD „CD fehlt“, gesichert bereit; Aufräumen löscht nur, was keiner braucht")
    func savedCDTracks() throws {
        var composer = PlaylistComposer(folder: composerFolder)
        let kept = cdTrack(1), other = cdTrack(2)
        composer.insert([kept, other])
        #expect(composer.status(of: kept) == .needsCD)
        #expect(composer.audioFile(for: kept) == nil)

        // So, wie der Composer sie sichert, dazu ein Rest eines abgebrochenen Durchgangs.
        let keptFile = composer.audioURL(for: kept.cdKey!)
        let otherFile = composer.audioURL(for: other.cdKey!)
        let stray = composer.audioURL(for: CDTrackKey(discID: "xyz", number: 4))
        for file in [keptFile, otherFile, stray] {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data("m4a".utf8).write(to: file)
        }
        let partial = keptFile.deletingLastPathComponent().appending(path: "03.partial.m4a")
        try Data("halb".utf8).write(to: partial)
        #expect(keptFile.lastPathComponent == "01.m4a")
        composer.saveNow()

        composer = PlaylistComposer(folder: composerFolder)
        #expect(composer.status(of: kept) == .ready)
        #expect(composer.audioFile(for: kept) == keptFile)
        #expect(!FileManager.default.fileExists(atPath: stray.path(percentEncoded: false)))
        #expect(!FileManager.default.fileExists(atPath: stray.deletingLastPathComponent().path(percentEncoded: false)))
        #expect(!FileManager.default.fileExists(atPath: partial.path(percentEncoded: false)))

        composer.remove([other.id])
        #expect(!FileManager.default.fileExists(atPath: otherFile.path(percentEncoded: false)))
        #expect(FileManager.default.fileExists(atPath: keptFile.path(percentEncoded: false)))
        #expect(composer.status(of: other) == .needsCD)
    }

    @Test("Ein CD-Titel in zwei Playlists: Löschen der einen lässt die Datei")
    func sharedCDTrack() throws {
        let composer = PlaylistComposer(folder: composerFolder)
        let first = composer.current!.id
        composer.insert([cdTrack(7)])
        composer.newPlaylist()
        composer.insert([cdTrack(7)])
        let file = composer.audioURL(for: CDTrackKey(discID: "abc", number: 7))
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("m4a".utf8).write(to: file)
        composer.deletePlaylist(first)
        #expect(FileManager.default.fileExists(atPath: file.path(percentEncoded: false)))
    }

    @Test("Verlustfreie Kopie: Apple Lossless, Samples unverändert")
    func losslessCopy() throws {
        let source = try sine("titel.wav", seconds: 2)
        let destination = folder.appending(path: "CD/abc/01.m4a")
        try LosslessAudio.encode(from: source, to: destination)
        let file = try AVAudioFile(forReading: destination)
        let description = file.fileFormat.streamDescription.pointee
        #expect(description.mFormatID == kAudioFormatAppleLossless)
        #expect(file.length == 88_200)
        #expect(try samples(destination) == samples(source))
        let leftovers = try FileManager.default.contentsOfDirectory(atPath: destination.deletingLastPathComponent().path(percentEncoded: false))
        #expect(leftovers == ["01.m4a"])
    }

    // MARK: - In die Warteschlange

    @Test("In die Warteschlange: Reihenfolge der Playlist, Modus, ohne Notizen, Disc-Titel")
    func enqueue() async throws {
        let model = AppModel()
        let composer = model.composer
        let id = composer.newPlaylist()
        defer { composer.deletePlaylist(id) }
        let b = try sine("B.wav", seconds: 1), a = try sine("A.wav", seconds: 1)
        _ = await composer.addFiles([b, a])
        composer.addNote()
        composer.updateCurrent {
            $0.name = "Sommermix"
            $0.mode = .sp
        }
        let playlist = try #require(composer.current)
        let before = model.uploads.items.count

        let result = await model.enqueuePlaylist(playlist, discTitle: true, transfer: false)
        #expect(result == .success(2))
        let added = Array(model.uploads.items.dropFirst(before))
        defer { for item in added { model.uploads.remove(item.id) } }
        #expect(added.map(\.title) == ["B", "A"])
        #expect(added.allSatisfy { $0.mode == .sp && !$0.isReleased && !$0.isTemporaryCopy })
        let batch = try #require(model.cdBatches.last)
        #expect(batch.discTitle == "Sommermix")
        #expect(!batch.groupsOnUsedDisc)
        #expect(batch.itemIDs == Set(added.map(\.id)))
        model.cdBatches.removeAll { $0.id == batch.id }

        // Ohne Player geht „Übertragen“ nicht; eine fehlende Datei hält alles auf.
        #expect(await model.enqueuePlaylist(playlist, discTitle: false, transfer: true) == .failure(.cannotTransfer))
        try FileManager.default.removeItem(at: a)
        composer.refreshFiles()
        #expect(await model.enqueuePlaylist(playlist, discTitle: false, transfer: false) == .failure(.notReady))
        #expect(model.uploads.items.count == before + 2)
    }
}
