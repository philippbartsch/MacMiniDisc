import AudioCD
import AudioPipeline
import Foundation
import NetMDKit
import Testing
@testable import MacMiniDisc

/// Audio-CD in der App ohne Laufwerk: Einreihen mit fertigen Namen, Übertragen, während die CD
/// noch gelesen wird, Platz und Modusvorschlag, Ziehen aus dem Finder, Namen auf der CD-Seite.
@MainActor
@Suite("Audio-CD in der App")
final class AudioCDAppTests {
    let folder: URL
    let settingsName = "local.macminidisc.tests.\(UUID().uuidString)"

    init() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("MacMiniDiscTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    deinit {
        try? FileManager.default.removeItem(at: folder)
        UserDefaults.standard.removePersistentDomain(forName: settingsName)
        let file = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Preferences/\(settingsName).plist")
        try? FileManager.default.removeItem(at: file)
    }

    private func makeQueue() -> UploadQueue {
        UploadQueue(workFolder: folder.appendingPathComponent("Arbeit", isDirectory: true),
                    defaults: UserDefaults(suiteName: settingsName)!)
    }

    /// Ein eingelesener Titel, wie ihn die CD-Seite einreiht.
    private func cdItem(_ queue: UploadQueue, number: Int, title: String, artist: String? = "Die Lichter",
                        album: String? = "Nachtfahrt", template: TrackTitleTemplate = .title) throws -> UploadItem {
        let url = folder.appendingPathComponent("\(UUID().uuidString).wav")
        try Data("RIFF".utf8).write(to: url)
        let metadata = AudioMetadata(title: title, artist: artist, album: album, duration: 200,
                                     fileName: "\(number) \(title)", trackNumber: number, albumArtist: artist)
        return queue.makeItem(url: url, metadata: metadata, mode: .sp, template: template, isTemporaryCopy: true)
    }

    private func disc(leftSeconds: Int, trackCount: Int = 0) -> Disc {
        Disc(title: "", fullWidthTitle: "", writable: true, writeProtected: false,
             usedFrames: 0, totalFrames: 80 * 60 * 512, leftFrames: leftSeconds * 512, trackCount: trackCount, groups: [])
    }

    // MARK: - Einreihen

    @Test("Titel der CD: Name nach der Vorlage, ein Album für „Pro Album“, Kopie der App")
    func itemFromMetadata() throws {
        let queue = makeQueue()
        let plain = try cdItem(queue, number: 3, title: "Rastplatz")
        #expect(plain.title == "Rastplatz")
        #expect(plain.mode == .sp)
        #expect(plain.duration == 200)
        #expect(plain.isTemporaryCopy)
        #expect(plain.albumKey == LoudnessPlanner.albumKey(album: "Nachtfahrt", albumArtist: "Die Lichter"))

        let withArtist = try cdItem(queue, number: 3, title: "Rastplatz", template: .artistTitle)
        #expect(withArtist.title == "Die Lichter - Rastplatz")
        let fileName = try cdItem(queue, number: 3, title: "Rastplatz", template: .fileName)
        #expect(fileName.title == "3 Rastplatz")

        // Alle Titel einer CD landen im selben Album, ohne Album in keinem.
        let other = try cdItem(queue, number: 4, title: "Gegenverkehr")
        #expect(other.albumKey == plain.albumKey)
        let noAlbum = try cdItem(queue, number: 1, title: "Titel 1", album: nil)
        #expect(noAlbum.albumKey == nil)

        // Japanische Namen kommen wie bei Dateien in den vollbreiten Titel.
        let japanese = try cdItem(queue, number: 1, title: "夜行列車", artist: nil)
        #expect(japanese.fullWidthTitle == "夜行列車")
    }

