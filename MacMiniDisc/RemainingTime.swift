import Foundation

/// Wie schnell der Player die Titel annimmt, in Sekunden Spielzeit je Sekunde Übertragung. Vor der
/// ersten Messung gelten übliche Werte, danach zählt vor allem das Tempo der letzten halben Minute:
/// Player, USB-Hub und Modus machen viel aus.
struct TransferSpeed {
    /// Was je Titel dazukommt: ankündigen, benennen, bestätigen. Vor allem schreibt der Player
    /// nach dem letzten Byte noch seinen Puffer weg (MZ-N707 in SP: rund 7 s).
    static let perTrack: TimeInterval = 7
    /// So viele Sekunden zählt das bisherige Tempo gegen eine neue Messung.
    static let smoothing: TimeInterval = 30
    /// Kürzere Abstände werden nicht gemessen, sie schwanken zu stark.
    static let shortestSample: TimeInterval = 1

    /// SP: MZ-N707, etwa 340 KB/s. LP2 und LP4 sind viel kleiner, das Gerät kodiert dort nichts
    /// mehr; Werte eines Tests des MZ-N1 auf minidisc.org.
    static func typical(_ mode: RecordingMode) -> Double {
        switch mode {
        case .sp: 1.9
        case .lp2: 16
        case .lp4: 30
        }
    }

    private struct Sample {
        let id: UUID
        let played: TimeInterval
        let date: Date
    }

    private var speeds: [RecordingMode: Double] = [:]
    private var last: Sample?

    func speed(_ mode: RecordingMode) -> Double {
        speeds[mode] ?? Self.typical(mode)
    }

    /// Der Titel `id` ist bis `played` (Sekunden Spielzeit) beim Player angekommen.
    mutating func observe(_ id: UUID, mode: RecordingMode, played: TimeInterval, at date: Date) {
        guard played > 0, let last, last.id == id, played >= last.played else {
            self.last = Sample(id: id, played: played, date: date)
            return
        }
        let elapsed = date.timeIntervalSince(last.date)
        guard elapsed >= Self.shortestSample else { return }
        let old = speed(mode)
        let weight = 1 - exp(-elapsed / Self.smoothing)
        // Stockt die Übertragung einmal lange, soll die Restzeit nicht ins Absurde wachsen.
        speeds[mode] = max(old + ((played - last.played) / elapsed - old) * weight, Self.typical(mode) / 4)
        self.last = Sample(id: id, played: played, date: date)
    }

    /// Dauer der Übertragung für `seconds` Spielzeit, verteilt auf `tracks` Titel.
    func transferTime(_ seconds: TimeInterval, mode: RecordingMode, tracks: Int = 1) -> TimeInterval {
        seconds / speed(mode) + Double(tracks) * Self.perTrack
    }
}

/// Die geschätzte Restzeit in ganzen Minuten, wie Warteschlange und Display sie zeigen.
enum RemainingTime {
    /// Auf ganze Minuten gerundet; 0 heißt weniger als eine Minute. `shown` ist der Wert, der
    /// gerade zu sehen ist: Er steigt erst, wenn die Schätzung deutlich darüber liegt, damit die
    /// Anzeige an der Grenze zwischen zwei Minuten nicht hin und her springt.
    static func minutes(_ seconds: TimeInterval, shown: Int?) -> Int {
        let minutes = seconds < 60 ? 0 : Int((seconds / 60).rounded())
        guard let shown, minutes > shown else { return minutes }
        let limit: TimeInterval = shown == 0 ? 90 : Double(shown + 1) * 60
        return seconds < limit ? shown : minutes
    }

    /// „Noch etwa 12 Minuten“.
    static func text(minutes: Int) -> String {
        switch minutes {
        case ..<1: String(localized: "Noch weniger als 1 Minute")
        case 1: String(localized: "Noch etwa 1 Minute")
        default: String(localized: "Noch etwa \(minutes) Minuten")
        }
    }

    /// Kurz fürs Display, in der Sprache der Geräte: „12 MIN“, „<1 MIN“.
    static func displayText(minutes: Int) -> String {
        minutes < 1 ? "<1 MIN" : "\(minutes) MIN"
    }
}
