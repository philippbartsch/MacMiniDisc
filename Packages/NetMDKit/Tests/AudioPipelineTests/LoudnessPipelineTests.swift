import Accelerate
import AVFoundation
import Foundation
import Testing
@testable import AudioPipeline

extension TestAudio {
    /// WAV, 44,1 kHz, 16 Bit, Stereo, aus verschränkten Float-Samples.
    func wav(_ samples: [Float], name: String) throws -> URL {
        let url = folder.appendingPathComponent(name)
        let format = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 44_100, channels: 2, interleaved: true)!
        let file = try AVAudioFile(forWriting: url, settings: format.settings, commonFormat: .pcmFormatInt16, interleaved: true)
        let frames = samples.count / 2
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(frames))!
        buffer.frameLength = AVAudioFrameCount(frames)
        let data = buffer.int16ChannelData![0]
        for i in 0..<samples.count {
            data[i] = Int16(max(-32_768, min(32_767, (samples[i] * 32_768).rounded())))
        }
        try file.write(from: buffer)
        return url
    }
}

/// SP-Daten (16 Bit Big Endian, verschränkt) als Float.
private func floats(fromSP data: Data) -> [Float] {
    data.withUnsafeBytes { raw in
        raw.bindMemory(to: UInt16.self).map { Float(Int16(bitPattern: $0.byteSwapped)) / 32_768 }
    }
}

@Suite("Lautheit beim Aufbereiten")
struct LoudnessPipelineTests {
    @Test("Ohne Anpassung bitgleich zum bisherigen Weg, auch mit 0 dB")
    func offIsBitIdentical() async throws {
        let audio = try TestAudio()
        defer { audio.cleanUp() }
        let url = try audio.wav(TestSignal.sequence([(-30, 1), (-12, 1)]), name: "eingang.wav")
        let plain = try await AudioPipeline.decodeForSP(url, to: audio.folder.appendingPathComponent("a.pcm"))
        let neutral = try await AudioPipeline.decodeForSP(url, to: audio.folder.appendingPathComponent("b.pcm"),
                                                          adjustment: LoudnessAdjustment(gain: 0))
        #expect(try Data(contentsOf: plain.url) == Data(contentsOf: neutral.url))
        #expect(plain.report == nil && neutral.report == nil)
        // Auch der Weg über Float und zurück ändert bei 0 dB kein Bit.
        let data = try Data(contentsOf: plain.url)
        let processor = AdjustmentProcessor(LoudnessAdjustment(gain: 0))
        var roundTrip = AdjustmentProcessor.pcm16(processor.process(floats(fromSP: data)))
        AudioPipeline.swapToBigEndian(&roundTrip)
        #expect(roundTrip == data)

        let lpPlain = try await AudioPipeline.encodeForLP(url, mode: .lp2, to: audio.folder.appendingPathComponent("a.at3"))
        let lpNeutral = try await AudioPipeline.encodeForLP(url, mode: .lp2, to: audio.folder.appendingPathComponent("b.at3"),
                                                            adjustment: LoudnessAdjustment(gain: 0))
        #expect(try Data(contentsOf: lpPlain.url) == Data(contentsOf: lpNeutral.url))
    }

    @Test("SP: gemessen, angehoben, Ergebnis bei der Ziel-Lautheit")
    func spEndToEnd() async throws {
        let audio = try TestAudio()
        defer { audio.cleanUp() }
        let url = try audio.wav(TestSignal.sine(level: -30, seconds: 5), name: "leise.wav")
        let measurement = try await AudioPipeline.measureLoudness(url)
        let loudness = try #require(measurement.integratedLoudness)
        #expect(abs(loudness - -30) < 0.1, "\(loudness)")

        let plan = LoudnessAdjustment.plan(measurement, target: -16)
        #expect(abs(plan.gain - 14) < 0.1 && plan.ceiling == nil)
        let decoded = try await AudioPipeline.decodeForSP(url, to: audio.folder.appendingPathComponent("laut.pcm"), adjustment: plan)
        let output = floats(fromSP: try Data(contentsOf: decoded.url))
        #expect(output.count == 2 * 5 * 44_100)
        let result = try #require(TestSignal.measure(output).integratedLoudness)
        #expect(abs(result - -16) < 0.1, "\(result)")
        #expect(abs((decoded.report?.result.integratedLoudness ?? 0) - -16) < 0.1)
    }

    @Test("SP mit Begrenzer: Spitzen unter −1 dBFS, gleiche Länge")
    func spWithLimiter() async throws {
        let audio = try TestAudio()
        defer { audio.cleanUp() }
        // Leiser Grundton mit lauten Spitzen: Anheben bringt die Spitzen über −1 dBTP.
        var samples = TestSignal.sine(level: -26, seconds: 4)
        for frame in stride(from: 10_000, to: 170_000, by: 15_000) {
            for i in 0..<40 {
                samples[2 * (frame + i)] = 0.5
                samples[2 * (frame + i) + 1] = 0.5
            }
        }
        let url = try audio.wav(samples, name: "spitzen.wav")
        let measurement = try await AudioPipeline.measureLoudness(url)
        let plan = LoudnessAdjustment.plan(measurement, target: -16)
        #expect(plan.ceiling == -1)
        let decoded = try await AudioPipeline.decodeForSP(url, to: audio.folder.appendingPathComponent("begrenzt.pcm"), adjustment: plan)
        let output = floats(fromSP: try Data(contentsOf: decoded.url))
        #expect(output.count == samples.count)
        #expect(20 * log10(Double(vDSP.maximumMagnitude(output))) <= -1 + 0.01)
        let report = try #require(decoded.report)
        #expect(report.limiterReduction > 0 && report.limiterReduction <= 4.05, "\(report.limiterReduction)")
    }

    @Test("LP2 mit Anpassung: gleich viele Frames wie ohne")
    func lpWithAdjustment() async throws {
        let audio = try TestAudio()
        defer { audio.cleanUp() }
        let url = try audio.wav(TestSignal.sine(level: -6, seconds: 2), name: "lp.wav")
        let plain = try await AudioPipeline.encodeForLP(url, mode: .lp2, to: audio.folder.appendingPathComponent("a.at3"))
        let adjusted = try await AudioPipeline.encodeForLP(url, mode: .lp2, to: audio.folder.appendingPathComponent("b.at3"),
                                                           adjustment: LoudnessAdjustment(gain: 3, ceiling: -1, limiting: 2))
        #expect(adjusted.frameCount == plain.frameCount)
        #expect(try Data(contentsOf: adjusted.url) != Data(contentsOf: plain.url))
        let report = try #require(adjusted.report)
        #expect(report.result.truePeakDB <= -1 + 0.1, "\(report.result.truePeakDB)")
    }
}
