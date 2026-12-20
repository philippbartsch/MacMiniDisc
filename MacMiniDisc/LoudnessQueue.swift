import AudioPipeline
import Foundation

/// Lautstärke der Titel beim Übertragen angleichen.
enum LoudnessMode: String, CaseIterable, Identifiable {
    case off, track, album

    var id: Self { self }

    var label: String {
        switch self {
        case .off: return String(localized: "Aus")
        case .track: return String(localized: "Pro Titel")
        case .album: return String(localized: "Pro Album")
        }
    }

    var detail: String {
        switch self {
        case .off:
            return String(localized: "Die Titel gehen unverändert auf die Disc.")
        case .track:
            return String(localized: "Jeder Titel wird auf die Ziel-Lautheit gebracht.")
        case .album:
            return String(localized: "Titel desselben Albums bekommen eine gemeinsame Anpassung und behalten ihr Verhältnis zueinander; Titel ohne Album werden einzeln angepasst.")
        }
    }
}

/// Stand der Lautheitsmessung eines Titels in der Warteschlange.
enum LoudnessState: Equatable {
    case pending
    case measuring
    case measured(LoudnessMeasurement)
    case failed(String)

    var measurement: LoudnessMeasurement? {
        if case .measured(let measurement) = self { return measurement }
        return nil
    }

    var isDone: Bool {
        switch self {
        case .measured, .failed: return true
        case .pending, .measuring: return false
        }
    }
}

/// Was beim Aufbereiten eines Titels mit der Lautstärke geschieht.
enum AdjustmentStatus: Equatable {
    /// Angleichen ist aus.
    case off
    /// Eine Messung, die dafür nötig ist, fehlt noch.
    case waiting
    /// Der Titel ließ sich nicht messen; er bleibt unverändert.
    case unmeasurable
    case ready(LoudnessAdjustment)

    /// Die Anpassung für die Pipeline; `nil` lässt die Daten bitgleich.
    var adjustment: LoudnessAdjustment? {
        if case .ready(let adjustment) = self, !adjustment.isNeutral { return adjustment }
        return nil
    }
}

enum LoudnessPlanner {
    static let targetRange = -23.0 ... -9.0

    /// Schlüssel, unter dem Titel als ein Album zählen: Album und, falls vorhanden, Albuminterpret.
    static func albumKey(album: String?, albumArtist: String?) -> String? {
        guard let album = album?.trimmingCharacters(in: .whitespaces), !album.isEmpty else { return nil }
        let artist = albumArtist?.trimmingCharacters(in: .whitespaces) ?? ""
        return artist.isEmpty ? album : "\(album)\u{1F}\(artist)"
    }

    /// Die Anpassung für `item`. Im Album-Modus zählen alle Titel desselben Albums in der
    /// Warteschlange, auch schon übertragene, damit ein Album gleich behandelt wird.
    static func status(for item: UploadItem, in items: [UploadItem], mode: LoudnessMode, target: Double) -> AdjustmentStatus {
        switch mode {
        case .off:
            return .off
        case .album where item.albumKey != nil:
            let album = items.filter { $0.albumKey == item.albumKey }
            guard album.allSatisfy(\.loudness.isDone) else { return .waiting }
            let measurements = album.compactMap(\.loudness.measurement)
            guard !measurements.isEmpty else { return .unmeasurable }
            return .ready(LoudnessAdjustment.plan(LoudnessMeasurement.combined(measurements), target: target))
        case .track, .album:
            switch item.loudness {
            case .pending, .measuring: return .waiting
            case .failed: return .unmeasurable
            case .measured(let measurement): return .ready(LoudnessAdjustment.plan(measurement, target: target))
            }
        }
    }

    /// Titel, deren Messung `item` braucht (er selbst und im Album-Modus sein Album).
    static func dependencies(of item: UploadItem, in items: [UploadItem], mode: LoudnessMode) -> [UUID] {
        switch mode {
        case .off: return []
        case .album where item.albumKey != nil: return items.filter { $0.albumKey == item.albumKey }.map(\.id)
        case .track, .album: return [item.id]
        }
    }
}

/// Anzeige in der Warteschlange, z. B. „−14,2 LUFS · −1,8 dB“. Zahlen folgen `locale`.
struct LoudnessLabel: Equatable {
    let text: String
    let help: String
    let isLimited: Bool

