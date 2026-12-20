import Foundation

public enum NetMDError: Error, Equatable, LocalizedError {
    /// Das Gerät ist nicht (mehr) angeschlossen.
    case deviceNotFound
    /// Das NetMD-Interface des Geräts wurde nicht gefunden.
    case interfaceNotFound
    /// Ein anderes Programm hat das Gerät geöffnet (Name des Prozesses, falls bekannt).
    case deviceBusy(String?)
    /// Die Verbindung wurde bereits geschlossen.
    case disconnected
    /// Fehler der USB-Schicht.
    case usb(String)
    /// Das Gerät kennt den Befehl nicht (Status 0x08).
    case notImplemented(String)
    /// Das Gerät hat den Befehl abgelehnt (Status 0x0a).
    case rejected(String)
    /// Das Gerät hat zu lange keine Antwort bereitgestellt.
    case replyTimeout
    /// Die Antwort war leer.
    case emptyReply
    /// Das Gerät unterstützt keine MiniDiscs.
    case notAMiniDiscRecorder

    public var errorDescription: String? {
        switch self {
        case .deviceNotFound:
            return String(localized: "Das Gerät wurde nicht gefunden. Ist es noch angeschlossen?", bundle: .module)
        case .interfaceNotFound:
            return String(localized: "Das NetMD-Interface des Geräts wurde nicht gefunden.", bundle: .module)
        case .deviceBusy(let owner):
            // Ganze Sätze je Fall, damit sie sich übersetzen lassen.
            let busy = if let owner {
                String(localized: "Das Gerät wird gerade von „\(owner)“ benutzt.", bundle: .module)
            } else {
                String(localized: "Das Gerät wird gerade von einem anderen Programm benutzt.", bundle: .module)
            }
            let hint = String(
                localized: "Es kann nur von einem Programm gleichzeitig verwendet werden, z. B. nicht zugleich von MacMiniDisc und Web MiniDisc im Browser. Beende das andere Programm und versuche es erneut.",
                bundle: .module
            )
            return busy + " " + hint
        case .disconnected:
            return String(localized: "Die Verbindung zum Gerät ist geschlossen.", bundle: .module)
        case .usb(let message):
            return String(localized: "USB-Fehler: \(message)", bundle: .module)
        case .notImplemented(let message):
            return String(localized: "Vom Gerät nicht unterstützt: \(message)", bundle: .module)
        case .rejected(let message):
            return String(localized: "Vom Gerät abgelehnt: \(message)", bundle: .module)
        case .replyTimeout:
            return String(localized: "Das Gerät antwortet nicht.", bundle: .module)
        case .emptyReply:
            return String(localized: "Das Gerät hat eine leere Antwort geschickt.", bundle: .module)
        case .notAMiniDiscRecorder:
            return String(localized: "Dieses Gerät unterstützt keine MiniDiscs.", bundle: .module)
        }
    }
}

func hexString(_ bytes: [UInt8]) -> String {
    bytes.map { String(format: "%02x", $0) }.joined()
}
