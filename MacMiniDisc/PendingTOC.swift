import NetMDKit

/// Merkt sich, ob die App das Inhaltsverzeichnis der Disc geändert hat, ohne dass der Player es
/// schon auf die Disc geschrieben hat. Solange das so ist, gibt ein Player wie der MZ-N707 die
/// Disc nicht heraus („Push STOP“). „Finalisieren“ lässt ihn sofort schreiben.
struct PendingTOC: Equatable {
    /// Es gibt etwas zu finalisieren.
    private(set) var isPending = false
    /// Zählt die Änderungen, damit ein Finalisieren, das vor einer weiteren Änderung begonnen
    /// hat, diese nicht als geschrieben abhakt.
    private(set) var generation = 0

    /// Die App schreibt gleich etwas ins Inhaltsverzeichnis.
    mutating func markChanged() {
        isPending = true
        generation += 1
    }

    /// Finalisieren ist fertig, begonnen bei Stand `startGeneration`.
    mutating func finalized(startedAt startGeneration: Int) {
        if startGeneration == generation { isPending = false }
    }

    /// Der Player meldet einen Zustand. „Schreibt Inhaltsverzeichnis“ heißt: Er schreibt von
    /// selbst (nach einigen Minuten oder nach Stopp am Gerät). Läuft gerade noch eine Änderung
    /// der App, kann die danach noch ausstehen.
    mutating func observe(_ state: DeviceState, changesRunning: Bool) {
        if state == .writingTOC && !changesRunning { isPending = false }
    }

    /// Andere Disc, Verbindung getrennt oder der Player hat schon alles geschrieben.
    mutating func reset() {
        isPending = false
    }
}
