import AudioPipeline
import Foundation
import NetMDKit

/// Ein Fehler, wie die App ihn zeigt: was passiert ist und was helfen kann.
struct Problem: Equatable, Identifiable {
    enum Kind: Equatable {
        /// Ein anderes Programm hat den Player geöffnet.
        case deviceBusy
        /// Der Player antwortet nicht (mehr).
        case notResponding
        /// Der Player ist weg oder wurde nicht gefunden.
        case deviceGone
        case writeProtected
        /// Gepresste Disc.
        case notWritable
        /// Zu wenig Spielzeit frei oder schon zu viele Titel.
        case discFull
        /// Der Platz für Titelnamen ist aufgebraucht.
        case titleSpaceFull
        /// Das Gerät hat einen Befehl abgelehnt.
        case rejected
        /// Das Gerät kennt den Befehl nicht.
        case unsupported
        /// Eine Audiodatei lässt sich nicht lesen.
        case audioFile
        case other
    }

    let id = UUID()
    var kind: Kind
    var title: String
    /// Was passiert ist, in einem oder zwei Sätzen.
    var message: String
    /// Was helfen kann, je ein Satz.
    var hints: [String] = []

    /// Neu verbinden kann helfen.
    var offersReconnect: Bool {
        [.deviceBusy, .notResponding, .deviceGone].contains(kind)
    }

    /// Meldung und Hinweise als ein Text, z. B. für eine Dialogbox.
    var text: String {
        guard !hints.isEmpty else { return message }
        return message + "\n\n" + hints.map { "• " + $0 }.joined(separator: "\n")
    }

    static func == (lhs: Problem, rhs: Problem) -> Bool {
        lhs.kind == rhs.kind && lhs.title == rhs.title && lhs.message == rhs.message && lhs.hints == rhs.hints
    }

    /// Eine einfache Meldung ohne Hinweise.
    static func plain(_ message: String) -> Problem {
        Problem(kind: .other, title: String(localized: "Das hat nicht geklappt"), message: message)
    }
}

/// Übersetzt Fehler in verständliche Meldungen mit Hinweisen, was hilft.
enum ErrorHelp {
    /// - Parameters:
    ///   - context: Was gerade passieren sollte, z. B. „Die Übertragung wurde abgebrochen.“;
    ///     steht vor der Meldung.
    ///   - device: Der Player, für den Hinweis auf USB-Hubs.
    static func problem(for error: Error, context: String? = nil, device: NetMDUSBDevice? = nil) -> Problem {
        var problem = classify(error, device: device)
        if let context { problem.message = context + " " + problem.message }
        return problem
    }

    private static func classify(_ error: Error, device: NetMDUSBDevice?) -> Problem {
        if let error = error as? NetMDError {
            switch error {
            case .deviceBusy(let owner):
                let message = owner.map {
                    String(localized: "„\($0)“ hat den Player geöffnet. Er lässt sich immer nur von einem Programm gleichzeitig benutzen.")
                } ?? String(localized: "Ein anderes Programm hat den Player geöffnet. Er lässt sich immer nur von einem Programm gleichzeitig benutzen.")
                return Problem(
                    kind: .deviceBusy,
                    title: String(localized: "Ein anderes Programm benutzt den Player"),
                    message: message,
                    hints: [
                        String(localized: "Beende das andere Programm. Oft ist es Web MiniDisc im Browser (Tab schließen, notfalls den Browser beenden), eine zweite MacMiniDisc oder eine virtuelle Maschine, an die der Player durchgereicht ist."),
                        String(localized: "Wähle danach „Erneut verbinden“."),
                    ]
                )
            case .replyTimeout, .emptyReply, .usb:
                return Problem(
                    kind: .notResponding,
                    title: String(localized: "Der Player antwortet nicht"),
                    message: error.localizedDescription,
                    hints: [
                        String(localized: "Zieh das USB-Kabel am Player ab, warte etwa fünf Sekunden und steck es wieder ein. Im Display sollte danach wieder die PC-Verbindung stehen (z. B. „PC → → MD“)."),
                        String(localized: "Hilft das nicht: Player ausschalten und wieder einschalten. Bei Batteriebetrieb eine frische Batterie einlegen oder das Netzteil anschließen."),
                        hubHint(device),
                    ]
                )
            case .deviceNotFound, .interfaceNotFound, .disconnected:
                return Problem(
                    kind: .deviceGone,
                    title: String(localized: "Keine Verbindung zum Player"),
                    message: error.localizedDescription,
                    hints: [
                        String(localized: "Prüfe, ob das USB-Kabel fest steckt, und steck den Player neu ein."),
                        hubHint(device),
                    ]
                )
            case .rejected:
                return Problem(
                    kind: .rejected,
                    title: String(localized: "Der Player hat den Befehl abgelehnt"),
                    message: error.localizedDescription,
                    hints: [
                        String(localized: "Drück am Player Stopp und versuch es noch einmal."),
                        String(localized: "Prüfe, ob die Disc schreibgeschützt oder voll ist und ob die Tastensperre (Hold) aus ist."),
                        String(localized: "Hilft das nicht: USB-Kabel abziehen und wieder einstecken."),
                    ]
                )
            case .notImplemented:
                return Problem(
                    kind: .unsupported,
                    title: String(localized: "Das kann dieser Player nicht"),
                    message: error.localizedDescription,
                    hints: [String(localized: "Nicht jeder NetMD-Player kann alles. Ältere Geräte nehmen zum Beispiel kein LP2 oder LP4 an; dann hilft SP.")]
                )
            case .notAMiniDiscRecorder:
                return Problem(kind: .unsupported, title: String(localized: "Kein MiniDisc-Gerät"), message: error.localizedDescription)
            }
        }
        if let error = error as? AudioPipelineError {
            return audioFile(error.localizedDescription)
        }
        return .plain(error.localizedDescription)
    }

