import Accelerate
import Foundation

/// Was die Anpassung eines Titels beim Aufbereiten bewirkt hat, fürs Protokoll.
public struct AdjustmentReport: Sendable, Equatable {
    public var adjustment: LoudnessAdjustment
    /// Stärkste Dämpfung durch den Begrenzer in dB (0, wenn keiner lief).
    public var limiterReduction: Double
    /// Gemessen an den aufbereiteten Daten, vor dem ATRAC-Encoder bzw. dem Gerät.
    public var result: LoudnessMeasurement
}

/// Verstärkung, Begrenzer und Messung des Ergebnisses für einen Titel, stückweise.
final class AdjustmentProcessor {
    let adjustment: LoudnessAdjustment
    private let gain: Float
    private let limiter: PeakLimiter?
    private let meter = LoudnessMeter()
    private var scaled: [Float] = []

    init(_ adjustment: LoudnessAdjustment) {
        self.adjustment = adjustment
        gain = Float(pow(10, adjustment.gain / 20))
        limiter = adjustment.ceiling.map { PeakLimiter(ceiling: $0) }
    }

    /// Angepasste Samples; mit Begrenzer kommen sie etwas verzögert.
    func process(_ samples: [Float]) -> [Float] {
        if scaled.count != samples.count { scaled = [Float](repeating: 0, count: samples.count) }
        vDSP.multiply(gain, samples, result: &scaled)
        let output = limiter?.process(scaled) ?? scaled
        meter.process(output)
        return output
    }

    func finish() -> [Float] {
        let output = limiter?.finish() ?? []
        meter.process(output)
        return output
    }

    var report: AdjustmentReport {
        AdjustmentReport(adjustment: adjustment, limiterReduction: limiter?.maximumReduction ?? 0, result: meter.finish())
    }

    /// Float (−1 … 1) zurück nach 16 Bit, gerundet und auf den Wertebereich begrenzt, Little Endian.
    static func pcm16(_ samples: [Float]) -> Data {
        guard !samples.isEmpty else { return Data() }
        var scaled = vDSP.multiply(32_768, samples)
        vDSP.clip(scaled, to: -32_768 ... 32_767, result: &scaled)
        var integers = [Int16](repeating: 0, count: samples.count)
        vDSP.convertElements(of: scaled, to: &integers, rounding: .towardNearestInteger)
        return integers.withUnsafeBufferPointer { Data(buffer: $0) }
    }
}