    @Test("Nur die eben eingelesenen Titel freigeben")
    func releaseOnlyThese() throws {
        let queue = makeQueue()
        let other = try cdItem(queue, number: 9, title: "Datei")
        let a = try cdItem(queue, number: 1, title: "A"), b = try cdItem(queue, number: 2, title: "B")
        queue.append([other, a, b], release: false)
        queue.release([a.id, b.id])
        #expect(queue.heldItems.map(\.title) == ["Datei"])
        #expect(queue.nextJob()?.title == "A")
        #expect(queue.nextJob()?.title == "B")
        #expect(queue.nextJob()?.id == nil)
    }

    @Test("Angekündigte Titel werden freigegeben, danach wartet ein Titel auf „Übertragen“")
    func incomingAreReleased() throws {
        let queue = makeQueue()
        queue.expectIncoming(2)
        #expect(queue.appendIncoming(try cdItem(queue, number: 1, title: "A")))
        #expect(queue.incomingCount == 1)
        #expect(queue.appendIncoming(try cdItem(queue, number: 2, title: "B")))
        #expect(queue.incomingCount == 0)
        #expect(!queue.appendIncoming(try cdItem(queue, number: 3, title: "C")))
        #expect(queue.heldItems.map(\.title) == ["C"])

        // Nach einem Abbruch warten auch angekündigte Titel auf „Übertragen“.
        queue.expectIncoming(1)
        queue.cancel()
        #expect(queue.incomingCount == 0)
        #expect(!queue.appendIncoming(try cdItem(queue, number: 4, title: "D")))
    }

    @Test("Die Übertragung wartet auf Titel, die noch gelesen werden")
    func transferWaitsForIncoming() async throws {
        let queue = makeQueue()
        queue.expectIncoming(2)
        let first = try cdItem(queue, number: 1, title: "A")
        queue.appendIncoming(first)
        #expect(await queue.nextJobWaitingForIncoming()?.id == first.id)

        // Der zweite Titel kommt erst, während die Übertragung schon wartet.
        let second = try cdItem(queue, number: 2, title: "B")
        let waiting = Task { await queue.nextJobWaitingForIncoming()?.id }
        await Task.yield()
        queue.appendIncoming(second)
        #expect(await waiting.value == second.id)

        // Alles angekündigte ist da: Die Übertragung endet, statt zu warten.
        #expect(await queue.nextJobWaitingForIncoming() == nil)
    }

    @Test("Endet das Einlesen vorzeitig, endet auch die wartende Übertragung")
    func transferEndsWhenImportEnds() async throws {
        let queue = makeQueue()
        queue.expectIncoming(3)
        let waiting = Task { await queue.nextJobWaitingForIncoming()?.id }
        await Task.yield()
        queue.expectIncoming(0)
        #expect(await waiting.value == nil)
    }

    @Test("Die Kopie eines Titels der CD wird beim Entfernen gelöscht, eine Datei des Mac nicht")
    func temporaryCopyIsRemoved() throws {
        let queue = makeQueue()
        let copy = try cdItem(queue, number: 1, title: "A")
        let ownFile = folder.appendingPathComponent("eigene.wav")
        try Data("RIFF".utf8).write(to: ownFile)
        let own = UploadItem(id: UUID(), url: ownFile, title: "Eigene", duration: 60, mode: .sp)
        queue.append([copy, own], release: false)
        queue.remove(copy.id)
        queue.remove(own.id)
        #expect(!FileManager.default.fileExists(atPath: copy.url.path))
        #expect(FileManager.default.fileExists(atPath: ownFile.path))
    }

    // MARK: - Platz

