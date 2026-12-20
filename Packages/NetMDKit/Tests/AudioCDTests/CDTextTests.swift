import Foundation
import Testing
@testable import AudioCD

/// Baut CD-Text wie ein Brennprogramm: Texte je Typ hintereinander, in Pakete zu 12 Byte
/// geschnitten, mit Kopf, Größenangaben und Prüfsumme.
enum CDTextBuilder {
    /// `texts[type]` = Texte für Titel 0 (Album), 1, 2, …
    static func data(_ texts: [UInt8: [[UInt8]]], charset: UInt8 = 0x00, lastTrack: Int,
                     doubleByte: Bool = false, block: UInt8 = 0, breakCRC: Set<Int> = []) -> Data {
        var packs: [[UInt8]] = []
        var sequence: UInt8 = 0
        let terminator: [UInt8] = doubleByte ? [0, 0] : [0]
        for type in texts.keys.sorted() {
            var stream: [UInt8] = []
            var owners: [Int] = []   // Titelnummer je Byte im Strom
            for (track, text) in texts[type]!.enumerated() {
                stream += text + terminator
                owners += Array(repeating: track, count: text.count + terminator.count)
            }
            while stream.count % 12 != 0 { stream.append(0); owners.append(owners.last ?? 0) }
            for start in stride(from: 0, to: stream.count, by: 12) {
                let track = owners[start]
                let position = owners[..<start].reversed().prefix { $0 == track }.count
                var pack: [UInt8] = [type, UInt8(track), sequence,
                                     (doubleByte ? 0x80 : 0) | block << 4 | UInt8(min(position, 15))]
                pack += stream[start ..< start + 12]
                packs.append(pack)
                sequence &+= 1
            }
        }
        // Größenangaben (0x8F): Zeichensatz, erster und letzter Titel, Anzahl Pakete je Typ.
        var info = [UInt8](repeating: 0, count: 36)
        info[0] = charset
        info[1] = 1
        info[2] = UInt8(lastTrack)
        for (index, type) in (UInt8(0x80)...UInt8(0x8F)).enumerated() {
            info[4 + index] = UInt8(packs.filter { $0[0] == type }.count + (type == 0x8F ? 3 : 0))
        }
        for part in 0..<3 {
            packs.append([0x8F, UInt8(part), sequence, block << 4] + info[part * 12 ..< part * 12 + 12])
            sequence &+= 1
        }
        var bytes: [UInt8] = []
        for (index, pack) in packs.enumerated() {
            var crc = CDText.crc(pack[0..<16])
            if breakCRC.contains(index) { crc ^= 0x5555 }
            bytes += pack + [UInt8(crc >> 8), UInt8(crc & 0xFF)]
        }
        let length = bytes.count + 2
        return Data([UInt8(length >> 8), UInt8(length & 0xFF), 0, 0] + bytes)
    }

    static func latin1(_ text: String) -> [UInt8] { Array(text.data(using: .isoLatin1)!) }
}

@Suite("CD-Text")
struct CDTextTests {
    @Test("Die CD der Probe hat keinen CD-Text: nur der Kopf")
    func probeHasNone() throws {
        let data = try Fixture.data("pornography-toc-05-leer.bin")
        #expect(data == Data([0x00, 0x02, 0x00, 0x00]))
        #expect(CDText(data: data) == nil)
    }

    @Test("Album, Interpret und Titel in ISO-8859-1, auch über mehrere Pakete")
    func latin1() throws {
        let titles = ["Nachtfahrt", "Abfahrt", "Tunnelblick über der Stadt bei Nacht", "Grenzübergang"]
        let performers = ["Die Lichter", "Die Lichter", "Die Lichter feat. Möwe", "Die Lichter"]
        let data = CDTextBuilder.data([0x80: titles.map(CDTextBuilder.latin1), 0x81: performers.map(CDTextBuilder.latin1)],
                                      lastTrack: 3)
        let text = try #require(CDText(data: data))
        #expect(text.charset == .isoLatin1)
        #expect(text.album == "Nachtfahrt")
        #expect(text.artist == "Die Lichter")
        #expect(text.titles == [0: "Nachtfahrt", 1: "Abfahrt", 2: "Tunnelblick über der Stadt bei Nacht", 3: "Grenzübergang"])

        let names = text.names
        #expect(names.source == .cdText)
        #expect(names.album == "Nachtfahrt")
        #expect(names.tracks[2] == CDNames.Track(title: "Tunnelblick über der Stadt bei Nacht", artist: "Die Lichter feat. Möwe"))
        // Der Albuminterpret steht nicht noch einmal bei jedem Titel.
        #expect(names.tracks[1] == CDNames.Track(title: "Abfahrt"))
    }

