// Port von MDTrack aus netmd-interface.ts und getAsyncPacketIterator aus encrypt-generator.ts
// (netmd-js, GPL-2.0): ein Titel, wie er zum Gerät übertragen wird, und seine verschlüsselten
// Datenpakete.

import Foundation

/// Format der Daten auf dem Weg zum Gerät (`Wireformat` in netmd-js).
public enum Wireformat: UInt8, Sendable {
    /// 44,1 kHz, 16 Bit, Stereo, Big Endian. Das Gerät kodiert selbst nach SP.
    case pcm = 0x00
    case l105kbps = 0x90
    case lp2 = 0x94
    case lp4 = 0xa8

    /// Bytes pro Frame (`FrameSize` in netmd-js). Die Daten werden auf ganze Frames aufgefüllt.
    public var frameSize: Int {
        switch self {
        case .pcm: return 2048
        case .lp2: return 192
        case .l105kbps: return 152
        case .lp4: return 96
        }
    }

    /// Samples je Kanal in einem Frame, in allen Formaten 512: bei PCM 2048 Bytes zu je 4 Bytes,
    /// bei ATRAC3 ein halber Frame (LP2 384, LP4 192, 105 kbit/s 304 Bytes je 1024 Samples).
    public static let samplesPerFrame = 512

    /// Frames, die eine Sound Group auf der Disc füllen. Eine Sound Group (424 Bytes) fasst in
    /// SP 512 Samples, in LP2 einen ATRAC3-Frame mit 1024 Samples und in LP4 zwei davon; LP2 und
    /// LP4 brauchen deshalb die Hälfte bzw. ein Viertel des Platzes. 105 kbit/s landet als LP2
    /// auf der Disc.
    public var framesPerSoundGroup: Int {
        switch self {
        case .pcm: return 1
        case .lp2, .l105kbps: return 2
        case .lp4: return 4
        }
    }

    /// Platz auf der Disc in Sekunden SP (Disc-Kapazität und freie Zeit sind in SP angegeben)
    /// für so viele Frames, auf ganze Sound Groups gerundet.
    public func discSeconds(frames: Int) -> TimeInterval {
        let groups = (frames + framesPerSoundGroup - 1) / framesPerSoundGroup
        return Double(groups * Self.samplesPerFrame) / 44_100
    }

    /// Platz auf der Disc in Sekunden SP für einen Titel dieser Spielzeit.
    public func discSeconds(forDuration duration: TimeInterval) -> TimeInterval {
        discSeconds(frames: Int((duration * 44_100 / Double(Self.samplesPerFrame)).rounded(.up)))
    }

    /// Format auf der Disc (`discforwire` in netmd-js).
    public var discFormat: DiscFormat {
        switch self {
        case .pcm: return .spStereo
        case .lp2, .l105kbps: return .lp2
        case .lp4: return .lp4
        }
    }
}

/// Format auf der Disc (`DiscFormat` in netmd-js).
public enum DiscFormat: UInt8, Sendable {
    case lp4 = 0
    case lp2 = 2
    case spMono = 4
    case spStereo = 6
}

/// Ein Titel für die Übertragung (`MDTrack`).
public struct MDTrack: Sendable {
    public var title: String
    public var fullWidthTitle: String
    public var format: Wireformat
    /// Audiodaten im Wireformat, bei `.pcm` also 16 Bit Big Endian, Stereo, 44,1 kHz.
    /// Kann aus einer Datei gemappt sein.
    public var data: Data
    /// Größe der einzelnen Bulk-Pakete. netmd-js und Web MiniDisc Pro nehmen 0x400; die Größe
    /// ändert nur, wie der Datenstrom auf USB-Transfers verteilt wird, nicht die Bytes.
    public var chunkSize: Int

    public init(title: String, fullWidthTitle: String = "", format: Wireformat, data: Data, chunkSize: Int = 0x4000) {
        self.title = title
        self.fullWidthTitle = fullWidthTitle
        self.format = format
        self.data = data
        self.chunkSize = chunkSize
    }

    /// Länge auf ganze Frames aufgefüllt (`getTotalSize`).
    public var totalSize: Int {
        let frameSize = format.frameSize
        let length = data.count
        return length % frameSize == 0 ? length : length + frameSize - length % frameSize
    }