    @Test("Passt die Auswahl nicht, schlägt die CD-Seite den nächsten Modus vor, in dem sie passt")
    func fitSuggestsMode() {
        let tenMinutes = disc(leftSeconds: 600)
        let fits = CDFit.make(disc: tenMinutes, pending: [], selected: [240, 240], mode: .sp)
        #expect(fits.fits)
        #expect(fits.suggestion == nil)

        let lp2 = CDFit.make(disc: tenMinutes, pending: [], selected: Array(repeating: 240, count: 4), mode: .sp)
        #expect(!lp2.fits)
        #expect(lp2.suggestion == .lp2)

        let lp4 = CDFit.make(disc: tenMinutes, pending: [], selected: Array(repeating: 240, count: 9), mode: .sp)
        #expect(lp4.suggestion == .lp4)

        let never = CDFit.make(disc: tenMinutes, pending: [], selected: Array(repeating: 240, count: 12), mode: .sp)
        #expect(!never.fits)
        #expect(never.suggestion == nil)

        // Die Warteschlange zählt mit.
        let withQueue = CDFit.make(disc: tenMinutes, pending: [(400, .pcm)], selected: [240], mode: .sp)
        #expect(!withQueue.fits)
        #expect(withQueue.suggestion == .lp2)

        let nothing = CDFit.make(disc: tenMinutes, pending: [], selected: [], mode: .sp)
        #expect(nothing.space == nil)
        #expect(!nothing.fits)
    }

    // MARK: - Disc-Titel

    @Test("Disc-Titel aus Interpret und Album, ohne Interpret nur das Album")
    func discTitle() {
        #expect(CDBatch(album: "Nachtfahrt", artist: "Die Lichter", setsNames: true).discTitle == "Die Lichter - Nachtfahrt")
        #expect(CDBatch(album: "Nachtfahrt", artist: "", setsNames: true).discTitle == "Nachtfahrt")
    }

    // MARK: - Ziehen aus dem Finder

    @Test("Das CD-Symbol nimmt die ganze CD, Titel daraus nur diese, andere Dateien bleiben Dateien")
    func dropFromFinder() {
        let root = URL(filePath: "/Volumes/Nachtfahrt", directoryHint: .isDirectory)
        let other = URL(filePath: "/Users/test/Musik/Lied.mp3")

        let whole = CDDrop(urls: [URL(filePath: "/Volumes/Nachtfahrt/"), other], volumeURL: root)
        #expect(whole.wholeCD)
        #expect(whole.rest == [other])

        let tracks = CDDrop(urls: [root.appending(path: "3 Rastplatz.aiff"), root.appending(path: "10 Ankunft.aiff"),
                                   root.appending(path: ".TOC.plist"), other], volumeURL: root)
        #expect(!tracks.wholeCD)
        #expect(tracks.numbers == [3, 10])
        #expect(tracks.rest.count == 2)

        // Ein Ordner mit ähnlichem Namen gehört nicht zur CD.
        let similar = CDDrop(urls: [URL(filePath: "/Volumes/Nachtfahrt 2/1 Abfahrt.aiff")], volumeURL: root)
        #expect(similar.isEmpty)
    }

    // MARK: - Namen auf der CD-Seite

    @Test("Namen einer späteren Quelle ersetzen nichts, was von Hand geändert wurde")
    func namesKeepManualEdits() {
        let cd = AudioCDModel()
        cd.tracks = [AudioCDModel.Track(number: 1, title: "", sectors: 75 * 200, hasPreEmphasis: false),
                     AudioCDModel.Track(number: 2, title: "", sectors: 75 * 180, hasPreEmphasis: false)]
        #expect(cd.displayTitle(cd.tracks[0]) == String(localized: "Titel 1"))

        cd.apply(CDNames(album: "Nachtfahrt", artist: "Die Lichter",
                         tracks: [1: .init(title: "Abfahrt"), 2: .init(title: "Tunnelblick", artist: "Gast")],
                         source: .cdText))
        #expect(cd.album == "Nachtfahrt")
        #expect(cd.tracks.map(\.title) == ["Abfahrt", "Tunnelblick"])
        #expect(cd.tracks.map(\.artist) == ["", "Gast"])
        #expect(cd.namesSource == .cdText)

        cd.tracks[0].title = "Mein Name"
        cd.markEdited()
        cd.apply(CDNames(album: "Anderes Album", artist: "", tracks: [1: .init(title: "Fremd")], source: .musicBrainz))
        #expect(cd.album == "Nachtfahrt")
        #expect(cd.tracks[0].title == "Mein Name")
        #expect(cd.namesSource == .manual)
    }

