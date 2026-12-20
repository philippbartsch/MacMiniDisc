// Port von getTrackGroupList aus netmd-interface.ts (netmd-js, GPL-2.0).
//
// Gruppen stehen im Disc-Titel: „0;Disc-Titel//1-3;Gruppe A//4;Gruppe B//“.
// Jeder Eintrag endet mit „//“. „0;“ markiert den eigentlichen Disc-Titel, alle anderen Einträge
// sind „Bereich;Name“ mit Titelnummern ab 1. Der vollbreite Disc-Titel enthält dieselbe
// Struktur in vollbreiten Zeichen („０；…／／１－３；…／／“).

import Foundation

/// Eine Gruppe von Tracks, wie sie im Disc-Titel steht.
public struct TrackGroupEntry: Sendable, Equatable {
    /// Name der Gruppe, `nil` für die Tracks ohne Gruppe.
    public var title: String?
    public var fullWidthTitle: String?
    /// Track-Nummern ab 0.
    public var tracks: [Int]

    public init(title: String?, fullWidthTitle: String?, tracks: [Int]) {
        self.title = title
        self.fullWidthTitle = fullWidthTitle
        self.tracks = tracks
    }
}

/// Liest die Gruppen aus den rohen Disc-Titeln.
///
/// Wie in netmd-js steht eine Gruppe „ohne Gruppe“ mit allen übrigen Tracks vorne, sofern es
/// solche Tracks gibt. Abweichend von netmd-js bricht der Parser bei fehlerhaften Einträgen nicht
/// ab, sondern überspringt sie, damit die Disc trotzdem lesbar bleibt:
/// - Bereich ist keine Zahl (netmd-js: Assertion), z. B. bei einem Disc-Titel „Mix; Vol 2//“
/// - Bereich beginnt hinter dem letzten Track (netmd-js: Assertion)
/// - Track steht schon in einer anderen Gruppe (netmd-js: Fehler): bleibt in der ersten Gruppe
public func parseTrackGroups(rawTitle: String, rawFullWidthTitle: String, trackCount: Int) -> [TrackGroupEntry] {
    var result: [TrackGroupEntry] = []
    var assigned = Set<Int>()

    if rawTitle.contains("//") {
        let fullWidthEntries = rawFullWidthTitle.components(separatedBy: "／／")

        for entry in rawTitle.components(separatedBy: "//") {
            guard !entry.isEmpty, !entry.hasPrefix("0;"), let separator = entry.firstIndex(of: ";") else { continue }
            let range = String(entry[..<separator])
            guard !range.isEmpty else { continue }
            let name = String(entry[entry.index(after: separator)...])

            let fullWidthRange = NetMDText.halfWidthToFullWidthRange(range)
            let fullWidthName = fullWidthEntries
                .first { $0.hasPrefix(fullWidthRange) }
                .map { String($0.dropFirst(fullWidthRange.count + 1)) }

            let bounds = range.split(separator: "-", omittingEmptySubsequences: false)
            guard let first = Int(bounds[0]),
                  let last = Int(bounds.count > 1 ? bounds[1] : bounds[0]),
                  first >= 1
            else {
                NetMDLog.protocol.debug("Gruppe übersprungen, Bereich unlesbar: \(entry, privacy: .public)")
                continue
            }
            // Gruppen werden beim Löschen eines Tracks nicht immer angepasst (Kommentar in netmd-js).
            let clampedLast = min(last, trackCount)
            guard first <= clampedLast else {
                NetMDLog.protocol.debug("Gruppe übersprungen, Bereich außerhalb der Disc: \(entry, privacy: .public)")
                continue
            }

            var tracks: [Int] = []
            for track in (first - 1)..<clampedLast {
                if assigned.contains(track) {
                    NetMDLog.protocol.debug("Track \(track) steht in zwei Gruppen, bleibt in der ersten")
                    continue
                }
                assigned.insert(track)
                tracks.append(track)
            }
            result.append(TrackGroupEntry(title: name, fullWidthTitle: fullWidthName, tracks: tracks))
        }
    }

    let ungrouped = (0..<trackCount).filter { !assigned.contains($0) }
    if !ungrouped.isEmpty {
        result.insert(TrackGroupEntry(title: nil, fullWidthTitle: nil, tracks: ungrouped), at: 0)
    }
    return result
}

extension NetMDInterface {
    /// Entspricht `getTrackGroupList`: liest beide Disc-Titel und die Titelanzahl.
    public func getTrackGroupList() async throws -> [TrackGroupEntry] {
        let rawTitle = try await getRawDiscTitle()
        let trackCount = try await getTrackCount()
        let rawFullWidthTitle = try await getRawDiscTitle(fullWidth: true)
        return parseTrackGroups(rawTitle: rawTitle, rawFullWidthTitle: rawFullWidthTitle, trackCount: trackCount)
    }
}
