// CD-Text einer Audio-CD: Namen von Album, Interpret und Titeln, wie sie auf der CD stehen.
//
// Gelesen wird mit DKIOCCDREADTOC, Format 0x05, direkt vom Laufwerk (`/dev/rdiskN`, nur lesend).
// Die Antwort hat 4 Byte Kopf (2 Byte Länge ohne das Längenfeld, 2 Byte reserviert), danach
// Pakete zu 18 Byte:
//
//   0      Pakettyp: 0x80 Titel (Titel 0 = Album), 0x81 Interpret, … 0x8F Größenangaben
//   1      Titelnummer des ersten Zeichens im Paket (Bit 7: Erweiterung)
//   2      laufende Nummer
//   3      Bit 7: Doppelbyte-Zeichen, Bit 4–6: Block (Sprache), Bit 0–3: Zeichenposition
//   4–15   12 Byte Text
//   16–17  CRC-16 (CCITT, invertiert)
//
// Die Texte eines Typs stehen hintereinander, jeder mit 0x00 (bei Doppelbyte 0x00 0x00) am Ende,
// für Titel 0 (Album), 1, 2, … Ein TAB (bei Doppelbyte zwei) heißt „wie beim vorigen Titel“. Den
// Zeichensatz nennt das erste Paket vom Typ 0x8F: 0x00 ISO-8859-1, 0x01 ASCII, 0x80 MS-JIS.
// Gelesen wird Block 0, die erste Sprache.

import Foundation

public struct CDText: Equatable, Sendable {
    public enum Charset: UInt8, Sendable {
        case isoLatin1 = 0x00
        case ascii = 0x01
        case msJIS = 0x80
    }

    public var charset: Charset
    /// Titel (0 = Album) nach Nummer.
    public var titles: [Int: String]
    /// Interpreten (0 = Albuminterpret) nach Nummer.
    public var performers: [Int: String]

    public var album: String { titles[0] ?? "" }
    public var artist: String { performers[0] ?? "" }

    /// Als Namen für die CD-Seite.
    public var names: CDNames {
        var tracks: [Int: CDNames.Track] = [:]
        for number in Set(titles.keys).union(performers.keys) where number > 0 {
            let performer = performers[number] ?? ""
            tracks[number] = CDNames.Track(title: titles[number] ?? "", artist: performer == artist ? "" : performer)
        }
        return CDNames(album: album, artist: artist, tracks: tracks, source: .cdText)
    }

    static let packSize = 18
    static let typeTitle: UInt8 = 0x80
    static let typePerformer: UInt8 = 0x81
    static let typeSizeInfo: UInt8 = 0x8F

    /// Zerlegt die Antwort des Laufwerks. `nil`, wenn die CD keinen lesbaren CD-Text hat.
    public init?(data: Data) {
        let bytes = [UInt8](data)
        guard bytes.count >= 4 + Self.packSize else { return nil }
        let length = min(Int(bytes[0]) << 8 | Int(bytes[1]), bytes.count - 2)
        let end = 2 + length
        var packs: [[UInt8]] = []
        var offset = 4
        while offset + Self.packSize <= end {
            packs.append(Array(bytes[offset ..< offset + Self.packSize]))
            offset += Self.packSize
        }
        // Pakete mit falscher Prüfsumme fallen weg. Manche Laufwerke liefern keine Prüfsummen
        // (alle falsch oder 0); dann gelten alle Pakete.
        let valid = packs.filter(Self.hasValidCRC)
        if !valid.isEmpty { packs = valid }
        // Nur Block 0.
        packs = packs.filter { ($0[3] >> 4) & 0x07 == 0 && (0x80...0x8F).contains($0[0]) }
        guard !packs.isEmpty else { return nil }

        let sizeInfo = packs.filter { $0[0] == Self.typeSizeInfo }.sorted { $0[2] < $1[2] }
        let charset = sizeInfo.first.flatMap { Charset(rawValue: $0[4]) } ?? .isoLatin1
        let doubleByte = charset == .msJIS || packs.contains { $0[3] & 0x80 != 0 && $0[0] != Self.typeSizeInfo }
        let lastTrack = sizeInfo.first.map { Int($0[6]) }

        func texts(_ type: UInt8) -> [Int: String] {
            let ofType = packs.filter { $0[0] == type }.sorted { $0[2] < $1[2] }
            guard let first = ofType.first else { return [:] }
            let stream = ofType.flatMap { $0[4..<16] }
            return Self.split(stream, firstTrack: Int(first[1] & 0x7F), lastTrack: lastTrack,
                              doubleByte: doubleByte, charset: charset)
        }
        let titles = texts(Self.typeTitle)
        let performers = texts(Self.typePerformer)
        guard !titles.isEmpty || !performers.isEmpty else { return nil }
        self.init(charset: charset, titles: titles, performers: performers)
    }

    public init(charset: Charset, titles: [Int: String], performers: [Int: String]) {
        self.charset = charset
        self.titles = titles
        self.performers = performers
    }

