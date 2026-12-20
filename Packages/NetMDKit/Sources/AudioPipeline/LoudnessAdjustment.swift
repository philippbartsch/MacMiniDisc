import Accelerate
import Foundation

/// Wie ein Titel beim Aufbereiten angepasst wird, damit er auf die Ziel-Lautheit kommt.
///
/// Leiser machen geht immer. Lauter machen nur so weit, dass die Spitzen unter der Obergrenze
/// (−1 dBTP) bleiben; liegen sie darüber, dämpft ein Begrenzer sie um höchstens
/// `maximumLimiting` dB. Reicht das nicht, wird entsprechend weniger angehoben.
public struct LoudnessAdjustment: Sendable, Equatable {
    /// Verstärkung in dB (negativ: leiser).
    public var gain: Double
    /// Obergrenze für den Begrenzer in dBTP; `nil`, wenn keiner nötig ist.
    public var ceiling: Double?
    /// Um so viel dB muss der Begrenzer die höchste Spitze dämpfen (0, wenn keiner läuft).
    public var limiting: Double
    /// Die Anhebung wurde gekürzt, weil der Begrenzer sonst mehr als erlaubt hätte dämpfen müssen.
    public var isReduced: Bool

    public init(gain: Double, ceiling: Double? = nil, limiting: Double = 0, isReduced: Bool = false) {
        self.gain = gain
        self.ceiling = ceiling
        self.limiting = limiting
        self.isReduced = isReduced
    }

    public static let defaultTarget = -16.0
    public static let defaultCeiling = -1.0
    public static let maximumLimiting = 4.0

    /// Die Spitzen werden merklich begrenzt (ab 0,05 dB) oder die Anhebung gekürzt. Der
    /// Begrenzer läuft auch bei weniger, damit nichts über die Obergrenze geht.
    public var isLimited: Bool { isReduced || (ceiling != nil && limiting >= 0.05) }

    /// Ändert nichts: Die Aufbereitung bleibt bitgleich zum Weg ohne Anpassung.
    public var isNeutral: Bool { gain == 0 && ceiling == nil }

    /// Plant die Anpassung aus Lautheit (LUFS) und True Peak (dBTP) des Titels oder Albums.
    public static func plan(
        loudness: Double?, truePeak: Double, target: Double = defaultTarget,
        ceiling: Double = defaultCeiling, maximumLimiting: Double = maximumLimiting
    ) -> LoudnessAdjustment {
        guard let loudness, loudness.isFinite else { return LoudnessAdjustment(gain: 0) }
        let wanted = target - loudness
        guard wanted > 0 else { return LoudnessAdjustment(gain: wanted) }
        guard truePeak.isFinite else { return LoudnessAdjustment(gain: wanted) }
        let peakAfter = truePeak + wanted
        if peakAfter <= ceiling { return LoudnessAdjustment(gain: wanted) }
        let excess = peakAfter - ceiling
        if excess <= maximumLimiting {
            return LoudnessAdjustment(gain: wanted, ceiling: ceiling, limiting: excess)
        }
        // So weit anheben, dass der Begrenzer genau `maximumLimiting` dB dämpft.
        let possible = ceiling + maximumLimiting - truePeak
        guard possible > 0 else { return LoudnessAdjustment(gain: 0, isReduced: true) }
        return LoudnessAdjustment(gain: possible, ceiling: ceiling, limiting: maximumLimiting, isReduced: true)
    }

    public static func plan(_ measurement: LoudnessMeasurement, target: Double = defaultTarget) -> LoudnessAdjustment {
        plan(loudness: measurement.integratedLoudness, truePeak: measurement.truePeakDB, target: target)
    }
}

/// Begrenzer mit Vorausschau: Er senkt die Verstärkung schon vor einer Spitze sanft ab, sodass
/// weder ein Sample noch ein Zwischenwert (vierfache Überabtastung) die Obergrenze übersteigt,
/// und lässt sie danach langsam wieder steigen.
///
/// Je Frame: nötige Verstärkung `ceiling / Spitze`, davon das Minimum über die Vorausschau, das
/// über dieselbe Länge gemittelt (weicher Einsatz, nie über dem nötigen Wert), dann eine
/// Rückkehr mit etwa 100 ms, die ebenfalls nie über dem gemittelten Wert liegt. Die Ausgabe
/// kommt verzögert; `finish()` liefert den Rest, insgesamt so viele Frames wie hereinkamen.
public final class PeakLimiter {
    public let channels: Int
    /// Vorausschau in Frames (5 ms).
    let lookahead: Int
    private let ceiling: Float
    private let release: Float
    private let interpolator: TruePeakInterpolator
    private var interpolated: [Float] = []

    /// Noch nicht ausgegebene Samples, verschränkt.
    private var pending: [Float] = []
    /// Spitze je Frame von `pending`. Die letzten `delay` Werte können noch wachsen.
    private var envelope: [Float] = []
    /// Minima der letzten `lookahead − 1` ausgegebenen Frames, für den gleitenden Mittelwert.
    private var minimumHistory: [Float]
    private var gain: Float = 1
    private var receivedFrames = 0
    private var emittedFrames = 0
    /// Kleinste Verstärkung bisher, linear.
    public private(set) var lowestGain: Float = 1

