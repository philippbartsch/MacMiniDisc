// Audiodateien nach LP2/LP4 kodieren.

import AVFoundation
import Foundation
import Testing
@testable import AudioPipeline

/// Sammelt Fortschrittswerte aus einem anderen Thread.
private final class Fractions: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: [Double] = []
    func add(_ value: Double) { lock.withLock { stored.append(value) } }
    var values: [Double] { lock.withLock { stored } }
}

@Suite("Audio kodieren für LP2/LP4")
struct LPEncodingTests {
    @Test("Frames je Dauer", arguments: LPMode.allCases)
    func framesPerDuration(mode: LPMode) async throws {
        let audio = try TestAudio()
        defer { audio.cleanUp() }
        // 2 Sekunden bei 44,1 kHz: 88 200 Samples, also ⌈88 200 / 1024⌉ = 87 Frames.
        let source = try audio.constantWAV(left: 1000, right: -1000, samples: 88_200)
        let encoded = try await AudioPipeline.encodeForLP(
            source, mode: mode, to: audio.folder.appendingPathComponent("\(mode).at3")
        )
        #expect(encoded.sampleCount == 88_200)
        #expect(encoded.frameCount == 87)
        #expect(encoded.byteCount == 87 * mode.frameSize)
        #expect(try Data(contentsOf: encoded.url).count == encoded.byteCount)
        #expect(abs(encoded.duration - 2) < 1024.0 / 44_100)
    }

    @Test("Gleiche Datei, gleiche Frames", arguments: LPMode.allCases)
    func deterministic(mode: LPMode) async throws {
        let audio = try TestAudio()
        defer { audio.cleanUp() }
        let source = try audio.sine(seconds: 1.5)
        let first = try await AudioPipeline.encodeForLP(source, mode: mode, to: audio.folder.appendingPathComponent("1.at3"))
        let second = try await AudioPipeline.encodeForLP(source, mode: mode, to: audio.folder.appendingPathComponent("2.at3"))
        #expect(first.frameCount == second.frameCount)
        #expect(try Data(contentsOf: first.url) == Data(contentsOf: second.url))
    }

    /// Dieselben Frames wie der Encoder, wenn er die 16-Bit-Samples direkt bekommt: Die Datei
    /// wird also ohne Umwege dekodiert und vollständig kodiert.
    @Test("Datei und direkte Samples ergeben dieselben Frames")
    func matchesDirectEncoding() async throws {
        let audio = try TestAudio()
        defer { audio.cleanUp() }
        let source = try audio.constantWAV(left: 0x1234, right: -2, samples: 5000)
        let encoded = try await AudioPipeline.encodeForLP(source, mode: .lp2, to: audio.folder.appendingPathComponent("lp2.at3"))

        let encoder = try ATRAC3Encoder(mode: .lp2)
        let samples = (0..<5000).flatMap { _ in [Float(0x1234) / 32_768, Float(-2) / 32_768] }
        let expected = try encoder.encode(samples) + encoder.finish()
        #expect(try Data(contentsOf: encoded.url) == expected)
    }

    @Test("LP4 ist halb so groß wie LP2")
    func lp4IsHalfOfLP2() async throws {
        let audio = try TestAudio()
        defer { audio.cleanUp() }
        let source = try audio.sine(seconds: 1, sampleRate: 44_100)
        let lp2 = try await AudioPipeline.encodeForLP(source, mode: .lp2, to: audio.folder.appendingPathComponent("lp2.at3"))
        let lp4 = try await AudioPipeline.encodeForLP(source, mode: .lp4, to: audio.folder.appendingPathComponent("lp4.at3"))
        #expect(lp2.frameCount == lp4.frameCount)
        #expect(lp4.byteCount * 2 == lp2.byteCount)
    }

    @Test("Fortschritt bis 1")
    func progress() async throws {
        let audio = try TestAudio()
        defer { audio.cleanUp() }
        let source = try audio.sine(seconds: 3)
        let fractions = Fractions()
        _ = try await AudioPipeline.encodeForLP(source, mode: .lp4, to: audio.folder.appendingPathComponent("lp4.at3")) {
            fractions.add($0)
        }
        #expect(fractions.values.last == 1)
        #expect(fractions.values == fractions.values.sorted())
    }

    @Test("Abbrechen")
    func cancellation() async throws {
        let audio = try TestAudio()
        defer { audio.cleanUp() }
        let source = try audio.sine(seconds: 5)
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try await AudioPipeline.encodeForLP(source, mode: .lp2, to: audio.folder.appendingPathComponent("lp2.at3"))
        }
        await #expect(throws: CancellationError.self) { try await task.value }
    }

    @Test("Datei ohne Audiospur")
    func noAudio() async throws {
        let audio = try TestAudio()
        defer { audio.cleanUp() }
        let text = audio.folder.appendingPathComponent("kein-audio.txt")
        try Data("Hallo".utf8).write(to: text)
        await #expect(throws: (any Error).self) {
            try await AudioPipeline.encodeForLP(text, mode: .lp2, to: audio.folder.appendingPathComponent("x.at3"))
        }
    }
}