    static func make(state: LoudnessState, status: AdjustmentStatus, applied: LoudnessAdjustment?,
                     mode: LoudnessMode, locale: Locale = .current) -> LoudnessLabel? {
        if let applied {
            return LoudnessLabel(text: gainText(applied, locale: locale), help: help(applied, .applied, locale: locale),
                                 isLimited: applied.isLimited)
        }
        guard mode != .off else { return nil }
        switch state {
        case .pending, .measuring:
            return LoudnessLabel(text: String(localized: "misst …"), help: String(localized: "Die Lautheit wird gemessen."),
                                 isLimited: false)
        case .failed(let message):
            return LoudnessLabel(text: String(localized: "nicht messbar"),
                                 help: String(localized: "Die Lautheit ließ sich nicht messen (\(message)). Der Titel bleibt unverändert."),
                                 isLimited: false)
        case .measured(let measurement):
            let loudness = measurement.integratedLoudness.map { "\(number($0, locale: locale)) LUFS" } ?? String(localized: "Stille")
            switch status {
            case .ready(let adjustment):
                let peak = number(measurement.truePeakDB, locale: locale)
                return LoudnessLabel(text: "\(loudness) · \(gainText(adjustment, locale: locale))",
                                     help: String(localized: "Gemessen: \(loudness), True Peak \(peak) dBTP.") + "\n"
                                        + help(adjustment, mode == .album ? .album : .track, locale: locale),
                                     isLimited: adjustment.isLimited)
            case .waiting:
                return LoudnessLabel(text: String(localized: "\(loudness) · Album misst …"),
                                     help: String(localized: "Die übrigen Titel des Albums werden noch gemessen."), isLimited: false)
            case .off, .unmeasurable:
                return LoudnessLabel(text: loudness, help: String(localized: "Gemessen: \(loudness)."), isLimited: false)
            }
        }
    }

    /// „−6,8 dB“, „+3,1 dB“, „+4,0 dB (begrenzt)“, „0,0 dB“.
    static func gainText(_ adjustment: LoudnessAdjustment, locale: Locale = .current) -> String {
        let gain = signedGain(adjustment, locale: locale)
        return adjustment.isLimited ? String(localized: "\(gain) (begrenzt)") : gain
    }

    /// „−6,8 dB“, „+3,1 dB“, ohne den Hinweis auf den Begrenzer.
    private static func signedGain(_ adjustment: LoudnessAdjustment, locale: Locale) -> String {
        let value = (adjustment.gain * 10).rounded() / 10
        let sign = value > 0 ? "+" : ""
        return "\(sign)\(number(value, locale: locale)) dB"
    }

    /// Wofür eine Anpassung im Tooltip steht.
    private enum Use {
        /// Mit ihr wurde der Titel übertragen.
        case applied
        /// Geplant, pro Titel.
        case track
        /// Geplant, gemeinsam für das Album.
        case album
    }

    /// Ganze Sätze, damit sie sich übersetzen lassen.
    private static func help(_ adjustment: LoudnessAdjustment, _ use: Use, locale: Locale) -> String {
        let gain = signedGain(adjustment, locale: locale)
        let summary = switch use {
        case .applied: String(localized: "Angewendet: \(gain).")
        case .track: String(localized: "Anpassung: \(gain).")
        case .album: String(localized: "Anpassung (Album gemeinsam): \(gain).")
        }
        var sentences = [summary]
        if adjustment.ceiling != nil {
            sentences.append(adjustment.limiting >= 0.05
                ? String(localized: "Ein Begrenzer hält die Spitzen unter −1 dBTP und dämpft sie um bis zu \(number(adjustment.limiting, locale: locale)) dB.")
                : String(localized: "Ein Begrenzer hält die Spitzen unter −1 dBTP."))
        }
        if adjustment.isReduced {
            let maximum = number(LoudnessAdjustment.maximumLimiting, locale: locale)
            sentences.append(String(localized: "Die Anhebung ist gekürzt, damit der Begrenzer höchstens \(maximum) dB dämpft."))
        }
        return sentences.joined(separator: " ")
    }

    /// Eine Nachkommastelle im Zahlenformat von `locale`, mit typografischem Minus: „−6,8“ (de), „−6.8“ (en).
    static func number(_ value: Double, locale: Locale = .current) -> String {
        let rounded = (value * 10).rounded() / 10
        return (rounded == 0 ? 0 : rounded)
            .formatted(.number.precision(.fractionLength(1)).grouping(.never).locale(locale))
            .replacingOccurrences(of: "-", with: "−")
    }
}