    public init(ceiling: Double, sampleRate: Double = AudioPipeline.sampleRate, channels: Int = AudioPipeline.channels,
                lookaheadSeconds: Double = 0.005, releaseSeconds: Double = 0.1) {
        self.channels = channels
        // Etwas Abstand, damit Rundungen im gleitenden Mittelwert nie darüber führen.
        self.ceiling = Float(pow(10, ceiling / 20)) * 0.9999
        lookahead = max(1, Int((lookaheadSeconds * sampleRate).rounded()))
        release = Float(1 - exp(-1 / (releaseSeconds * sampleRate)))
        interpolator = TruePeakInterpolator(channels: channels)
        minimumHistory = [Float](repeating: 1, count: lookahead - 1)
    }

    /// Stärkste Dämpfung bisher in dB (positiv).
    public var maximumReduction: Double { -20 * log10(Double(lowestGain)) }

    /// Nimmt verschränkte Samples auf und liefert, was schon fertig ist.
    public func process(_ samples: [Float]) -> [Float] {
        samples.withUnsafeBufferPointer { process($0) }
    }

    public func process(_ samples: UnsafeBufferPointer<Float>) -> [Float] {
        receivedFrames += samples.count / channels
        append(samples)
        return drain(final: false)
    }

    /// Liefert die restlichen Samples.
    public func finish() -> [Float] {
        // Stille hinterher schiebt die letzten Zwischenwerte und die Vorausschau durch.
        let padding = [Float](repeating: 0, count: (lookahead + TruePeakInterpolator.tapsPerPhase) * channels)
        padding.withUnsafeBufferPointer { append($0) }
        var output = drain(final: true)
        let surplus = emittedFrames - receivedFrames
        if surplus > 0 { output.removeLast(surplus * channels) }
        emittedFrames = receivedFrames
        pending.removeAll()
        envelope.removeAll()
        return output
    }

    private func append(_ samples: UnsafeBufferPointer<Float>) {
        let frames = samples.count / channels
        guard frames > 0, let base = samples.baseAddress else { return }
        pending.append(contentsOf: samples)
        // Spitzen der Samples selbst …
        var peaks = [Float](repeating: 0, count: frames)
        var magnitude = [Float](repeating: 0, count: frames)
        for c in 0..<channels {
            vDSP_vabs(base + c, vDSP_Stride(channels), &magnitude, 1, vDSP_Length(frames))
            vDSP.maximum(peaks, magnitude, result: &peaks)
        }
        let start = envelope.count
        envelope.append(contentsOf: peaks)
        // … und die Zwischenwerte. Wert n liegt zwischen den Frames start + n − delay und
        // start + n − delay + 1; er zählt für beide.
        interpolator.process(samples, into: &interpolated)
        let delay = TruePeakInterpolator.delay
        envelope.withUnsafeMutableBufferPointer { env in
            interpolated.withUnsafeBufferPointer { values in
                for shift in [delay, delay - 1] {
                    let first = max(0, shift - start)
                    let count = frames - first
                    guard count > 0 else { continue }
                    let target = env.baseAddress! + (start + first - shift)
                    vDSP_vmax(target, 1, values.baseAddress! + first, 1, target, 1, vDSP_Length(count))
                }
            }
        }
    }

    /// Gibt alle Frames aus, deren Verstärkung feststeht: Für Frame t braucht es die endgültigen
    /// Spitzen bis t + lookahead − 1.
    private func drain(final: Bool) -> [Float] {
        let known = envelope.count - (final ? 0 : TruePeakInterpolator.delay)
        let ready = known - (lookahead - 1)
        guard ready > 0 else { return [] }
        // Minimum der nötigen Verstärkung über [t, t + lookahead − 1] = ceiling / größte Spitze.
        var windowMax = [Float](repeating: 0, count: ready)
        vDSP_vswmax(envelope, 1, &windowMax, 1, vDSP_Length(ready), vDSP_Length(lookahead))
        vDSP.threshold(windowMax, to: ceiling, with: .clampToThreshold, result: &windowMax)
        var minimum = [Float](repeating: 0, count: ready)
        var limit = ceiling
        vDSP_svdiv(&limit, windowMax, 1, &minimum, 1, vDSP_Length(ready))
        // Gleitender Mittelwert über die letzten `lookahead` Minima.
        let history = minimumHistory + minimum
        var gains = [Float](repeating: 0, count: ready)
        vDSP_vswsum(history, 1, &gains, 1, vDSP_Length(ready), vDSP_Length(lookahead))
        vDSP.multiply(1 / Float(lookahead), gains, result: &gains)
        // Absenken folgt dem Mittelwert sofort, Anheben langsam.
        gains.withUnsafeMutableBufferPointer { buffer in
            var current = gain
            for t in 0..<ready {
                let smooth = buffer[t]
                current = smooth < current ? smooth : current + (smooth - current) * release
                buffer[t] = current
            }
            gain = current
        }
        lowestGain = min(lowestGain, vDSP.minimum(gains))
        var output = [Float](repeating: 0, count: ready * channels)
        pending.withUnsafeBufferPointer { input in
            output.withUnsafeMutableBufferPointer { out in
                for c in 0..<channels {
                    vDSP_vmul(input.baseAddress! + c, vDSP_Stride(channels), gains, 1,
                              out.baseAddress! + c, vDSP_Stride(channels), vDSP_Length(ready))
                }
            }
        }
        minimumHistory = Array(history.suffix(lookahead - 1))
        pending.removeFirst(ready * channels)
        envelope.removeFirst(ready)
        emittedFrames += ready
        return output
    }
}
