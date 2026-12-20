// Tests der Swift-Hülle für den ATRAC3-Encoder.

import Foundation
import Testing
@testable import AudioPipeline

@Suite("ATRAC3-Encoder")
struct ATRAC3EncoderTests {
    /// Stereo-Ton, verschränkt: links 440 Hz, rechts 660 Hz.
    static func tone(samples: Int, start: Int = 0) -> [Float] {
        var result = [Float]()
        result.reserveCapacity(samples * 2)
        for i in start..<(start + samples) {
            let t = Double(i) / 44_100
            result.append(Float(0.4 * sin(2 * .pi * 440 * t)))
            result.append(Float(0.3 * sin(2 * .pi * 660 * t)))
        }
        return result
    }

    @Test("Frame-Größe und Bitrate")
    func modes() {
        #expect(LPMode.lp2.frameSize == 384)
        #expect(LPMode.lp4.frameSize == 192)
        #expect(LPMode.lp2.bitrate == 132_300)
        #expect(LPMode.lp4.bitrate == 66_150)
        // Bitrate = Frame-Größe × 8 × 44 100 / 1024
        for mode in LPMode.allCases {
            #expect(mode.bitrate == mode.frameSize * 8 * 44_100 / ATRAC3Encoder.samplesPerFrame)
        }
    }

    @Test("⌈Samples / 1024⌉ Frames", arguments: LPMode.allCases, [0, 1, 1023, 1024, 1025, 44_100])
    func frameCount(mode: LPMode, samples: Int) throws {
        let encoder = try ATRAC3Encoder(mode: mode)
        var data = try encoder.encode(Self.tone(samples: samples))
        data += try encoder.finish()
        let expected = (samples + 1023) / 1024
        #expect(encoder.frameCount == expected)
        #expect(data.count == expected * mode.frameSize)
    }

    @Test("Stückelung ändert das Ergebnis nicht", arguments: LPMode.allCases)
    func chunking(mode: LPMode) throws {
        let input = Self.tone(samples: 20_000)

        let whole = try ATRAC3Encoder(mode: mode)
        let expected = try whole.encode(input) + whole.finish()

        let pieces = try ATRAC3Encoder(mode: mode)
        var actual = Data()
        var offset = 0
        // Ungerade Stückgrößen, auch kleiner als ein Block und mitten in einem Stereo-Paar.
        for size in [1, 777, 2048, 3, 5000, 2047, 1] {
            let end = min(input.count, offset + size)
            actual += try pieces.encode(Array(input[offset..<end]))
            offset = end
        }
        actual += try pieces.encode(Array(input[offset...]))
        actual += try pieces.finish()
        #expect(actual == expected)
    }

    @Test("Gleiche Eingabe, gleiche Frames", arguments: LPMode.allCases)
    func deterministic(mode: LPMode) throws {
        let input = Self.tone(samples: 10_000)
        let first = try ATRAC3Encoder(mode: mode)
        let second = try ATRAC3Encoder(mode: mode)
        #expect(try first.encode(input) + first.finish() == second.encode(input) + second.finish())
    }

    @Test("Ton und Stille ergeben verschiedene Frames")
    func toneDiffersFromSilence() throws {
        let tone = try ATRAC3Encoder(mode: .lp2)
        let silence = try ATRAC3Encoder(mode: .lp2)
        let toneFrames = try tone.encode(Self.tone(samples: 4096)) + tone.finish()
        let silenceFrames = try silence.encode([Float](repeating: 0, count: 8192)) + silence.finish()
        #expect(toneFrames.count == silenceFrames.count)
        #expect(toneFrames != silenceFrames)
    }

    @Test("Nach dem Abschluss nimmt der Encoder nichts mehr an")
    func finishedEncoderRejectsInput() throws {
        let encoder = try ATRAC3Encoder(mode: .lp4)
        _ = try encoder.encode(Self.tone(samples: 100))
        _ = try encoder.finish()
        #expect(throws: ATRAC3EncoderError.alreadyFinished) { try encoder.encode([0, 0]) }
        #expect(throws: ATRAC3EncoderError.alreadyFinished) { try encoder.finish() }
    }
}
