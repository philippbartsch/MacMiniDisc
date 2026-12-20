import Accelerate
import Foundation

// Lautheit nach ITU-R BS.1770-4 und EBU R128: K-Filter, 400-ms-Blöcke mit 75 % Überlappung,
// absolutes Gate bei −70 LUFS, relatives Gate 10 LU unter dem Mittel. Dazu der Spitzenpegel der
// Samples und der True Peak mit vierfacher Überabtastung.

/// Koeffizienten eines Biquads, normiert auf a0 = 1.
public struct BiquadCoefficients: Sendable, Equatable {
    public var b0, b1, b2, a1, a2: Double

    /// Betrag des Frequenzgangs in dB bei `frequency`.
    public func response(at frequency: Double, sampleRate: Double) -> Double {
        let w = 2 * Double.pi * frequency / sampleRate
        // H(e^jw) = (b0 + b1 e^-jw + b2 e^-2jw) / (1 + a1 e^-jw + a2 e^-2jw)
        let numRe = b0 + b1 * cos(w) + b2 * cos(2 * w)
        let numIm = -(b1 * sin(w) + b2 * sin(2 * w))
        let denRe = 1 + a1 * cos(w) + a2 * cos(2 * w)
        let denIm = -(a1 * sin(w) + a2 * sin(2 * w))
        let magnitude = (numRe * numRe + numIm * numIm) / (denRe * denRe + denIm * denIm)
        return 10 * log10(magnitude)
    }
}

/// Das K-Filter aus BS.1770: ein Hochton-Kuhschwanz (+4 dB über etwa 1,5 kHz, Wirkung des
/// Kopfes) und ein Hochpass bei etwa 38 Hz. Die Norm nennt Koeffizienten nur für 48 kHz; hier
/// werden sie aus den analogen Kenngrößen für jede Abtastrate berechnet, wie in libebur128.
public enum KWeighting {
    public static func shelf(sampleRate: Double) -> BiquadCoefficients {
        let f0 = 1681.974450955533
        let gain = 3.999843853973347
        let q = 0.7071752369554196
        let k = tan(Double.pi * f0 / sampleRate)
        let vh = pow(10, gain / 20)
        let vb = pow(vh, 0.4996667741545416)
        let a0 = 1 + k / q + k * k
        return BiquadCoefficients(
            b0: (vh + vb * k / q + k * k) / a0,
            b1: 2 * (k * k - vh) / a0,
            b2: (vh - vb * k / q + k * k) / a0,
            a1: 2 * (k * k - 1) / a0,
            a2: (1 - k / q + k * k) / a0
        )
    }

    public static func highPass(sampleRate: Double) -> BiquadCoefficients {
        let f0 = 38.13547087602444
        let q = 0.5003270373238773
        let k = tan(Double.pi * f0 / sampleRate)
        let a0 = 1 + k / q + k * k
        return BiquadCoefficients(b0: 1, b1: -2, b2: 1, a1: 2 * (k * k - 1) / a0, a2: (1 - k / q + k * k) / a0)
    }

    /// Verstärkung des ganzen Filters in dB bei `frequency`.
    public static func response(at frequency: Double, sampleRate: Double) -> Double {
        shelf(sampleRate: sampleRate).response(at: frequency, sampleRate: sampleRate)
            + highPass(sampleRate: sampleRate).response(at: frequency, sampleRate: sampleRate)
    }
}

/// Ergebnis einer Messung. Die Blockleistungen bleiben erhalten, damit sich mehrere Titel
/// zusammen messen lassen (ein Album), so als liefen sie hintereinander.
public struct LoudnessMeasurement: Sendable, Equatable {
    /// Mittlere Leistung je 400-ms-Block (Summe über die Kanäle, K-gefiltert), alle 100 ms einer.
    public var blockPowers: [Double]
    /// Höchster Samplewert, linear (1 = 0 dBFS).
    public var samplePeak: Double
    /// Höchster Wert mit vierfacher Überabtastung, linear.
    public var truePeak: Double

    public init(blockPowers: [Double], samplePeak: Double, truePeak: Double) {
        self.blockPowers = blockPowers
        self.samplePeak = samplePeak
        self.truePeak = truePeak
    }

    /// Integrierte Lautheit in LUFS, `nil` bei Stille oder weniger als 400 ms Audio.
    public var integratedLoudness: Double? { Self.integratedLoudness(of: blockPowers) }

    public var samplePeakDB: Double { Self.decibels(samplePeak) }
    public var truePeakDB: Double { Self.decibels(truePeak) }

    /// Mehrere Titel zusammen: Blöcke aneinander, höchste Spitzen.
    public static func combined(_ measurements: [LoudnessMeasurement]) -> LoudnessMeasurement {
        LoudnessMeasurement(
            blockPowers: measurements.flatMap(\.blockPowers),
            samplePeak: measurements.map(\.samplePeak).max() ?? 0,
            truePeak: measurements.map(\.truePeak).max() ?? 0
        )
    }