    /// Anzahl Frames (`getFrameCount`).
    public var frameCount: Int { totalSize / format.frameSize }

    /// Spielzeit in Sekunden (512 Samples je Frame).
    public var duration: TimeInterval {
        Double(frameCount * Wireformat.samplesPerFrame) / 44_100
    }

    /// Platz auf der Disc in Sekunden SP.
    public var discSeconds: TimeInterval { format.discSeconds(frames: frameCount) }

    /// Feste Content-ID aus netmd-js (`getContentID`).
    public static let contentID: [UInt8] = [
        0x01, 0x0f, 0x50, 0x00, 0x00, 0x04, 0x00, 0x00, 0x00, 0x48,
        0xa2, 0x8d, 0x3e, 0x1a, 0x3b, 0x0c, 0x44, 0xaf, 0x2f, 0xa0,
    ]

    /// Fester Key-Encryption-Key aus netmd-js (`getKEK`).
    public static let kek: [UInt8] = [0x14, 0xe3, 0x83, 0x4e, 0xe2, 0xd3, 0xcc, 0xa5]

    /// Die verschlüsselten Pakete. `rawKey` ist der zufällige Datenschlüssel; nur Tests geben
    /// ihn vor.
    public func packets(rawKey: [UInt8]? = nil) throws -> TrackPackets {
        try TrackPackets(track: self, rawKey: rawKey ?? (0..<8).map { _ in UInt8.random(in: 0...255) })
    }
}

/// Verschlüsselte Datenpakete eines Titels, wie `getAsyncPacketIterator` sie liefert:
/// Die Daten werden auf ganze Frames mit Nullen aufgefüllt und mit einem zufälligen
/// Datenschlüssel per DES-CBC verschlüsselt (IV anfangs 0, dann über alle Pakete weiter).
/// Das Gerät erhält den Datenschlüssel „entschlüsselt“ mit dem KEK.
public struct TrackPackets: Sendable {
    /// Schlüssel für den Paketkopf: DES-ECB-Entschlüsselung des Datenschlüssels mit dem KEK.
    public let key: [UInt8]
    /// IV für den Paketkopf (immer 0).
    public let iv: [UInt8] = [UInt8](repeating: 0, count: 8)
    public let totalSize: Int

    private let data: Data
    private let chunkSize: Int
    private var stream: DESCBCStream
    private var offset = 0
    private var packetCount = 0

    init(track: MDTrack, rawKey: [UInt8]) throws {
        guard rawKey.count == 8 else { throw NetMDCryptoError.invalidLength("Datenschlüssel mit \(rawKey.count) Bytes") }
        guard track.chunkSize > 24, track.chunkSize % 8 == 0 else {
            throw NetMDCryptoError.invalidLength("Paketgröße \(track.chunkSize)")
        }
        key = try NetMDCrypto.desDecryptECB(key: MDTrack.kek, rawKey)
        totalSize = track.totalSize
        data = track.data
        chunkSize = track.chunkSize
        stream = DESCBCStream(key: rawKey)
    }

    /// Das nächste verschlüsselte Paket oder `nil` am Ende. Das erste Paket ist 24 Bytes kürzer,
    /// weil der Paketkopf mit in den ersten Transfer kommt.
    public mutating func next() throws -> [UInt8]? {
        guard offset < totalSize else { return nil }
        let size = min(packetCount == 0 ? chunkSize - 24 : chunkSize, totalSize - offset)
        var chunk = [UInt8](repeating: 0, count: size)
        let available = max(0, min(size, data.count - offset))
        if available > 0 {
            data.copyBytes(to: &chunk, from: (data.startIndex + offset)..<(data.startIndex + offset + available))
        }
        offset += size
        packetCount += 1
        return try stream.encrypt(chunk)
    }

    /// Kopf des ersten Bulk-Transfers: 4 Nullbytes, Datenlänge (Big Endian), Schlüssel, IV.
    public var header: [UInt8] {
        let length = UInt32(totalSize)
        return [0, 0, 0, 0] + withUnsafeBytes(of: length.bigEndian, Array.init) + key + iv
    }
}
