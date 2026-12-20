// Das Inhaltsverzeichnis (TOC) sofort auf die Disc schreiben lassen.
//
// Nach einer Bearbeitung (Titel umbenennen, verschieben, löschen …) hält ein Player die
// Änderungen zunächst nur im Speicher. Ein Sony MZ-N707 schreibt sie erst nach etwa drei
// Minuten oder wenn man am Gerät Stopp drückt. Bis dahin gibt er die Disc nicht heraus und
// zeigt „Push STOP“.
//
// Einen eigenen NetMD-Befehl „TOC schreiben“ gibt es nicht; netmd-js, Web MiniDisc Pro und
// linux-minidisc kennen keinen (der Weg über den Factory-Modus bleibt hier bewusst außen vor).
// Gemessen am MZ-N707 am 12.12.2026: Auf den Standardbefehl `release` (ff 0100 …) meldet er
// nach höchstens zwei Sekunden den Betriebszustand „schreibt TOC“ (0xff24) und ist nach sieben
// bis neun Sekunden wieder bereit; danach lässt sich die Disc entnehmen. Der Stopp-Befehl
// 18c5 reicht dafür nicht.

import Foundation

/// Ergebnis von `NetMDInterface.writeTOC()`.
public enum TOCWriteResult: Sendable, Equatable {
    /// Der Player hat das Schreiben gemeldet und ist fertig.
    case written
    /// Der Player hat kein Schreiben gemeldet: Es stand nichts aus, oder dieses Gerät schreibt
    /// auf `release` hin nicht.
    case notObserved
}

extension NetMDInterface {
    /// Lässt den Player ausstehende Änderungen am Inhaltsverzeichnis jetzt auf die Disc
    /// schreiben und wartet, bis er fertig ist.
    ///
    /// - Parameters:
    ///   - startTimeout: so lange wartet die Funktion darauf, dass der Player das Schreiben meldet.
    ///   - finishTimeout: so lange darf das Schreiben danach höchstens dauern.
    ///   - pollInterval: Abstand der Statusabfragen.
    public func writeTOC(
        startTimeout: Duration = .seconds(4),
        finishTimeout: Duration = .seconds(30),
        pollInterval: Duration = .milliseconds(250)
    ) async throws -> TOCWriteResult {
        try await release()
        let clock = ContinuousClock()
        let start = clock.now
        var writingSince: ContinuousClock.Instant?
        while true {
            let state = try await getOperatingState()
            if state == .writingTOC {
                if writingSince == nil { writingSince = clock.now }
            } else if writingSince != nil {
                return .written
            }
            if let writingSince {
                if clock.now - writingSince >= finishTimeout { throw NetMDError.replyTimeout }
            } else if clock.now - start >= startTimeout {
                return .notObserved
            }
            try await Task.sleep(for: pollInterval)
        }
    }
}