    /// Hinweis auf Hubs und Adapter, genauer, wenn bekannt ist, dass einer dazwischen liegt.
    static func hubHint(_ device: NetMDUSBDevice?) -> String {
        if let hubs = device?.hubCount, hubs > 0 {
            return hubs == 1
                ? String(localized: "Zwischen Mac und Player liegt ein USB-Hub (auch Docks und Adapter mit mehreren Anschlüssen zählen). Steck den Player möglichst direkt am Mac ein, notfalls über einen einfachen USB-C-Adapter.")
                : String(localized: "Zwischen Mac und Player liegen \(hubs) USB-Hubs (auch Docks und Adapter mit mehreren Anschlüssen zählen). Steck den Player möglichst direkt am Mac ein, notfalls über einen einfachen USB-C-Adapter.")
        }
        return String(localized: "Hängt der Player an einem USB-Hub, Dock oder Mehrfach-Adapter, steck ihn direkt am Mac ein. Manche Hubs liefern zu wenig Strom oder verlieren die Verbindung zu älteren USB-Geräten.")
    }

    /// Die Disc lässt sich nicht beschreiben.
    static func notWritable(_ disc: Disc) -> Problem {
        if disc.writeProtected {
            return Problem(
                kind: .writeProtected,
                title: String(localized: "Die Disc ist schreibgeschützt"),
                message: String(localized: "Auf diese Disc kann gerade nichts geschrieben werden."),
                hints: [String(localized: "Wirf die Disc aus und schieb den kleinen Schieber an ihrer Kante so, dass das Loch geschlossen ist. Leg sie dann wieder ein.")]
            )
        }
        return Problem(
            kind: .notWritable,
            title: String(localized: "Die Disc ist nicht beschreibbar"),
            message: String(localized: "Das ist eine gepresste MiniDisc (z. B. ein gekauftes Album). Sie lässt sich nur abspielen."),
            hints: [String(localized: "Leg eine beschreibbare MiniDisc ein.")]
        )
    }

    /// Zu wenig Platz für neue Titel.
    static func discFull(_ detail: String, titleCount: Int? = nil) -> Problem {
        let what = switch titleCount {
        case 1: String(localized: "Der Titel passt nicht mehr auf die Disc.")
        case let count?: String(localized: "Die \(count) Titel passen nicht mehr auf die Disc.")
        case nil: String(localized: "Die Titel passen nicht mehr auf die Disc.")
        }
        return Problem(
            kind: .discFull,
            title: String(localized: "Auf der Disc ist nicht genug Platz"),
            message: what + " " + detail,
            hints: [
                String(localized: "Lösch Titel, die du nicht mehr brauchst."),
                String(localized: "Wähl für neue Titel LP2 (doppelte Spielzeit) oder LP4 (vierfache)."),
                String(localized: "Oder leg eine andere Disc ein."),
            ]
        )
    }

    /// Der Platz für Titelnamen reicht nicht.
    static func titleSpaceFull() -> Problem {
        Problem(
            kind: .titleSpaceFull,
            title: String(localized: "Kein Platz mehr für Titelnamen"),
            message: String(localized: "Eine MiniDisc hat nur begrenzt Platz für Namen, insgesamt knapp 1800 Zeichen. Der neue Name passt nicht mehr hinein."),
            hints: [String(localized: "Wähl einen kürzeren Namen oder kürze die Namen anderer Titel oder Gruppen.")]
        )
    }

    static func audioFile(_ message: String) -> Problem {
        Problem(
            kind: .audioFile,
            title: String(localized: "Die Datei lässt sich nicht übertragen"),
            message: message,
            hints: [
                String(localized: "Prüfe, ob sie sich in QuickTime Player abspielen lässt."),
                String(localized: "Kopiergeschützte Titel und Streams, z. B. aus Apple Music, lassen sich nicht übertragen."),
            ]
        )
    }
}
