import Foundation
import Testing
@testable import AudioPipeline

@Suite("Ordner und Titelnummern")
struct AudioFolderTests {
    @Test("Titelnummer aus Text wie in ID3")
    func leadingNumber() {
        #expect(AudioMetadata.leadingNumber("3/12") == 3)
        #expect(AudioMetadata.leadingNumber("03") == 3)
        #expect(AudioMetadata.leadingNumber(" 7 ") == 7)
        #expect(AudioMetadata.leadingNumber("0") == nil)
        #expect(AudioMetadata.leadingNumber("A1") == nil)
        #expect(AudioMetadata.leadingNumber("") == nil)
    }

    @Test("Titelnummer aus dem iTunes-Atom")
    func iTunesNumber() {
        #expect(AudioMetadata.iTunesNumber(Data([0, 0, 0, 3, 0, 12, 0, 0])) == 3)
        #expect(AudioMetadata.iTunesNumber(Data([0, 0, 1, 2])) == 258)
        #expect(AudioMetadata.iTunesNumber(Data([0, 0, 0, 0, 0, 12])) == nil)
        #expect(AudioMetadata.iTunesNumber(Data([0, 0])) == nil)
    }

    @Test("Titel- und CD-Nummer aus einer M4A-Datei")
    func numbersFromFile() async throws {
        let audio = try TestAudio()
        defer { audio.cleanUp() }
        let url = try await audio.taggedM4A(title: "Lied", artist: "Band", track: 5, disc: 2)
        let metadata = try await AudioPipeline.metadata(of: url)
        #expect(metadata.trackNumber == 5)
        #expect(metadata.discNumber == 2)
        #expect(!metadata.isProtected)
    }

    @Test("Sortiername aus einer M4A-Datei")
    func sortNameFromFile() async throws {
        let audio = try TestAudio()
        defer { audio.cleanUp() }
        let url = try await audio.taggedM4A(title: "夜に駆ける", artist: "YOASOBI", titleSort: "ヨルニカケル")
        let metadata = try await AudioPipeline.metadata(of: url)
        #expect(metadata.title == "夜に駆ける")
        #expect(metadata.titleSort == "ヨルニカケル")
        #expect(metadata.trackTitles(.title) == ("ヨルニカケル", "夜に駆ける"))
    }

    @Test("Ohne Tags keine Nummer")
    func noNumbers() async throws {
        let audio = try TestAudio()
        defer { audio.cleanUp() }
        let metadata = try await AudioPipeline.metadata(of: try audio.sine(seconds: 0.2))
        #expect(metadata.trackNumber == nil)
        #expect(metadata.discNumber == nil)
    }

    @Test("Findet Audiodateien auch in Unterordnern, ohne versteckte und andere Dateien")
    func findsAudioFiles() throws {
        let audio = try TestAudio()
        defer { audio.cleanUp() }
        let cd2 = audio.folder.appendingPathComponent("CD 2", isDirectory: true)
        try FileManager.default.createDirectory(at: cd2, withIntermediateDirectories: true)
        _ = try audio.sine(seconds: 0.1, name: "01 Eins.caf")
        _ = try audio.sine(seconds: 0.1, name: "CD 2/01 Zwei.wav")
        _ = try audio.sine(seconds: 0.1, name: ".versteckt.caf")
        try Data("Liste".utf8).write(to: audio.folder.appendingPathComponent("cover.txt"))
        let names = AudioFolder.audioFiles(in: audio.folder).map(\.lastPathComponent).sorted()
        #expect(names == ["01 Eins.caf", "01 Zwei.wav"])
    }

    struct Entry {
        let url: URL
        let metadata: AudioMetadata
    }

    func entry(_ path: String, track: Int? = nil, disc: Int? = nil) -> Entry {
        let url = URL(fileURLWithPath: "/Album/" + path)
        return Entry(url: url, metadata: AudioMetadata(
            title: nil, artist: nil, album: nil, duration: 1, fileName: url.deletingPathExtension().lastPathComponent,
            trackNumber: track, discNumber: disc
        ))
    }

    func order(_ entries: [Entry]) -> [String] {
        AudioFolder.albumOrder(entries, url: \.url, metadata: \.metadata).map { $0.url.path.replacingOccurrences(of: "/Album/", with: "") }
    }

    @Test("Mit Titelnummern zählt die Nummer, nicht der Name")
    func byTrackNumber() {
        let entries = [entry("b.mp3", track: 1), entry("a.mp3", track: 3), entry("c.mp3", track: 2)]
        #expect(order(entries) == ["b.mp3", "c.mp3", "a.mp3"])
    }

    @Test("CD-Nummer vor Titelnummer")
    func byDiscNumber() {
        let entries = [entry("x.m4a", track: 1, disc: 2), entry("y.m4a", track: 2, disc: 1), entry("z.m4a", track: 1, disc: 1)]
        #expect(order(entries) == ["z.m4a", "y.m4a", "x.m4a"])
    }

    @Test("Fehlt eine Titelnummer, zählt der Dateiname wie im Finder")
    func byFileName() {
        let entries = [entry("10 Zehn.mp3", track: 1), entry("2 Zwei.mp3"), entry("1 Eins.mp3", track: 3)]
        #expect(order(entries) == ["1 Eins.mp3", "2 Zwei.mp3", "10 Zehn.mp3"])
    }

    @Test("Gleiche Nummern behalten die Reihenfolge der Namen")
    func stableForEqualNumbers() {
        let entries = [entry("b.mp3", track: 1), entry("a.mp3", track: 1)]
        #expect(order(entries) == ["a.mp3", "b.mp3"])
    }

    @Test("Dateien im Ordner zuerst, dann Unterordner nach Namen")
    func subfolders() {
        let entries = [
            entry("CD 10/a.mp3", track: 1), entry("CD 2/b.mp3", track: 2), entry("CD 2/a.mp3", track: 1),
            entry("bonus.mp3"),
        ]
        #expect(order(entries) == ["bonus.mp3", "CD 2/a.mp3", "CD 2/b.mp3", "CD 10/a.mp3"])
    }
}