    @Test("Auswahl und Spielzeit der gewählten Titel")
    func selection() {
        let cd = AudioCDModel()
        cd.tracks = (1...3).map { AudioCDModel.Track(number: $0, title: "", sectors: 75 * 60, hasPreEmphasis: false) }
        #expect(cd.selectedTracks.count == 3)
        cd.setSelected(2, false)
        #expect(cd.selectedTracks.map(\.number) == [1, 3])
        #expect(cd.selectedDuration == 120)
        #expect(cd.totalDuration == 180)
        cd.selectAll(false)
        #expect(cd.selectedTracks.isEmpty)
        cd.selectAll(true)
        #expect(cd.selectedTracks.count == 3)
    }

    @Test("CD-Text gilt vor MusicBrainz und den Dateinamen; eine gewählte Ausgabe gilt immer")
    func namesByRank() {
        let cd = AudioCDModel()
        cd.tracks = [AudioCDModel.Track(number: 1, title: "", sectors: 75 * 200, hasPreEmphasis: false)]
        cd.apply(CDNames(album: "Datei", tracks: [1: .init(title: "1 Datei")], source: .volume))
        cd.apply(CDNames(album: "CD-Text", tracks: [1: .init(title: "Text")], source: .cdText))
        #expect(cd.album == "CD-Text")
        #expect(cd.namesSource == .cdText)
        cd.apply(CDNames(album: "Datenbank", tracks: [1: .init(title: "MB")], source: .musicBrainz))
        cd.apply(CDNames(album: "Datei", tracks: [1: .init(title: "1 Datei")], source: .volume))
        #expect(cd.album == "CD-Text")
        #expect(cd.tracks[0].title == "Text")
        cd.apply(CDNames(album: "Datenbank", tracks: [1: .init(title: "MB")], source: .musicBrainz), force: true)
        #expect(cd.album == "Datenbank")
        #expect(cd.namesSource == .musicBrainz)
    }

    @Test("Ausgaben von MusicBrainz: die erste gilt, eine andere wählbar, auch nach Änderungen von Hand")
    func releases() {
        let cd = AudioCDModel()
        cd.tracks = [1, 2].map { AudioCDModel.Track(number: $0, title: "", sectors: 75 * 200, hasPreEmphasis: false) }
        let files = CDNames(album: "Pornography", tracks: [1: .init(title: "1 One"), 2: .init(title: "2 Two")], source: .volume)
        cd.apply(files)
        func release(_ id: String, _ album: String, _ titles: [String]) -> MusicBrainzRelease {
            let tracks = Dictionary(uniqueKeysWithValues: titles.enumerated().map { ($0 + 1, CDNames.Track(title: $1)) })
            return MusicBrainzRelease(id: id, title: album, artist: "The Cure", date: "1982", country: "GB",
                                      names: CDNames(album: album, artist: "The Cure", tracks: tracks, source: .musicBrainz))
        }
        // Die zweite Ausgabe kennt nur einen Titel; der zweite bleibt der Dateiname.
        let found = [release("a", "Pornography", ["One Hundred Years", "A Short Term Effect"]),
                     release("b", "Pornography (Deluxe)", ["One Hundred Years (Remaster)"])]
        cd.takeReleases(found, fileNames: files, cdText: nil)
        #expect(cd.selectedReleaseID == "a")
        #expect(cd.namesSource == .musicBrainz)
        #expect(cd.artist == "The Cure")
        #expect(cd.tracks.map(\.title) == ["One Hundred Years", "A Short Term Effect"])

        cd.tracks[0].title = "Von Hand"
        cd.markEdited()
        cd.chooseRelease("b")
        #expect(cd.selectedReleaseID == "b")
        #expect(cd.album == "Pornography (Deluxe)")
        #expect(cd.tracks[0].title == "One Hundred Years (Remaster)")
        #expect(cd.namesSource == .musicBrainz)

        // CD-Text nur mit Album: Das Album bleibt, die Titel kommen von MusicBrainz.
        let other = AudioCDModel()
        other.tracks = cd.tracks.map { var track = $0; track.title = ""; return track }
        let text = CDNames(album: "PORNOGRAPHY", source: .cdText)
        other.apply(text)
        other.takeReleases(found, fileNames: files, cdText: text)
        #expect(other.album == "PORNOGRAPHY")
        #expect(other.tracks.map(\.title) == ["One Hundred Years", "A Short Term Effect"])
        #expect(other.namesSource == .cdText)

        #expect(CDSummary.release(found[0]) == "Pornography – The Cure · 1982 · GB")
        var double = found[0]
        double.medium = 2
        double.mediumCount = 2
        double.date = ""
        #expect(CDSummary.release(double).hasSuffix("The Cure · GB · CD 2 von 2"))
    }

