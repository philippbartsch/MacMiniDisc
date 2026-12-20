import CoreTransferable
import Foundation
import NetMDKit

/// Eine Zeile der Titeltabelle: ein Track oder eine Gruppe mit ihren Tracks als Unterzeilen.
struct DiscRow: Identifiable, Hashable {
    enum ID: Hashable {
        case group(Int)
        case track(Int)
    }

    let id: ID
    /// „3“ für einen Track, „1–3“ für eine Gruppe.
    let number: String
    let title: String
    /// Vollbreiter Titel, falls vorhanden.
    let fullWidthTitle: String?
    let duration: String
    let format: String
    let isProtected: Bool
    let children: [DiscRow]?

    var isGroup: Bool { children != nil }

    init(track: DiscTrack) {
        id = .track(track.index)
        number = "\(track.index + 1)"
        title = track.title
        fullWidthTitle = track.fullWidthTitle.isEmpty ? nil : track.fullWidthTitle
        duration = formatFrames(track.duration)
        format = track.channels == .mono ? String(localized: "\(track.encoding.name) Mono") : track.encoding.name
        isProtected = track.flags.isProtected
        children = nil
    }

    init(group: DiscGroup) {
        let tracks = group.tracks
        id = .group(group.index)
        if let first = tracks.first?.index, let last = tracks.last?.index {
            number = first == last ? "\(first + 1)" : "\(first + 1)–\(last + 1)"
        } else {
            number = ""
        }
        title = group.title ?? ""
        fullWidthTitle = group.fullWidthTitle.flatMap { $0.isEmpty ? nil : $0 }
        duration = formatFrames(tracks.reduce(0) { $0 + $1.duration })
        format = tracks.count == 1 ? String(localized: "1 Titel") : String(localized: "\(tracks.count) Titel")
        isProtected = false
        children = tracks.map(DiscRow.init(track:))
    }

    /// Zeilen in Disc-Reihenfolge: Tracks ohne Gruppe direkt, Gruppen an der Stelle ihres ersten Tracks.
    static func rows(for disc: Disc) -> [DiscRow] {
        var items: [(position: Int, row: DiscRow)] = []
        for group in disc.groups {
            if group.isUngrouped {
                items += group.tracks.map { ($0.index, DiscRow(track: $0)) }
            } else {
                items.append((group.tracks.first?.index ?? Int.max, DiscRow(group: group)))
            }
        }
        return items.sorted { $0.position < $1.position }.map(\.row)
    }

    /// Zeilen für die Auswahl in der Seitenleiste: alle wie oben, sonst die Titel einer Gruppe
    /// oder die ohne Gruppe, flach in Disc-Reihenfolge.
    static func rows(for disc: Disc, filter: TrackFilter) -> [DiscRow] {
        let tracks: [DiscTrack]
        switch filter {
        case .all:
            return rows(for: disc)
        case .group(let index):
            tracks = disc.groups.first { $0.index == index && !$0.isUngrouped }?.tracks ?? []
        case .ungrouped:
            tracks = disc.groups.filter(\.isUngrouped).flatMap(\.tracks)
        }
        return tracks.sorted { $0.index < $1.index }.map(DiscRow.init(track:))
    }
}

extension DiscRow {
    /// Track-Nummer, falls die Zeile ein Track ist.
    var trackIndex: Int? {
        if case .track(let index) = id { return index }
        return nil
    }

    /// Nummer des ersten Tracks einer Gruppen-Zeile.
    var firstChildTrack: Int? {
        children?.first?.trackIndex
    }
}

/// Ein gezogener Track. Als Text übertragen („macminidisc-track:3“), damit kein eigener
/// Datentyp in der Info.plist nötig ist; anderer Text wird beim Ablegen ignoriert.
struct TrackDrag: Transferable, Equatable {
    static let prefix = "macminidisc-track:"
    /// Die gezogenen Titel: der angefasste oder alle ausgewählten, wenn er dazugehört.
    let indices: [Int]

    init(indices: [Int]) {
        self.indices = indices.sorted()
    }

    init(index: Int) {
        self.init(indices: [index])
    }

    /// Ein einzelner Titel, sonst `nil`.
    var index: Int? { indices.count == 1 ? indices[0] : nil }

    struct NotATrack: Error {}

    static var transferRepresentation: some TransferRepresentation {
        ProxyRepresentation { (drag: TrackDrag) in
            prefix + drag.indices.map(String.init).joined(separator: ",")
        } importing: { (text: String) in
            guard text.hasPrefix(prefix) else { throw NotATrack() }
            let indices = text.dropFirst(prefix.count).split(separator: ",").compactMap { Int($0) }
            guard !indices.isEmpty, indices.allSatisfy({ $0 >= 0 }) else { throw NotATrack() }
            return TrackDrag(indices: indices)
        }
    }
}