    @Test("TAB heißt „wie beim vorigen Titel“")
    func tabRepeats() throws {
        let performers: [[UInt8]] = [CDTextBuilder.latin1("Verschiedene"), CDTextBuilder.latin1("Anna"), [0x09], [0x09],
                                     CDTextBuilder.latin1("Bert")]
        let titles = ["Sampler", "Eins", "Zwei", "Drei", "Vier"].map(CDTextBuilder.latin1)
        let text = try #require(CDText(data: CDTextBuilder.data([0x80: titles, 0x81: performers], lastTrack: 4)))
        #expect(text.performers == [0: "Verschiedene", 1: "Anna", 2: "Anna", 3: "Anna", 4: "Bert"])
        #expect(text.names.tracks[3]?.artist == "Anna")
    }

    @Test("MS-JIS (Shift-JIS, Doppelbyte) wird zu japanischem Text")
    func msJIS() throws {
        func sjis(_ text: String) -> [UInt8] { Array(text.data(using: .shiftJIS)!) }
        let titles = ["夜行列車", "トンネル", "夜明け"].map(sjis)
        let performers = [sjis("ひかり"), [0x09, 0x09], [0x09, 0x09]]
        let data = CDTextBuilder.data([0x80: titles, 0x81: performers], charset: 0x80, lastTrack: 2, doubleByte: true)
        let text = try #require(CDText(data: data))
        #expect(text.charset == .msJIS)
        #expect(text.album == "夜行列車")
        #expect(text.titles[1] == "トンネル")
        #expect(text.titles[2] == "夜明け")
        #expect(text.performers[2] == "ひかり")
    }

    @Test("Pakete mit falscher Prüfsumme fallen weg, andere Blöcke (Sprachen) zählen nicht")
    func crcAndBlocks() throws {
        let titles = ["Album", "Eins", "Zwei"].map(CDTextBuilder.latin1)
        // Paket 1 trägt „Zwei“ (Album\0Eins\0 sind 11 Byte, das 2. Paket beginnt mit „wei“).
        let broken = CDTextBuilder.data([0x80: titles], lastTrack: 2, breakCRC: [1])
        let text = try #require(CDText(data: broken))
        #expect(text.titles[0] == "Album")
        #expect(text.titles[2] == nil)

        let otherBlock = CDTextBuilder.data([0x80: titles], lastTrack: 2, block: 1)
        #expect(CDText(data: otherBlock) == nil)
    }

    @Test("Prüfsumme wie in der Norm: CRC-16/CCITT, invertiert")
    func crc() {
        // CRC-16/XMODEM von „123456789“ ist 0x31C3; gespeichert wird das Komplement.
        #expect(CDText.crc(Array("123456789".utf8)[...]) == ~UInt16(0x31C3))
    }

    @Test("Ohne Prüfsummen vom Laufwerk gelten alle Pakete")
    func driveWithoutCRC() throws {
        var bytes = [UInt8](CDTextBuilder.data([0x80: ["Album", "Eins"].map(CDTextBuilder.latin1)], lastTrack: 1))
        for start in stride(from: 4, to: bytes.count, by: 18) {
            bytes[start + 16] = 0
            bytes[start + 17] = 0
        }
        let text = try #require(CDText(data: Data(bytes)))
        #expect(text.titles == [0: "Album", 1: "Eins"])
    }

    @Test("Die ioctl-Nummer ist DKIOCCDREADTOC")
    func request() {
        #expect(CDText.readTOCRequest == 0xC018_6464)
    }

    @Test("Fehlende Namen kommen aus einer schwächeren Quelle, die Herkunft bleibt")
    func filled() {
        let cdText = CDNames(album: "Nachtfahrt", artist: "", tracks: [1: .init(title: "Abfahrt")], source: .cdText)
        let volume = CDNames(album: "Nachtfahrt (Remaster)", artist: "Die Lichter",
                             tracks: [1: .init(title: "1 Abfahrt"), 2: .init(title: "Tunnelblick")], source: .volume)
        let merged = cdText.filled(from: volume)
        #expect(merged.source == .cdText)
        #expect(merged.album == "Nachtfahrt")
        #expect(merged.artist == "Die Lichter")
        #expect(merged.tracks[1]?.title == "Abfahrt")
        #expect(merged.tracks[2]?.title == "Tunnelblick")
        #expect(CDNames.Source.allCases.sorted { $0.rank < $1.rank } == [.volume, .musicBrainz, .cdText, .manual])
    }
}