    /// Lautheit eines Blocks aus seiner Leistung.
    public static func loudness(ofPower power: Double) -> Double {
        -0.691 + 10 * log10(power)
    }

    /// Integrierte Lautheit mit absolutem (−70 LUFS) und relativem Gate (−10 LU).
    public static func integratedLoudness(of powers: [Double]) -> Double? {
        let absoluteGate = pow(10, (-70 + 0.691) / 10)
        let aboveAbsolute = powers.filter { $0 > absoluteGate }
        guard !aboveAbsolute.isEmpty else { return nil }
        // −10 LU relativ zur Lautheit des Mittels entspricht einem Zehntel der Leistung.
        let relativeGate = aboveAbsolute.reduce(0, +) / Double(aboveAbsolute.count) / 10
        let gated = aboveAbsolute.filter { $0 > relativeGate }
        guard !gated.isEmpty else { return nil }
        return loudness(ofPower: gated.reduce(0, +) / Double(gated.count))
    }

    static func decibels(_ linear: Double) -> Double {
        linear > 0 ? 20 * log10(linear) : -.infinity
    }
}

/// Vierfache Überabtastung für den True Peak, stückweise. Ein Polyphasen-FIR mit 16 Taps je
/// Phase (gefensterter Sinc, Kaiser β = 8); BS.1770 gibt das Filter nur als Beispiel vor.
/// Liefert je Eingangsframe den höchsten Betrag der Zwischenwerte aller Kanäle.
final class TruePeakInterpolator {
    static let factor = 4
    static let tapsPerPhase = 16
    /// Phasen in der Reihenfolge für `vDSP_conv` (Korrelation), je `tapsPerPhase` Taps.
    static let phases: [[Float]] = {
        let length = factor * tapsPerPhase
        let center = Double(length - 1) / 2
        let beta = 8.0
        func besselI0(_ x: Double) -> Double {
            var sum = 1.0, term = 1.0
            for k in 1..<40 {
                term *= (x / (2 * Double(k))) * (x / (2 * Double(k)))
                sum += term
            }
            return sum
        }
        var taps = [Double](repeating: 0, count: length)
        for n in 0..<length {
            let t = (Double(n) - center) / Double(factor)
            let sinc = t == 0 ? 1 : sin(Double.pi * t) / (Double.pi * t)
            let ratio = (Double(n) - center) / center
            let window = besselI0(beta * (1 - ratio * ratio).squareRoot()) / besselI0(beta)
            taps[n] = sinc * window
        }
        return (0..<factor).map { phase in
            let raw = stride(from: phase, to: length, by: factor).map { taps[$0] }
            let sum = raw.reduce(0, +)
            // Jede Phase mit Gleichanteil 1, damit eine Konstante nicht über sich hinausschießt.
            return raw.map { Float($0 / sum) }
        }
    }()

    /// Wert `n` eines Stücks gehört zu den Zwischenwerten zwischen den Frames `n − delay` und
    /// `n − delay + 1` des Stroms (Frames vor dem Stück zählen negativ).
    static let delay = tapsPerPhase / 2

    private let channels: Int
    /// Letzte `tapsPerPhase − 1` Samples je Kanal.
    private var history: [[Float]]
    private var channel: [Float] = []
    private var output: [Float] = []

    init(channels: Int) {
        self.channels = channels
        history = Array(repeating: [Float](repeating: 0, count: Self.tapsPerPhase - 1), count: channels)
    }

    /// Höchster Betrag der Zwischenwerte je Frame des Stücks (verschränkte Samples), über alle
    /// Kanäle. Zu welchen Frames Wert `n` gehört, sagt `delay`.
    func process(_ interleaved: UnsafeBufferPointer<Float>, into result: inout [Float]) {
        let frames = interleaved.count / channels
        let taps = Self.tapsPerPhase
        if result.count != frames { result = [Float](repeating: 0, count: frames) } else {
            vDSP.fill(&result, with: 0)
        }
        guard frames > 0 else { return }
        if channel.count != frames + taps - 1 { channel = [Float](repeating: 0, count: frames + taps - 1) }
        if output.count != frames { output = [Float](repeating: 0, count: frames) }
        for c in 0..<channels {
            channel.withUnsafeMutableBufferPointer { buffer in
                for i in 0..<(taps - 1) { buffer[i] = history[c][i] }
                for i in 0..<frames { buffer[taps - 1 + i] = interleaved[i * channels + c] }
            }
            for phase in Self.phases {
                channel.withUnsafeBufferPointer { input in
                    phase.withUnsafeBufferPointer { filter in
                        output.withUnsafeMutableBufferPointer { out in
                            vDSP_conv(input.baseAddress!, 1, filter.baseAddress!, 1, out.baseAddress!, 1,
                                      vDSP_Length(frames), vDSP_Length(taps))
                        }
                    }
                }
                vDSP.absolute(output, result: &output)
                vDSP.maximum(result, output, result: &result)
            }
            // Die letzten Samples bleiben für das nächste Stück.
            let tail = channel.suffix(taps - 1)
            history[c] = Array(tail)
        }
    }
}

