import Foundation
import Testing
@testable import AudioCD

/// Testdaten aus der Probe vom 18.12.2026: „Pornography“ (8 Titel) im externen Laufwerk.
enum Fixture {
    static func url(_ name: String) throws -> URL {
        try #require(Bundle.module.url(forResource: name, withExtension: nil, subdirectory: "Fixtures"))
    }

    static func data(_ name: String) throws -> Data {
        try Data(contentsOf: url(name))
    }

    /// Startadressen laut `.TOC.plist` (Sektoren ab 00:00:00) und Lead-out.
    static let starts = [183, 30203, 49900, 70405, 95123, 123245, 146093, 166123]
    static let leadout = 195183
}

@Suite("Inhaltsverzeichnis der CD")
struct CDTOCTests {
    @Test(".TOC.plist aus dem cddafs-Volume")
    func plist() throws {
        let toc = try CDTOC(plist: Fixture.data("pornography-TOC.plist"))
        #expect(toc.tracks.map(\.number) == Array(1...8))
        #expect(toc.tracks.map(\.start) == Fixture.starts)
        #expect(toc.leadouts == [1: Fixture.leadout])
        #expect(toc.audioTracks.count == 8)
        #expect(toc.tracks.allSatisfy { !$0.hasPreEmphasis })
        // Titel 1 dauert bis zum Start von Titel 2: 30 020 Sektoren, genau die Länge der AIFF-Datei.
        #expect(toc.sectors(of: toc.tracks[0]) == 30020)
        #expect(toc.sectors(of: toc.tracks[7]) == 29060)
        // Alle Titel zusammen reichen lückenlos vom ersten Start bis zum Lead-out.
        #expect(toc.audioTracks.reduce(0) { $0 + toc.sectors(of: $1) } == Fixture.leadout - Fixture.starts[0])
        #expect(abs(toc.audioDuration - 2600) < 0.01)
    }

    @Test("Rohdaten von DKIOCCDREADTOC, Format 0x02")
    func fullTOC() throws {
        let raw = try CDTOC(fullTOC: Fixture.data("pornography-toc-02.bin"))
        let plist = try CDTOC(plist: Fixture.data("pornography-TOC.plist"))
        #expect(raw == plist)
        #expect(raw.tracks.map(\.start) == Fixture.starts)
    }

    @Test("Plist ohne Rohdaten: aus „Sessions“")
    func plistWithoutRawData() throws {
        var root = try #require(PropertyListSerialization.propertyList(
            from: Fixture.data("pornography-TOC.plist"), format: nil) as? [String: Any])
        root["Format 0x02 TOC Data"] = nil
        let data = try PropertyListSerialization.data(fromPropertyList: root, format: .xml, options: 0)
        let toc = try CDTOC(plist: data)
        #expect(toc.tracks.map(\.start) == Fixture.starts)
        #expect(toc.leadouts == [1: Fixture.leadout])
    }

    @Test("Datentrack und Pre-Emphasis aus den Control-Bits")
    func controlBits() throws {
        // Enhanced CD: zwei Audiotitel in Sitzung 1, Datentrack in Sitzung 2; Titel 2 mit Pre-Emphasis.
        func descriptor(_ session: UInt8, _ control: UInt8, _ point: UInt8, _ m: UInt8, _ s: UInt8, _ f: UInt8) -> [UInt8] {
            [session, 0x10 | control, 0, point, 0, 0, 0, 0, m, s, f]
        }
        var body: [UInt8] = [1, 2]
        body += descriptor(1, 0, 0xA0, 1, 0, 0)
        body += descriptor(1, 0, 0xA1, 2, 0, 0)
        body += descriptor(1, 0, 0xA2, 10, 0, 0)
        body += descriptor(1, 0, 1, 0, 2, 0)
        body += descriptor(1, 1, 2, 5, 0, 0)
        body += descriptor(2, 4, 0xA2, 20, 0, 0)
        body += descriptor(2, 4, 3, 12, 34, 0)
        let data = Data([UInt8(body.count >> 8), UInt8(body.count & 0xFF)] + body)
        let toc = try CDTOC(fullTOC: data)
        #expect(toc.tracks.map(\.number) == [1, 2, 3])
        #expect(toc.tracks.map(\.isData) == [false, false, true])
        #expect(toc.tracks.map(\.hasPreEmphasis) == [false, true, false])
        #expect(toc.audioTracks.map(\.number) == [1, 2])
        // Der letzte Audiotitel endet am Lead-out seiner Sitzung, nicht am Datentrack.
        #expect(toc.sectors(of: toc.tracks[1]) == 10 * 60 * 75 - 5 * 60 * 75)
        #expect(toc.leadouts == [1: 45000, 2: 90000])
    }

    @Test("Kaputte Daten werden abgelehnt")
    func invalid() {
        #expect(throws: CDTOCError.self) { try CDTOC(plist: Data("kein plist".utf8)) }
        #expect(throws: CDTOCError.self) { try CDTOC(fullTOC: Data([0, 2])) }
        #expect(throws: CDTOCError.self) { try CDTOC(fullTOC: Fixture.data("pornography-toc-05-leer.bin")) }
    }
}

