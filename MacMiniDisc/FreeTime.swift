import Foundation
import NetMDKit

/// Freie Zeit auf der Disc im gewählten Aufnahmemodus. Der Player meldet sie in SP; in LP2
/// passt doppelt, in LP4 viermal so viel Musik auf denselben Platz (eine Sound Group fasst
/// zwei bzw. vier Frames). Web MiniDisc Pro rechnet mit denselben Faktoren, ohne Abzug je Titel.
enum FreeTime {
    /// Wie oft die SP-Zeit in diesem Modus auf die Disc passt.
    static func factor(_ mode: RecordingMode) -> Int {
        mode.wireformat.framesPerSoundGroup
    }

    /// Freie Frames (512 pro Sekunde Spielzeit) in diesem Modus.
    static func frames(_ disc: Disc, in mode: RecordingMode) -> Int {
        disc.leftFrames * factor(mode)
    }

    /// „2:18:16 frei in LP2“.
    static func text(_ disc: Disc, in mode: RecordingMode) -> String {
        let time = formatFrames(frames(disc, in: mode))
        return String(localized: "\(time) frei in \(mode.label)")
    }

    /// Alle drei Werte für den Tooltip.
    static func help(_ disc: Disc) -> String {
        let values = RecordingMode.allCases
            .map { "\($0.label) \(formatFrames(frames(disc, in: $0)))" }
            .joined(separator: " · ")
        return String(localized: "Frei: \(values). Der Player meldet die freie Zeit in SP; in LP2 passt doppelt, in LP4 viermal so viel darauf. Die Anzeige folgt dem Aufnahmemodus für neue Titel.")
    }
}