/// Misst Lautheit und Spitzen von verschränkten Stereo-Samples (−1 … 1), stückweise.
public final class LoudnessMeter {
    public let sampleRate: Double
    public let channels: Int
    private let subBlockLength: Int
    private var setups: [vDSP_biquad_Setup] = []
    private var delays: [[Float]]
    private var filtered: [Float] = []
    /// Summe der gefilterten Quadrate je 100-ms-Abschnitt.
    private var subBlocks: [Double] = []
    private var partialSum: Double = 0
    private var partialCount = 0
    private var samplePeak: Float = 0
    private var truePeak: Float = 0
    private let interpolator: TruePeakInterpolator
    private var interpolated: [Float] = []

    public init(sampleRate: Double = AudioPipeline.sampleRate, channels: Int = AudioPipeline.channels) {
        self.sampleRate = sampleRate
        self.channels = channels
        subBlockLength = Int((sampleRate / 10).rounded())
        let shelf = KWeighting.shelf(sampleRate: sampleRate)
        let highPass = KWeighting.highPass(sampleRate: sampleRate)
        let coefficients = [shelf.b0, shelf.b1, shelf.b2, shelf.a1, shelf.a2,
                            highPass.b0, highPass.b1, highPass.b2, highPass.a1, highPass.a2]
        for _ in 0..<channels {
            setups.append(vDSP_biquad_CreateSetup(coefficients, 2)!)
        }
        delays = Array(repeating: [Float](repeating: 0, count: 2 * 2 + 2), count: channels)
        interpolator = TruePeakInterpolator(channels: channels)
    }

    deinit {
        for setup in setups { vDSP_biquad_DestroySetup(setup) }
    }

    public func process(_ samples: [Float]) {
        samples.withUnsafeBufferPointer { process($0) }
    }

    /// Verschränkte Samples, Anzahl ein Vielfaches der Kanäle.
    public func process(_ samples: UnsafeBufferPointer<Float>) {
        let frames = samples.count / channels
        guard frames > 0, let base = samples.baseAddress else { return }

        samplePeak = max(samplePeak, vDSP.maximumMagnitude(samples))
        interpolator.process(samples, into: &interpolated)
        truePeak = max(truePeak, vDSP.maximumMagnitude(interpolated))

        // Je Kanal filtern und die Quadrate in 100-ms-Abschnitte summieren.
        if filtered.count != frames * channels { filtered = [Float](repeating: 0, count: frames * channels) }
        filtered.withUnsafeMutableBufferPointer { out in
            for c in 0..<channels {
                delays[c].withUnsafeMutableBufferPointer { delay in
                    vDSP_biquad(setups[c], delay.baseAddress!, base + c, vDSP_Stride(channels),
                                out.baseAddress! + c * frames, 1, vDSP_Length(frames))
                }
            }
        }
        var position = 0
        while position < frames {
            let count = min(subBlockLength - partialCount, frames - position)
            var sum: Double = 0
            filtered.withUnsafeBufferPointer { buffer in
                for c in 0..<channels {
                    let slice = UnsafeBufferPointer(rebasing: buffer[(c * frames + position)..<(c * frames + position + count)])
                    sum += Double(vDSP.sumOfSquares(slice))
                }
            }
            partialSum += sum
            partialCount += count
            position += count
            if partialCount == subBlockLength {
                subBlocks.append(partialSum)
                partialSum = 0
                partialCount = 0
            }
        }
    }

    /// Ergebnis bis hierher. Ein angefangener Block zählt nicht, wie in der Norm.
    public func finish() -> LoudnessMeasurement {
        let blockLength = Double(4 * subBlockLength)
        var powers: [Double] = []
        if subBlocks.count >= 4 {
            powers.reserveCapacity(subBlocks.count - 3)
            for j in 3..<subBlocks.count {
                powers.append((subBlocks[j - 3] + subBlocks[j - 2] + subBlocks[j - 1] + subBlocks[j]) / blockLength)
            }
        }
        // Die Zwischenwerte liegen bei 1/8, 3/8, 5/8 und 7/8 eines Abstands; die Samples selbst
        // zählen mit.
        return LoudnessMeasurement(blockPowers: powers, samplePeak: Double(samplePeak),
                                   truePeak: Double(max(truePeak, samplePeak)))
    }
}

extension AudioPipeline {
    /// Misst Lautheit und Spitzen an genau den Daten, die übertragen würden: 44,1 kHz, 16 Bit,
    /// Stereo. Blockiert keinen Thread aus dem Pool.
    public static func measureLoudness(
        _ url: URL,
        progress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> LoudnessMeasurement {
        let source = try await AudioSource(url)
        return try await runBlocking { isCancelled in
            let meter = LoudnessMeter()
            var samples: [Float] = []
            _ = try readPCM16(source, progress: progress, isCancelled: isCancelled) { bytes in
                convertToFloat(bytes, into: &samples)
                meter.process(samples)
            }
            return meter.finish()
        }
    }
}
