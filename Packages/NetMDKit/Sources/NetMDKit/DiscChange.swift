// Erkennt anhand zweier Statusabfragen, ob eine Disc eingelegt oder entnommen wurde.
// Web MiniDisc Pro fragt dafür den Gerätestatus regelmäßig ab; ein eigenes Ereignis
// für den Disc-Wechsel kennt NetMD nicht.

import Foundation

/// Was sich zwischen zwei Statusabfragen an der Disc geändert hat.
public enum DiscChange: Sendable, Equatable {
    case none
    /// Eine Disc ist jetzt eingelegt und gelesen (vorher keine oder noch beim Einlesen).
    case inserted
    /// Die Disc wurde entnommen oder wird gerade neu eingelesen.
    case removed
}

extension DeviceStatus {
    /// Vergleicht zwei Abfragen.
    ///
    /// `discPresent` ist auch während „Liest Inhaltsverzeichnis“ `false` (wie in netmd-js).
    /// Ein Wechsel innerhalb einer Abfragepause erscheint daher meist als `removed` und danach
    /// als `inserted`. Wird eine Disc so schnell getauscht, dass keine Abfrage den Zwischenstand
    /// sieht, bleibt der Wechsel unbemerkt; dann hilft ⌘R.
    public static func discChange(from previous: DeviceStatus, to current: DeviceStatus) -> DiscChange {
        switch (previous.discPresent, current.discPresent) {
        case (false, true): return .inserted
        case (true, false): return .removed
        default: return .none
        }
    }
}