    @Test("Cover: das der gewählten Ausgabe, hat sie keins, das der ersten mit Cover")
    func coverRelease() {
        let names = CDNames(album: "Pornography", source: .musicBrainz)
        func release(_ id: String, cover: Bool) -> MusicBrainzRelease {
            MusicBrainzRelease(id: id, title: "Pornography", artist: "The Cure", names: names, hasFrontCover: cover)
        }
        let found = [release("a", cover: false), release("b", cover: true), release("c", cover: true)]
        #expect(AudioCDModel.coverRelease(in: found, selected: "a")?.id == "b")
        #expect(AudioCDModel.coverRelease(in: found, selected: "c")?.id == "c")
        #expect(AudioCDModel.coverRelease(in: found, selected: nil)?.id == "b")
        #expect(AudioCDModel.coverRelease(in: [release("a", cover: false)], selected: "a") == nil)
        #expect(AudioCDModel.coverRelease(in: [], selected: nil) == nil)
    }

    @Test("CD-Text mit allen Titeln gilt weiter, wenn MusicBrainz des Covers wegen antwortet")
    func cdTextBeforeMusicBrainz() {
        let cd = AudioCDModel()
        cd.tracks = [1, 2].map { AudioCDModel.Track(number: $0, title: "", sectors: 75 * 200, hasPreEmphasis: false) }
        let files = CDNames(album: "Audio CD", tracks: [1: .init(title: "1 Track"), 2: .init(title: "2 Track")], source: .volume)
        let text = CDNames(album: "PORNOGRAPHY", artist: "THE CURE",
                           tracks: [1: .init(title: "ONE HUNDRED YEARS"), 2: .init(title: "A SHORT TERM EFFECT")], source: .cdText)
        cd.apply(files)
        cd.apply(text.filled(from: files))
        let release = MusicBrainzRelease(
            id: "a", title: "Pornography", artist: "The Cure",
            names: CDNames(album: "Pornography", artist: "The Cure",
                           tracks: [1: .init(title: "One Hundred Years"), 2: .init(title: "A Short Term Effect")], source: .musicBrainz))
        cd.takeReleases([release], fileNames: files, cdText: text)
        #expect(cd.album == "PORNOGRAPHY")
        #expect(cd.tracks.map(\.title) == ["ONE HUNDRED YEARS", "A SHORT TERM EFFECT"])
        #expect(cd.namesSource == .cdText)
        #expect(cd.selectedReleaseID == "a")
        #expect(cd.cover == nil)
    }

    @Test("Sound Group je Aufnahmemodus: Titelgrenzen von der CD landen auf ihren Vielfachen")
    func soundGroups() {
        #expect(RecordingMode.sp.samplesPerSoundGroup == 512)
        #expect(RecordingMode.lp2.samplesPerSoundGroup == 1024)
        #expect(RecordingMode.lp4.samplesPerSoundGroup == 2048)
    }
}
