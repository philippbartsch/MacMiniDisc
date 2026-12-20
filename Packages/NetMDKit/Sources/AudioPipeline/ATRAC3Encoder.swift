// Swift-Hülle für den ATRAC3-Encoder aus atracdenc (CAtracDEnc, LGPL-2.1).

import CAtracDEnc
import Foundation

/// MiniDisc-LP-Modus.
public enum LPMode: String, Sendable, CaseIterable {
    /// ATRAC3 mit 132,3 kbit/s, Stereo; doppelte Spielzeit gegenüber SP.
    case lp2
    /// ATRAC3 mit 66,15 kbit/s, Joint Stereo; vierfache Spielzeit gegenüber SP.
    case lp4

    var encoderMode: catracdenc_mode {
        switch self {
        case .lp2: return CATRACDENC_LP2
        case .lp4: return CATRACDENC_LP4
        }
    }

    /// Bytes eines ATRAC3-Frames (LP2: 384, LP4: 192). Ein Frame enthält 1024 Samples je Kanal.
    public var frameSize: Int { catracdenc_frame_size(encoderMode) }

    /// Bitrate in Bit pro Sekunde.
    public var bitrate: Int { Int(catracdenc_bitrate(encoderMode)) }
}

public enum ATRAC3EncoderError: Error, Equatable, LocalizedError {
    case cannotCreate
    case encodingFailed
    case alreadyFinished

    public var errorDescription: String? {
        switch self {
        case .cannotCreate: return String(localized: "Der ATRAC3-Encoder lässt sich nicht starten.", bundle: .module)
        case .encodingFailed: return String(localized: "Beim Kodieren nach ATRAC3 ist ein Fehler aufgetreten.", bundle: .module)
        case .alreadyFinished: return String(localized: "Der ATRAC3-Encoder ist schon abgeschlossen.", bundle: .module)
        }
    }
}

/// Kodiert Stereo-PCM (44,1 kHz, Float, verschränkt L/R, −1 … 1) nach ATRAC3 für LP2/LP4.
///
/// Die Samples dürfen in beliebig großen Stücken kommen; der Encoder sammelt sie zu Blöcken von
/// 1024 Samples je Kanal. Nach `finish()` sind genau ⌈Samples / 1024⌉ Frames ausgegeben, der
/// letzte Block wird mit Stille aufgefüllt. Nicht threadsicher: eine Instanz pro Titel.
public final class ATRAC3Encoder {
    /// Samples je Kanal in einem Frame.
    public static let samplesPerFrame = Int(CATRACDENC_SAMPLES_PER_BLOCK)
    static let channels = Int(CATRACDENC_CHANNELS)
    static let blockLength = samplesPerFrame * channels

    public let mode: LPMode
    /// Bisher ausgegebene Frames.
    public private(set) var frameCount = 0

    private let encoder: OpaquePointer
    private var pending: [Float] = []
    private var frame: [UInt8]
    private var blocks = 0
    private var finished = false

    public init(mode: LPMode) throws {
        guard let encoder = catracdenc_create(mode.encoderMode) else { throw ATRAC3EncoderError.cannotCreate }
        self.encoder = encoder
        self.mode = mode
        frame = [UInt8](repeating: 0, count: mode.frameSize)
        pending.reserveCapacity(Self.blockLength)
    }

    deinit {
        catracdenc_destroy(encoder)
    }

    /// Kodiert weitere Samples und gibt die dabei fertig gewordenen Frames zurück.
    public func encode(_ samples: UnsafeBufferPointer<Float>) throws -> Data {
        guard !finished else { throw ATRAC3EncoderError.alreadyFinished }
        var output = Data()
        var offset = 0
        if !pending.isEmpty {
            let take = min(Self.blockLength - pending.count, samples.count)
            pending.append(contentsOf: samples[0..<take])
            offset = take
            if pending.count == Self.blockLength {
                try pending.withUnsafeBufferPointer { try encodeBlock($0.baseAddress!, into: &output) }
                pending.removeAll(keepingCapacity: true)
            }
        }
        while samples.count - offset >= Self.blockLength {
            try encodeBlock(samples.baseAddress! + offset, into: &output)
            offset += Self.blockLength
        }
        if offset < samples.count {
            pending.append(contentsOf: samples[offset...])
        }
        return output
    }

    public func encode(_ samples: [Float]) throws -> Data {
        try samples.withUnsafeBufferPointer { try encode($0) }
    }

    /// Kodiert den Rest und gibt die letzten Frames zurück. Danach nimmt der Encoder nichts mehr an.
    public func finish() throws -> Data {
        guard !finished else { throw ATRAC3EncoderError.alreadyFinished }
        finished = true
        var output = Data()
        if !pending.isEmpty {
            pending.append(contentsOf: repeatElement(0, count: Self.blockLength - pending.count))
            try pending.withUnsafeBufferPointer { try encodeBlock($0.baseAddress!, into: &output) }
            pending.removeAll()
        }
        if blocks > 0 {
            let result = frame.withUnsafeMutableBufferPointer { catracdenc_finish(encoder, $0.baseAddress!) }
            try collect(result, into: &output)
        }
        guard frameCount == blocks else { throw ATRAC3EncoderError.encodingFailed }
        return output
    }

    private func encodeBlock(_ block: UnsafePointer<Float>, into output: inout Data) throws {
        let result = frame.withUnsafeMutableBufferPointer { catracdenc_encode(encoder, block, $0.baseAddress!) }
        blocks += 1
        try collect(result, into: &output)
    }

    private func collect(_ result: catracdenc_result, into output: inout Data) throws {
        switch result {
        case CATRACDENC_FRAME:
            output.append(contentsOf: frame)
            frameCount += 1
        case CATRACDENC_NO_FRAME:
            break
        default:
            finished = true
            throw ATRAC3EncoderError.encodingFailed
        }
    }
}