@Suite("cddafs-Volume")
struct CDVolumeTests {
    @Test("Dateien nach Titelnummer")
    func files() {
        let folder = URL(filePath: "/Volumes/Pornography")
        let files = CDVolumeContent.trackFiles(
            [".TOC.plist", "1 One Hundred Years.aiff", "10 Zehn.aiff", "2 A Short Term Effect.aiff", "Notiz.txt"],
            in: folder)
        #expect(files.keys.sorted() == [1, 2, 10])
        #expect(files[2]?.lastPathComponent == "2 A Short Term Effect.aiff")
    }

    @Test("Namen aus Volume und Dateien, Platzhalter von macOS zählen nicht")
    func names() {
        let folder = URL(filePath: "/Volumes/X")
        let known = CDVolumeContent.volumeNames(volume: "Pornography", files: [
            1: folder.appending(path: "1 One Hundred Years.aiff"),
            3: folder.appending(path: "3 The Hanging Garden.aiff"),
        ])
        #expect(known.album == "Pornography")
        #expect(known.tracks[1]?.title == "One Hundred Years")
        #expect(known.tracks[3]?.title == "The Hanging Garden")
        #expect(known.source == .volume)

        let unknown = CDVolumeContent.volumeNames(volume: "Audio CD", files: [
            1: folder.appending(path: "1 Audio Track.aiff"),
            2: folder.appending(path: "2 Audiotitel.aiff"),
        ])
        #expect(unknown.album.isEmpty)
        #expect(unknown.tracks.isEmpty)
        #expect(unknown.isEmpty)
    }

    @Test("Volume aus der Beschreibung von DiskArbitration")
    func diskDescription() {
        let url = URL(filePath: "/Volumes/Pornography")
        let audio: [CFString: Any] = [
            "DAVolumeKind" as CFString: "cddafs", "DAVolumePath" as CFString: url, "DAVolumeName" as CFString: "Pornography",
        ]
        #expect(CDMonitor.volume(bsdName: "disk4", description: audio)
            == CDVolume(bsdName: "disk4", url: url, name: "Pornography"))
        // Noch nicht eingebunden oder keine Audio-CD.
        #expect(CDMonitor.volume(bsdName: "disk4", description: ["DAVolumeKind" as CFString: "cddafs"]) == nil)
        #expect(CDMonitor.volume(bsdName: "disk5", description: [
            "DAVolumeKind" as CFString: "cd9660", "DAVolumePath" as CFString: url,
        ]) == nil)
    }

    @Test("Laufwerk aus Hersteller und Modell, Leerzeichen am Rand weg")
    func driveName() {
        let url = URL(filePath: "/Volumes/Pornography")
        var audio: [CFString: Any] = [
            "DAVolumeKind" as CFString: "cddafs", "DAVolumePath" as CFString: url, "DAVolumeName" as CFString: "Pornography",
            "DADeviceVendor" as CFString: "Apple   ", "DADeviceModel" as CFString: " SuperDrive ",
        ]
        #expect(CDMonitor.volume(bsdName: "disk4", description: audio)?.drive == "Apple SuperDrive")
        audio["DADeviceVendor" as CFString] = "   "
        #expect(CDMonitor.volume(bsdName: "disk4", description: audio)?.drive == "SuperDrive")
        audio["DADeviceModel" as CFString] = nil
        #expect(CDMonitor.volume(bsdName: "disk4", description: audio)?.drive == nil)
    }

    @Test("Nur der oberste Ordner einer eingebundenen Audio-CD gilt als CD")
    func audioCDRoot() throws {
        #expect(!CDVolume.isAudioCDRoot(URL(filePath: "/")))
        #expect(!CDVolume.isAudioCDRoot(FileManager.default.temporaryDirectory))
        #expect(!CDVolume.isAudioCDRoot(try #require(URL(string: "https://example.org/"))))
        #expect(!CDVolume.isAudioCDRoot(URL(filePath: "/Volumes/gibt es nicht")))
    }

    @Test("Verweigert macOS den Zugriff auf die CD, heißt der Fehler so")
    func accessDenied() throws {
        let denied = NSError(domain: NSCocoaErrorDomain, code: NSFileReadNoPermissionError)
        #expect(CDTOCError.reading(denied) == .accessDenied)
        let posix = NSError(domain: NSCocoaErrorDomain, code: NSFileReadUnknownError,
                            userInfo: [NSUnderlyingErrorKey: NSError(domain: NSPOSIXErrorDomain, code: Int(EPERM))])
        #expect(CDTOCError.reading(posix) == .accessDenied)
        let missing = NSError(domain: NSCocoaErrorDomain, code: NSFileReadNoSuchFileError)
        #expect(CDTOCError.reading(missing) != .accessDenied)

        // Wie mit einer echten Datei ohne Leserecht.
        let folder = FileManager.default.temporaryDirectory.appending(path: "AudioCDTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let toc = folder.appending(path: ".TOC.plist")
        try Data(contentsOf: Fixture.url("pornography-TOC.plist")).write(to: toc)
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: toc.path(percentEncoded: false))
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: toc.path(percentEncoded: false)) }
        #expect(throws: CDTOCError.accessDenied) {
            try CDVolumeContent.read(CDVolume(bsdName: "disk9", url: folder, name: "Test"))
        }
    }
}
