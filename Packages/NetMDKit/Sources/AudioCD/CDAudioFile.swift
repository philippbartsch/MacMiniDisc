// AIFF-Dateien eines cddafs-Volumes lesen und WAV-Dateien schreiben, ohne AVFoundation: Die
// Audiodaten werden nur umkopiert (und für lückenlose Titel und De-Emphasis bearbeitet), dafür
// reicht ein kleiner Parser. cddafs liefert AIFC mit „sowt“ (16 Bit Little Endian), ältere
// Systeme AIFF mit 16 Bit Big Endian; beides geht.

import Foundation

public enum CDAudioFileError: Error, Equatable, LocalizedError {
    case unreadable(String)
    case unsupportedFormat(String)
    case cannotWrite(String)

    public var errorDescription: String? {
        switch self {
        case .unreadable(let detail):
            return String(localized: "Der Titel lässt sich nicht von der CD lesen: \(detail)", bundle: .module)
        case .unsupportedFormat(let detail):
            return String(localized: "Unerwartetes Audioformat auf der CD: \(detail)", bundle: .module)
        case .cannotWrite(let detail):
            return String(localized: "Der Titel lässt sich nicht speichern: \(detail)", bundle: .module)
        }
    }
}

/// Eine AIFF- oder AIFC-Datei mit 44,1 kHz, 16 Bit, Stereo.
struct CDAudioFile {
    /// Position der Audiodaten in der Datei.
    let dataOffset: UInt64
    /// Stereo-Samples (Sample Frames) laut COMM-Chunk.
    let sampleCount: Int
    /// Samples liegen als Little Endian vor („sowt“); sonst Big Endian.
    let isLittleEndian: Bool

    static let bytesPerSample = 4

    /// Liest den Kopf: FORM, dann COMM (Kanäle, Samples, Bits, Rate, Kompression) und SSND.
    init(reading handle: FileHandle) throws {
        func read(_ count: Int) throws -> [UInt8] {
            guard let data = try handle.read(upToCount: count), data.count == count else {
                throw CDAudioFileError.unreadable("Datei zu kurz")
            }
            return [UInt8](data)
        }
        func uint32(_ bytes: [UInt8], _ at: Int) -> UInt32 {
            UInt32(bytes[at]) << 24 | UInt32(bytes[at + 1]) << 16 | UInt32(bytes[at + 2]) << 8 | UInt32(bytes[at + 3])
        }
        func uint16(_ bytes: [UInt8], _ at: Int) -> UInt16 { UInt16(bytes[at]) << 8 | UInt16(bytes[at + 1]) }
        func text(_ bytes: [UInt8], _ at: Int) -> String {
            String(decoding: bytes[at..<at + 4], as: UTF8.self)
        }

        let form = try read(12)
        guard text(form, 0) == "FORM", ["AIFF", "AIFC"].contains(text(form, 8)) else {
            throw CDAudioFileError.unsupportedFormat("keine AIFF-Datei")
        }
        let isAIFC = text(form, 8) == "AIFC"
        var position: UInt64 = 12
        var common: (channels: Int, samples: Int, bits: Int, rate: Double, compression: String)?
        while true {
            try handle.seek(toOffset: position)
            let header = try read(8)
            let id = text(header, 0)
            let size = UInt64(uint32(header, 4))
            let body = position + 8
            switch id {
            case "COMM":
                let comm = try read(Int(min(size, 64)))
                guard comm.count >= 18 else { throw CDAudioFileError.unsupportedFormat("COMM zu kurz") }
                let compression = isAIFC && comm.count >= 22 ? text(comm, 18) : "NONE"
                common = (Int(uint16(comm, 0)), Int(uint32(comm, 2)), Int(uint16(comm, 6)),
                          Self.extended(Array(comm[8..<18])), compression)
            case "SSND":
                guard let common else { throw CDAudioFileError.unsupportedFormat("SSND vor COMM") }
                guard common.channels == 2, common.bits == 16, common.rate == 44_100 else {
                    throw CDAudioFileError.unsupportedFormat("\(common.channels) Kanäle, \(common.bits) Bit, \(Int(common.rate)) Hz")
                }
                let little: Bool
                switch common.compression {
                case "sowt": little = true
                case "NONE", "twos": little = false
                default: throw CDAudioFileError.unsupportedFormat("Kompression „\(common.compression)“")
                }
                let ssnd = try read(8)
                let offset = UInt64(uint32(ssnd, 0))
                dataOffset = body + 8 + offset
                // Ist die Datei kürzer als angegeben, zählen die Bytes, die da sind.
                let available = Int(size >= 8 + offset ? size - 8 - offset : 0) / Self.bytesPerSample
                sampleCount = min(common.samples, available)
                isLittleEndian = little
                return
            default:
                break
            }
            position = body + size + (size & 1)
        }
    }

