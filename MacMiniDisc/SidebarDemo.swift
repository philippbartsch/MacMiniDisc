import Foundation
import NetMDKit

/// Testhilfe für Bildschirmfotos ohne Player: `-sidebarDemo waiting` zeigt eine erfundene Disc mit
/// Gruppen und eine Warteschlange, als wäre ein Player angeschlossen. Weitere Fälle: `transfer`
/// (eine Übertragung läuft), `cancelling` (dieselbe, nach „Abbrechen“), `nofit` (die wartenden
/// Titel passen nicht), `empty` (leere Warteschlange), `full` (so viele wartende Titel, dass die
/// Seitenleiste „+ 2 weitere“ zeigt, und vier Einträge unter der Disc: die Seitenleiste, nach der
/// sich die kleinste Fensterhöhe richtet). Übersieht dabei alle
/// angeschlossenen Player. Nur im Debug-Build.
enum SidebarDemo {
    enum Scenario: String {
        case waiting, transfer, cancelling, nofit, empty, full
    }

    #if DEBUG
    static let scenario: Scenario? = UserDefaults.standard.string(forKey: "sidebarDemo").flatMap { value in
        value == "YES" ? .waiting : Scenario(rawValue: value)
    }
    #else
    static let scenario: Scenario? = nil
    #endif

    static var isOn: Bool { scenario != nil }

    #if DEBUG
    /// 80-Minuten-Disc mit zwei Gruppen und Titeln ohne Gruppe. Während der Übertragung steht der
    /// erste übertragene Titel schon darauf.
    static func disc(for scenario: Scenario) -> Disc {
        var titles: [(String, Int)] = [
            ("Morgenlicht", 232), ("Küstenstraße", 228), ("Leuchtturm", 301), ("Ebbe", 197), ("Möwen", 254),
            ("Nachtzug", 305), ("Funkstille", 211), ("Bahnsteig 4", 266), ("Abspann", 342),
            ("Demo 1", 188), ("Demo 2", 203),
        ]
        if scenario == .transfer || scenario == .cancelling { titles.append(("Abendrot", 252)) }
        let tracks = titles.enumerated().map { index, entry in
            DiscTrack(index: index, title: entry.0, fullWidthTitle: "", duration: entry.1 * framesPerSecond,
                      encoding: .sp, channels: .stereo, flags: .unprotected)
        }
        // Wie in netmd-js: Gruppe 0 ohne Titel hält die Titel ohne Gruppe.
        // `full` hat eine dritte Gruppe, also vier Einträge unter der Disc.
        let groups = scenario == .full ? [
            DiscGroup(index: 0, title: nil, fullWidthTitle: nil, tracks: Array(tracks[10...])),
            DiscGroup(index: 1, title: "Seite A", fullWidthTitle: nil, tracks: Array(tracks[0..<5])),
            DiscGroup(index: 2, title: "Seite B", fullWidthTitle: nil, tracks: Array(tracks[5..<9])),
            DiscGroup(index: 3, title: "Bonus", fullWidthTitle: nil, tracks: Array(tracks[9..<10])),
        ] : [
            DiscGroup(index: 0, title: nil, fullWidthTitle: nil, tracks: Array(tracks[9...])),
            DiscGroup(index: 1, title: "Seite A", fullWidthTitle: nil, tracks: Array(tracks[0..<5])),
            DiscGroup(index: 2, title: "Seite B", fullWidthTitle: nil, tracks: Array(tracks[5..<9])),
        ]
        let total = (80 * 60 + 59) * framesPerSecond
        // Für „passt nicht“ ist die Disc fast voll (eine längere Aufnahme belegte den Rest).
        let used = scenario == .nofit ? (76 * 60 + 40) * framesPerSecond : tracks.reduce(0) { $0 + $1.duration }
        return Disc(title: "Roadtrip 98", fullWidthTitle: "", writable: true, writeProtected: false,
                    usedFrames: used, totalFrames: total, leftFrames: total - used, trackCount: tracks.count, groups: groups)
    }

    /// Titel der Warteschlange für den Fall.
    static func items(for scenario: Scenario) -> (items: [UploadItem], running: Bool) {
        func item(_ title: String, _ seconds: Double, _ state: UploadItem.State = .waiting,
                  released: Bool = false) -> UploadItem {
            UploadItem(id: UUID(), url: URL(fileURLWithPath: "/Users/Shared/Musik/\(title).flac"), title: title,
                       duration: seconds, mode: .sp, state: state, isReleased: released)
        }
        switch scenario {
        case .empty:
            return ([], false)
        case .waiting, .nofit:
            return ([item("Abendrot", 252), item("Sandbank", 228), item("Fernweh", 305), item("Heimweg", 211)], false)
        case .full:
            return ([item("Abendrot", 252), item("Sandbank", 228), item("Fernweh", 305), item("Heimweg", 211),
                     item("Polarlicht", 244), item("Zugvögel", 198), item("Treibgut", 263)], false)
        case .transfer, .cancelling:
            return ([item("Abendrot", 252, .done(track: 11), released: true),
                     item("Sandbank", 228, .transferring(0.42), released: true),
                     item("Fernweh", 305, scenario == .cancelling ? .cancelled : .waiting, released: true),
                     item("Heimweg", 211)], true)
        }
    }
    #endif
}