    /// Teilt den Textstrom eines Typs in die Texte je Titel.
    static func split(_ stream: [UInt8], firstTrack: Int, lastTrack: Int?, doubleByte: Bool,
                      charset: Charset) -> [Int: String] {
        let width = doubleByte ? 2 : 1
        var result: [Int: String] = [:]
        var track = firstTrack
        var current: [UInt8] = []
        var previous: String?
        var index = 0
        while index + width <= stream.count {
            let unit = stream[index ..< index + width]
            index += width
            guard unit.allSatisfy({ $0 == 0 }) else {
                current.append(contentsOf: unit)
                continue
            }
            if let last = lastTrack, track > last { break }
            let isRepeat = current == Array(repeating: 0x09, count: width)
            let text = isRepeat ? previous : decode(current, charset: charset)
            if let text, !text.isEmpty {
                result[track] = text
            }
            previous = text
            current = []
            track += 1
        }
        return result
    }

    static func decode(_ bytes: [UInt8], charset: Charset) -> String? {
        guard !bytes.isEmpty else { return "" }
        let encoding: String.Encoding = switch charset {
        case .isoLatin1: .isoLatin1
        case .ascii: .ascii
        case .msJIS: .shiftJIS
        }
        let text = String(bytes: bytes, encoding: encoding) ?? String(bytes: bytes, encoding: .isoLatin1)
        return text?.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// CRC-16/CCITT (Polynom 0x1021, Start 0) über die ersten 16 Byte, invertiert gespeichert.
    static func crc(_ bytes: ArraySlice<UInt8>) -> UInt16 {
        var crc: UInt16 = 0
        for byte in bytes {
            crc ^= UInt16(byte) << 8
            for _ in 0..<8 {
                crc = crc & 0x8000 != 0 ? (crc << 1) ^ 0x1021 : crc << 1
            }
        }
        return ~crc
    }

    static func hasValidCRC(_ pack: [UInt8]) -> Bool {
        let stored = UInt16(pack[16]) << 8 | UInt16(pack[17])
        return stored != 0 && crc(pack[0..<16]) == stored
    }
}

public enum CDTextError: Error, Equatable {
    case cannotOpen(Int32)
    case readFailed(Int32)
}

extension CDText {
    /// `dk_cd_read_toc_t` aus IOKit/storage/IOCDMediaBSDClient.h (64 Bit), 24 Byte: format (0),
    /// formatAsTime (1), address.session (7), bufferLength (14, nach dem Aufruf die gelieferte
    /// Länge), buffer (16). Von Hand gebaut statt `import IOKit.storage`: Dessen Typ `CDTOC` hieße
    /// in der App sonst genauso wie unserer.
    static let requestSize = 24

    /// `DKIOCCDREADTOC` = _IOWR('d', 100, dk_cd_read_toc_t); das Makro kommt nicht nach Swift.
    static let readTOCRequest: UInt = 0xC000_0000
        | UInt(requestSize & 0x1FFF) << 16 | UInt(Character("d").asciiValue!) << 8 | 100

    /// Liest den rohen CD-Text der CD in `bsdName` (z. B. „disk4“), nur lesend. Eine CD ohne
    /// CD-Text liefert nur den Kopf.
    public static func readRaw(bsdName: String) throws -> Data {
        let fd = open("/dev/r\(bsdName)", O_RDONLY)
        guard fd >= 0 else { throw CDTextError.cannotOpen(errno) }
        defer { close(fd) }
        // Höchstens 8 Blöcke zu 256 Paketen, dazu der Kopf.
        var buffer = [UInt8](repeating: 0, count: 4 + 8 * 256 * packSize)
        var request = [UInt8](repeating: 0, count: requestSize)
        let count = buffer.count
        return try buffer.withUnsafeMutableBytes { raw in
            try request.withUnsafeMutableBytes { request in
                request[0] = 0x05   // CD-Text
                request.storeBytes(of: UInt16(min(count, 0xFFFE)), toByteOffset: 14, as: UInt16.self)
                request.storeBytes(of: UInt(bitPattern: raw.baseAddress), toByteOffset: 16, as: UInt.self)
                guard ioctl(fd, readTOCRequest, request.baseAddress!) >= 0 else { throw CDTextError.readFailed(errno) }
            }
            let length = min(Int(raw[0]) << 8 | Int(raw[1]), count - 2)
            return Data(raw[0 ..< 2 + length])
        }
    }

    /// CD-Text der CD in `bsdName`; `nil`, wenn sie keinen hat oder das Laufwerk ihn nicht liefert.
    public static func read(bsdName: String) -> CDText? {
        do {
            let data = try readRaw(bsdName: bsdName)
            let text = CDText(data: data)
            cdLog.info("CD-Text \(bsdName, privacy: .public): \(data.count, privacy: .public) Byte, \(text == nil ? "keiner" : "\(text!.titles.count) Titel", privacy: .public)")
            return text
        } catch {
            cdLog.info("CD-Text \(bsdName, privacy: .public) nicht lesbar: \(String(describing: error), privacy: .public)")
            return nil
        }
    }
}