    /// 80-Bit-Gleitkommazahl (IEEE 754 extended, Big Endian) wie im COMM-Chunk.
    static func extended(_ bytes: [UInt8]) -> Double {
        guard bytes.count == 10 else { return 0 }
        let exponent = Int(UInt16(bytes[0] & 0x7F) << 8 | UInt16(bytes[1])) - 16383
        var mantissa: UInt64 = 0
        for byte in bytes[2..<10] { mantissa = mantissa << 8 | UInt64(byte) }
        let value = Double(mantissa) * pow(2, Double(exponent - 63))
        return bytes[0] & 0x80 != 0 ? -value : value
    }
}

/// Schreibt eine WAV-Datei mit 44,1 kHz, 16 Bit, Stereo. Die Größen im Kopf trägt `finish()` ein.
final class WAVWriter {
    private let handle: FileHandle
    private(set) var sampleCount = 0

    init(url: URL) throws {
        guard FileManager.default.createFile(atPath: url.path(percentEncoded: false), contents: nil) else {
            throw CDAudioFileError.cannotWrite(url.path(percentEncoded: false))
        }
        do {
            handle = try FileHandle(forWritingTo: url)
            try handle.write(contentsOf: Self.header(sampleCount: 0))
        } catch {
            throw CDAudioFileError.cannotWrite(error.localizedDescription)
        }
    }

    /// Hängt Samples an: 16 Bit Little Endian, L/R verschränkt.
    func write(_ bytes: Data) throws {
        guard !bytes.isEmpty else { return }
        do {
            try handle.write(contentsOf: bytes)
        } catch {
            throw CDAudioFileError.cannotWrite(error.localizedDescription)
        }
        sampleCount += bytes.count / CDAudioFile.bytesPerSample
    }

    func finish() throws {
        do {
            try handle.seek(toOffset: 0)
            try handle.write(contentsOf: Self.header(sampleCount: sampleCount))
            try handle.close()
        } catch {
            throw CDAudioFileError.cannotWrite(error.localizedDescription)
        }
    }

    func abandon() {
        try? handle.close()
    }

    /// Bytes vor den Samples.
    static let headerSize = 44

    static func header(sampleCount: Int) -> Data {
        let dataSize = UInt32(clamping: sampleCount * CDAudioFile.bytesPerSample)
        var data = Data()
        func append(_ text: String) { data.append(contentsOf: Array(text.utf8)) }
        func append32(_ value: UInt32) { withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) } }
        func append16(_ value: UInt16) { withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) } }
        append("RIFF")
        append32(36 &+ dataSize)
        append("WAVE")
        append("fmt ")
        append32(16)
        append16(1)            // PCM
        append16(2)            // Kanäle
        append32(44_100)
        append32(44_100 * 4)   // Bytes pro Sekunde
        append16(4)            // Bytes pro Sample-Frame
        append16(16)           // Bits
        append("data")
        append32(dataSize)
        return data
    }
}
