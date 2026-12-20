// De-Emphasis für Audio-CDs mit Pre-Emphasis.
//
// Manche frühe CDs (vor allem bis Mitte der 80er) sind mit angehobenen Höhen gemastert; das
// Kontrollbit im Inhaltsverzeichnis sagt es. Ein CD-Spieler senkt die Höhen beim Abspielen
// wieder ab, mit dem Gegenstück zur Anhebung: einem Kuhschwanzfilter erster Ordnung mit den
// Zeitkonstanten 50 µs (Pol, 3183 Hz) und 15 µs (Nullstelle, 10 610 Hz), also bis zu 10,5 dB
// weniger in den Höhen. Ohne diesen Filter klingt so eine CD auf der MiniDisc spitz und zischelnd.
//
// Die Koeffizienten sind das beste digitale Filter erster Ordnung für 44,1 kHz: Pol und
// Nullstelle so gewählt, dass der Frequenzgang zwischen 10 Hz und 20 kHz höchstens 0,08 dB vom
// analogen Vorbild abweicht (Minimax-Anpassung, Verstärkung 1 bei 0 Hz). Die bilineare
// Transformation wiche bis 16 kHz um fast 1 dB ab, mit vorverzerrten Eckfrequenzen um 2,5 dB.

import Accelerate
import Foundation

/// De-Emphasis-Filter für 16-Bit-Stereo mit 44,1 kHz. Behält seinen Zustand über Aufrufe
/// hinweg: aufeinanderfolgende Stücke eines Titels (oder lückenlos aufeinanderfolgender Titel)
/// gehen ohne Knacken ineinander über.
public struct DeEmphasis {
    /// y[n] = b0·x[n] + b1·x[n−1] − a1·y[n−1]
    public static let b0 = 0.46055540449968746
    public static let b1 = -0.08734896354752242
    public static let a1 = -0.626793559047835

    /// Die Zeitkonstanten der Pre-Emphasis (Red Book): 50 µs und 15 µs.
    public static let poleTime = 50e-6
    public static let zeroTime = 15e-6

    private var left: vDSP.Biquad<Float>
    private var right: vDSP.Biquad<Float>

    public init() {
        let coefficients = [Self.b0, Self.b1, 0, Self.a1, 0]
        left = vDSP.Biquad(coefficients: coefficients, channelCount: 1, sectionCount: 1, ofType: Float.self)!
        right = vDSP.Biquad(coefficients: coefficients, channelCount: 1, sectionCount: 1, ofType: Float.self)!
    }

    /// Filtert verschränkte 16-Bit-Stereo-Samples (Little Endian, wie im WAV) an Ort und Stelle.
    /// `data.count` muss ein Vielfaches von 4 sein.
    public mutating func process(_ data: inout Data) {
        let frames = data.count / 4
        guard frames > 0 else { return }
        var leftIn = [Float](repeating: 0, count: frames)
        var rightIn = [Float](repeating: 0, count: frames)
        data.withUnsafeBytes { raw in
            let samples = raw.bindMemory(to: Int16.self).baseAddress!
            vDSP_vflt16(samples, 2, &leftIn, 1, vDSP_Length(frames))
            vDSP_vflt16(samples + 1, 2, &rightIn, 1, vDSP_Length(frames))
        }
        var leftOut = left.apply(input: leftIn)
        var rightOut = right.apply(input: rightIn)
        var low: Float = -32_768
        var high: Float = 32_767
        vDSP_vclip(leftOut, 1, &low, &high, &leftOut, 1, vDSP_Length(frames))
        vDSP_vclip(rightOut, 1, &low, &high, &rightOut, 1, vDSP_Length(frames))
        data.withUnsafeMutableBytes { raw in
            let samples = raw.bindMemory(to: Int16.self).baseAddress!
            // Auf die nächste ganze Zahl gerundet.
            vDSP_vfixr16(leftOut, 1, samples, 2, vDSP_Length(frames))
            vDSP_vfixr16(rightOut, 1, samples + 1, 2, vDSP_Length(frames))
        }
    }

    /// Verstärkung des Filters bei `frequency` Hz in dB.
    public static func response(at frequency: Double, sampleRate: Double = 44_100) -> Double {
        let omega = 2 * Double.pi * frequency / sampleRate
        // H(e^jω) = (b0 + b1·e^−jω) / (1 + a1·e^−jω)
        let numerator = hypot(b0 + b1 * cos(omega), -b1 * sin(omega))
        let denominator = hypot(1 + a1 * cos(omega), -a1 * sin(omega))
        return 20 * log10(numerator / denominator)
    }

    /// Verstärkung des analogen Vorbilds (1 + jωτ₂) / (1 + jωτ₁) in dB.
    public static func analogResponse(at frequency: Double) -> Double {
        let omega = 2 * Double.pi * frequency
        return 20 * log10(hypot(1, omega * zeroTime) / hypot(1, omega * poleTime))
    }
}
