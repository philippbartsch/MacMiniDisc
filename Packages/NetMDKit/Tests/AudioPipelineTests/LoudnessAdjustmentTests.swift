import Accelerate
import Foundation
import Testing
@testable import AudioPipeline

@Suite("Lautheit angleichen")
struct LoudnessAdjustmentTests {
    @Test("Leiser machen immer, ohne Begrenzer")
    func lowering() {
        let plan = LoudnessAdjustment.plan(loudness: -10, truePeak: 0.5, target: -16)
        #expect(plan == LoudnessAdjustment(gain: -6))
        #expect(!plan.isLimited)
    }

    @Test("Lauter machen, solange die Spitzen unter −1 dBTP bleiben")
    func raisingWithoutLimiter() {
        #expect(LoudnessAdjustment.plan(loudness: -20, truePeak: -8, target: -16) == LoudnessAdjustment(gain: 4))
        #expect(LoudnessAdjustment.plan(loudness: -20, truePeak: -5, target: -16) == LoudnessAdjustment(gain: 4))
    }

    @Test("Spitzen bis 4 dB über der Obergrenze fängt der Begrenzer ab")
    func raisingWithLimiter() {
        let plan = LoudnessAdjustment.plan(loudness: -20, truePeak: -3, target: -16)
        #expect(plan.gain == 4)
        #expect(plan.ceiling == -1)
        #expect(abs(plan.limiting - 2) < 1e-9)
        #expect(plan.isLimited && !plan.isReduced)
    }

    @Test("Mehr als 4 dB Begrenzung: Die Anhebung wird gekürzt")
    func raisingReduced() {
        let plan = LoudnessAdjustment.plan(loudness: -30, truePeak: -3, target: -16)
        #expect(abs(plan.gain - 6) < 1e-9)
        #expect(plan.limiting == 4 && plan.isReduced && plan.ceiling == -1)
        // Spitzen schon über −1 + 4 dBTP: gar nicht anheben.
        let none = LoudnessAdjustment.plan(loudness: -20, truePeak: 4, target: -16)
        #expect(none.gain == 0 && none.ceiling == nil && none.isReduced)
    }

    @Test("Begrenzer für Bruchteile eines dB läuft, zählt aber nicht als begrenzt")
    func tinyLimiting() {
        let plan = LoudnessAdjustment.plan(loudness: -17.7, truePeak: -2.69, target: -16)
        #expect(plan.ceiling == -1)
        #expect(!plan.isLimited)
    }

    @Test("Stille bleibt unverändert")
    func silence() {
        #expect(LoudnessAdjustment.plan(loudness: nil, truePeak: -.infinity).isNeutral)
    }

    @Test("Album: eine Verstärkung aus der gemeinsamen Lautheit, Grenze aus der höchsten Spitze")
    func album() throws {
        let quiet = TestSignal.measure(TestSignal.sine(level: -30, seconds: 10))
        let loud = TestSignal.measure(TestSignal.sine(level: -20, seconds: 10))
        let album = LoudnessMeasurement.combined([quiet, loud])
        let plan = LoudnessAdjustment.plan(album, target: -16)
        let loudness = try #require(album.integratedLoudness)
        #expect(abs(plan.gain - (-16 - loudness)) < 1e-9)
        // Album bei etwa −22,6 LUFS, +6,6 dB; die lauteste Spitze (−20 dBTP) bleibt darunter.
        #expect(plan.ceiling == nil)
        let single = LoudnessAdjustment.plan(quiet, target: -16)
        #expect(single.gain > plan.gain + 6)
    }

    @Test("Begrenzer: kein Sample und kein Zwischenwert über der Obergrenze, höchstens 4 dB Dämpfung")
    func limiterCeiling() {
        // Sinus mit Spitzen bei +3 dBFS, dazu einzelne Knackser bei +3 dBFS.
        var input = TestSignal.sine(level: -9, seconds: 3, frequency: 440)
        let burst = TestSignal.sine(level: 3, seconds: 0.2, frequency: 3_000)
        input.replaceSubrange(44_100 ..< 44_100 + burst.count, with: burst)
        for frame in stride(from: 70_000, to: 130_000, by: 12_000) {
            input[2 * frame] = 1.41
            input[2 * frame + 1] = -1.41
        }
        let limiter = PeakLimiter(ceiling: -1)
        var output: [Float] = []
        var start = 0
        while start < input.count {
            let end = min(start + 2 * 3_000, input.count)
            output += limiter.process(Array(input[start..<end]))
            start = end
        }
        output += limiter.finish()

        #expect(output.count == input.count)
        let ceiling = Float(pow(10, -1.0 / 20))
        #expect(vDSP.maximumMagnitude(output) <= ceiling)
        let measured = TestSignal.measure(output)
        #expect(measured.truePeakDB <= -1 + 0.1, "True Peak \(measured.truePeakDB)")
        #expect(limiter.maximumReduction <= 4.0 + 0.05, "\(limiter.maximumReduction) dB")
        #expect(limiter.maximumReduction > 3.5)
    }

    @Test("Begrenzer lässt leise Stellen unverändert und hält die Reihenfolge")
    func limiterTransparent() {
        let input = TestSignal.sine(level: -6, seconds: 1)
        let limiter = PeakLimiter(ceiling: -1)
        let output = limiter.process(input) + limiter.finish()
        #expect(output == input)
        #expect(limiter.maximumReduction == 0)
    }
}
