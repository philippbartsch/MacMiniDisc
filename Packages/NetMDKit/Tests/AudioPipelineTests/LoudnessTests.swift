import Foundation
import Testing
@testable import AudioPipeline

/// Testsignale wie in EBU Tech 3341, hier bei 44,1 kHz erzeugt.
enum TestSignal {
    /// Stereo-Sinus, beide Kanäle gleich, Spitzenpegel `level` dBFS, verschränkt.
    static func sine(level: Double, seconds: Double, frequency: Double = 1000, phase: Double = 0,
                     sampleRate: Double = 44_100) -> [Float] {
        let amplitude = pow(10, level / 20)
        let frames = Int((seconds * sampleRate).rounded())
        var samples = [Float](repeating: 0, count: 2 * frames)
        for i in 0..<frames {
            let value = Float(amplitude * sin(2 * .pi * frequency * Double(i) / sampleRate + phase))
            samples[2 * i] = value
            samples[2 * i + 1] = value
        }
        return samples
    }

    /// Abschnitte nacheinander: (Pegel in dBFS, Sekunden).
    static func sequence(_ parts: [(Double, Double)]) -> [Float] {
        parts.flatMap { sine(level: $0.0, seconds: $0.1) }
    }

    static func measure(_ samples: [Float], chunk: Int = 4096) -> LoudnessMeasurement {
        let meter = LoudnessMeter()
        var start = 0
        while start < samples.count {
            let end = min(start + 2 * chunk, samples.count)
            samples[start..<end].withUnsafeBufferPointer { meter.process($0) }
            start = end
        }
        return meter.finish()
    }
}

@Suite("Lautheit nach BS.1770")
struct LoudnessTests {
    @Test("K-Filter bei 48 kHz wie in der Norm")
    func coefficients48k() {
        let shelf = KWeighting.shelf(sampleRate: 48_000)
        let highPass = KWeighting.highPass(sampleRate: 48_000)
        // ITU-R BS.1770-4, Tabellen 1 und 2.
        #expect(abs(shelf.b0 - 1.53512485958697) < 1e-6)
        #expect(abs(shelf.b1 - -2.69169618940638) < 1e-6)
        #expect(abs(shelf.b2 - 1.19839281085285) < 1e-6)
        #expect(abs(shelf.a1 - -1.69065929318241) < 1e-6)
        #expect(abs(shelf.a2 - 0.73248077421585) < 1e-6)
        #expect(highPass.b0 == 1 && highPass.b1 == -2 && highPass.b2 == 1)
        #expect(abs(highPass.a1 - -1.99004745483398) < 1e-6)
        #expect(abs(highPass.a2 - 0.99007225036621) < 1e-6)
    }

    @Test("K-Filter bei 44,1 kHz: eigene Koeffizienten, gleicher Frequenzgang wie bei 48 kHz")
    func coefficients44k() {
        let shelf44 = KWeighting.shelf(sampleRate: 44_100)
        let shelf48 = KWeighting.shelf(sampleRate: 48_000)
        // Nicht einfach die Werte für 48 kHz übernommen.
        #expect(abs(shelf44.b0 - shelf48.b0) > 1e-3)
        #expect(abs(shelf44.a1 - shelf48.a1) > 1e-3)
        for frequency in [20.0, 38, 100, 500, 997, 1500, 3000, 6000, 10_000] {
            let difference = KWeighting.response(at: frequency, sampleRate: 44_100)
                - KWeighting.response(at: frequency, sampleRate: 48_000)
            #expect(abs(difference) < 0.05, "bei \(frequency) Hz: \(difference) dB")
        }
        // Bei 997 Hz verstärkt das Filter um 0,691 dB; die Formel zieht das wieder ab.
        #expect(abs(KWeighting.response(at: 997, sampleRate: 44_100) - 0.691) < 0.01)
    }

    @Test("EBU Tech 3341, Fall 1 und 2: Sinus 1 kHz bei −23 und −33 dBFS", arguments: [-23.0, -33.0])
    func steadySine(level: Double) throws {
        let loudness = try #require(TestSignal.measure(TestSignal.sine(level: level, seconds: 20)).integratedLoudness)
        #expect(abs(loudness - level) < 0.1, "\(loudness) LUFS")
    }

    @Test("EBU Tech 3341, Fall 3: relatives Gate")
    func relativeGate() throws {
        let samples = TestSignal.sequence([(-36, 10), (-23, 60), (-36, 10)])
        let loudness = try #require(TestSignal.measure(samples).integratedLoudness)
        #expect(abs(loudness - -23) < 0.1, "\(loudness) LUFS")
    }

    @Test("EBU Tech 3341, Fall 4: absolutes und relatives Gate")
    func absoluteGate() throws {
        let samples = TestSignal.sequence([(-72, 10), (-36, 10), (-23, 60), (-36, 10), (-72, 10)])
        let loudness = try #require(TestSignal.measure(samples).integratedLoudness)
        #expect(abs(loudness - -23) < 0.1, "\(loudness) LUFS")
    }

    @Test("EBU Tech 3341, Fall 5: Wechsel −26 / −20 / −26 dBFS")
    func levelChanges() throws {
        let samples = TestSignal.sequence([(-26, 20), (-20, 20.1), (-26, 20)])
        let loudness = try #require(TestSignal.measure(samples).integratedLoudness)
        #expect(abs(loudness - -23) < 0.1, "\(loudness) LUFS")
    }

    @Test("Stille und Signale unter −70 LUFS haben keine Lautheit")
    func silence() {
        #expect(TestSignal.measure([Float](repeating: 0, count: 2 * 44_100)).integratedLoudness == nil)
        #expect(TestSignal.measure(TestSignal.sine(level: -80, seconds: 2)).integratedLoudness == nil)
        // Kürzer als ein Block.
        #expect(TestSignal.measure(TestSignal.sine(level: -20, seconds: 0.3)).integratedLoudness == nil)
    }

    @Test("Stückweise gemessen wie am Stück")
    func chunking() throws {
        let samples = TestSignal.sequence([(-30, 3), (-18, 4)])
        let whole = TestSignal.measure(samples, chunk: samples.count)
        let pieces = TestSignal.measure(samples, chunk: 1001)
        let a = try #require(whole.integratedLoudness), b = try #require(pieces.integratedLoudness)
        #expect(abs(a - b) < 0.001)
        #expect(abs(whole.truePeakDB - pieces.truePeakDB) < 0.001)
    }

    @Test("True Peak: Sinus bei fs/4 mit Spitzen zwischen den Samples")
    func truePeak() {
        // Die Samples treffen nur 1/√2 der Amplitude (−3 dB), der echte Spitzenwert liegt dazwischen.
        let measurement = TestSignal.measure(TestSignal.sine(level: -6, seconds: 1, frequency: 11_025, phase: .pi / 4))
        #expect(abs(measurement.samplePeakDB - -9.01) < 0.05, "\(measurement.samplePeakDB)")
        #expect(abs(measurement.truePeakDB - -6) < 0.2, "\(measurement.truePeakDB)")
        // Ein 1-kHz-Sinus: True Peak gleich dem Spitzenpegel.
        let plain = TestSignal.measure(TestSignal.sine(level: -1, seconds: 1))
        #expect(abs(plain.truePeakDB - -1) < 0.05, "\(plain.truePeakDB)")
    }

    @Test("Album: Blöcke mehrerer Titel zusammen gemessen")
    func combined() throws {
        let quiet = TestSignal.measure(TestSignal.sine(level: -30, seconds: 10))
        let loud = TestSignal.measure(TestSignal.sine(level: -20, seconds: 10))
        let album = LoudnessMeasurement.combined([quiet, loud])
        // Das relative Gate liegt bei etwa −32,4 LUFS; beide Titel zählen, die Leistung mittelt sich.
        let expected = 10 * log10((pow(10, -3.0) + pow(10, -2.0)) / 2)
        let loudness = try #require(album.integratedLoudness)
        #expect(abs(loudness - expected) < 0.1, "\(loudness) statt \(expected)")
        #expect(album.truePeak == loud.truePeak)
    }
}
