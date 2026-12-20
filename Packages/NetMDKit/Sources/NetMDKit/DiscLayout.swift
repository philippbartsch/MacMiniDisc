// Gruppenaufteilung einer Disc und wie sie sich beim Verschieben ändert. Entspricht in der Wirkung
// `dragDropTrack` und `recomputeGroupsAfterTrackMove` aus Web MiniDisc Pro: Ein Track wird aus
// seiner Liste (Gruppe oder „ohne Gruppe“) genommen und an anderer Stelle wieder eingefügt.
// Dazu `compileDiscTitles` aus netmd-commands.ts (netmd-js, GPL-2.0), das die Gruppen wieder in
// den rohen Disc-Titel schreibt.

import Foundation

/// Eine benannte Gruppe als zusammenhängender Bereich von Tracks.
public struct GroupRange: Sendable, Equatable {
    public var title: String
    public var fullWidthTitle: String?
    /// Erster Track (ab 0).
    public var first: Int
    public var count: Int

    public init(title: String, fullWidthTitle: String?, first: Int, count: Int) {
        self.title = title
        self.fullWidthTitle = fullWidthTitle
        self.first = first
        self.count = count
    }

    /// Track-Nummern der Gruppe.
    public var tracks: Range<Int> { first..<(first + count) }
}

/// Welche Tracks in welcher Gruppe stehen. Tracks außerhalb aller Bereiche haben keine Gruppe.
public struct DiscLayout: Sendable, Equatable {
    public var trackCount: Int
    /// Nach dem ersten Track sortiert, ohne Überschneidungen.
    public var groups: [GroupRange]

    public init(trackCount: Int, groups: [GroupRange]) {
        self.trackCount = trackCount
        self.groups = groups.sorted { $0.first < $1.first }
    }

    public enum MoveError: Error, Equatable, LocalizedError {
        case trackOutOfRange
        /// Das Ziel liegt mitten in einer anderen Gruppe; der Track würde sie teilen.
        case wouldSplitGroup
        /// Das Ziel grenzt nicht an die gewünschte Gruppe.
        case notAdjacentToGroup

        public var errorDescription: String? {
            switch self {
            case .trackOutOfRange: return String(localized: "Diesen Titel gibt es nicht.", bundle: .module)
            case .wouldSplitGroup: return String(localized: "Ein Titel ohne Gruppe kann nicht mitten in eine Gruppe.", bundle: .module)
            case .notAdjacentToGroup: return String(localized: "Der Titel kann nur an den Anfang, das Ende oder in eine Gruppe.", bundle: .module)
            }
        }
    }

    /// Index der Gruppe, in der `track` steht.
    public func group(of track: Int) -> Int? {
        groups.firstIndex { $0.tracks.contains(track) }
    }

    /// Entfernt einen Track (z. B. beim Löschen). Leere Gruppen fallen weg.
    public func removingTrack(_ track: Int) -> DiscLayout {
        var result = removedKeepingEmptyGroups(track)
        result.groups.removeAll { $0.count == 0 }
        return result
    }

    /// Ziel-Nummer, um `source` ans Ende der Gruppe `group` zu verschieben.
    public func endOfGroup(_ group: Int, whenMoving source: Int) -> Int {
        let range = removedKeepingEmptyGroups(source).groups[group]
        return range.first + range.count
    }

    /// Verschiebt Track `source` an die Nummer `destination` (Zählung nach dem Verschieben) und
    /// ordnet ihn der Gruppe `group` zu (Index in `groups`) oder keiner Gruppe (`nil`).
    public func moving(_ source: Int, to destination: Int, group: Int?) throws -> DiscLayout {
        guard (0..<trackCount).contains(source), (0..<trackCount).contains(destination) else {
            throw MoveError.trackOutOfRange
        }
        var result = removedKeepingEmptyGroups(source)

        for i in result.groups.indices {
            let range = result.groups[i]
            if i == group {
                guard range.first <= destination, destination <= range.first + range.count else {
                    throw MoveError.notAdjacentToGroup
                }
                result.groups[i].count += 1
            } else if range.first >= destination {
                result.groups[i].first += 1
            } else if destination < range.first + range.count {
                throw MoveError.wouldSplitGroup
            }
        }
        result.trackCount += 1
        result.groups.removeAll { $0.count == 0 }
        return result
    }

    /// Track aus seiner Gruppe nehmen; die Gruppe bleibt (auch leer) an ihrem Platz.
    private func removedKeepingEmptyGroups(_ track: Int) -> DiscLayout {
        var result = self
        result.trackCount -= 1
        for i in result.groups.indices {
            if result.groups[i].tracks.contains(track) {
                result.groups[i].count -= 1
            } else if result.groups[i].first > track {
                result.groups[i].first -= 1
            }
        }
        return result
    }
}

extension Disc {
    /// Gruppenaufteilung dieser Disc. Wie in `compileDiscTitles` zählt je Gruppe der kleinste
    /// Track und die Anzahl.
    public var layout: DiscLayout {
        DiscLayout(trackCount: trackCount, groups: groups.compactMap { group in
            guard let title = group.title, let first = group.tracks.map(\.index).min() else { return nil }
            return GroupRange(title: title, fullWidthTitle: group.fullWidthTitle, first: first, count: group.tracks.count)
        })
    }

    /// Dieselbe Disc mit anderer Track-Reihenfolge und Gruppenaufteilung. `order` nennt die
    /// bisherigen Nummern in der neuen Reihenfolge; die Tracks werden neu durchnummeriert.
    /// Wie bei `listContent` stehen die Tracks ohne Gruppe vorne, danach die Gruppen.
    public func rearranged(order: [Int], layout: DiscLayout) -> Disc {
        let byIndex = Dictionary(uniqueKeysWithValues: tracks.map { ($0.index, $0) })
        let reordered = order.enumerated().compactMap { position, old -> DiscTrack? in
            guard var track = byIndex[old] else { return nil }
            track.index = position
            return track
        }

        var grouped = Set<Int>()
        var newGroups: [DiscGroup] = []
        for range in layout.groups {
            let members = reordered.filter { range.tracks.contains($0.index) }
            grouped.formUnion(members.map(\.index))
            newGroups.append(DiscGroup(index: 0, title: range.title, fullWidthTitle: range.fullWidthTitle, tracks: members))
        }
        let ungrouped = reordered.filter { !grouped.contains($0.index) }
        if !ungrouped.isEmpty {
            newGroups.insert(DiscGroup(index: 0, title: nil, fullWidthTitle: nil, tracks: ungrouped), at: 0)
        }
        for i in newGroups.indices { newGroups[i].index = i }

        var disc = self
        disc.trackCount = reordered.count
        disc.groups = newGroups
        return disc
    }

    /// Die Disc, nachdem Track `source` an `destination` verschoben wurde.
    public func movingTrack(_ source: Int, to destination: Int, layout: DiscLayout) -> Disc {
        var order = Array(0..<trackCount)
        order.insert(order.remove(at: source), at: destination)
        return rearranged(order: order, layout: layout)
    }
}

/// Entspricht `compileDiscTitles`: setzt Disc-Titel und Gruppen zu den rohen Disc-Titeln
/// zusammen, z. B. „0;Mein Mix//1-2;Seite A//“. Passen nicht alle Gruppen ins Inhaltsverzeichnis,
/// werden so viele wie möglich übernommen.
public func compileDiscTitles(_ disc: Disc) -> (title: String, fullWidthTitle: String) {
    var withoutTitles = disc
    withoutTitles.title = ""
    withoutTitles.fullWidthTitle = ""
    let available = TitleLimits.remainingCharacters(for: withoutTitles, includeGroups: false)
    func cellBytes(_ length: Int) -> Int { TitleLimits.cells(length) * TitleLimits.bytesPerCell }

    // Hat die Disc, eine Gruppe oder ein Track einen vollbreiten Titel, auch vollbreit schreiben.
    let useFullWidth = !disc.fullWidthTitle.isEmpty
        || disc.groups.contains { !($0.fullWidthTitle ?? "").isEmpty }
        || disc.tracks.contains { !$0.fullWidthTitle.isEmpty }

    var newRawTitle = disc.title.isEmpty ? "" : "0;\(disc.title)//"
    var newRawFullWidthTitle = useFullWidth ? "０；\(disc.fullWidthTitle)／／" : ""
    var groupHits = 0

    for group in disc.groups {
        guard let title = group.title, let first = group.tracks.map(\.index).min() else { continue }
        groupHits += 1
        var range = "\(first + 1)"
        if group.tracks.count != 1 {
            range += "-\(first + group.tracks.count)"
        }

        let titleAfterGroup = newRawTitle + "\(range);\(title)//"
        let fullWidthAfterGroup = newRawFullWidthTitle + NetMDText.halfWidthToFullWidthRange(range)
            + "；\(group.fullWidthTitle ?? "")／／"

        if useFullWidth, available.fullWidth - cellBytes(fullWidthAfterGroup.utf16.count * 2) >= 0 {
            newRawFullWidthTitle = fullWidthAfterGroup
        }
        if available.halfWidth - cellBytes(TitleSanitizer.halfWidthLength(titleAfterGroup)) >= 0 {
            newRawTitle = titleAfterGroup
        }
    }

    if groupHits == 0 {
        // Ohne echte Gruppen die einfachen Titel.
        newRawTitle = disc.title
        newRawFullWidthTitle = disc.fullWidthTitle
    }

    // Passen schon die Titel ohne Gruppen nicht, nichts ändern. (In netmd-js fehlt bei der
    // vollbreiten Prüfung das „* 7“; das bleibt so, damit das Verhalten gleich ist.)
    if available.halfWidth - cellBytes(TitleSanitizer.halfWidthLength(newRawTitle)) < 0 {
        newRawTitle = ""
    }
    if available.fullWidth - TitleLimits.cells(newRawFullWidthTitle.utf16.count * 2) < 0 {
        newRawFullWidthTitle = ""
    }
    return (newRawTitle, useFullWidth ? newRawFullWidthTitle : "")
}

extension NetMDInterface {
    /// Entspricht `moveTrack`: Track `source` wird zu Track `destination`, die Tracks dazwischen
    /// rücken nach. Zählung ab 0. Gruppen passt das Gerät nicht an.
    public func moveTrack(_ source: Int, to destination: Int) async throws {
        _ = try await sendQuery(formatQuery(
            "1843 ff00 00 201001 %w 201001 %w", .int(source), .int(destination)
        ))
    }

    /// Entspricht `rewriteDiscGroups`: schreibt Disc-Titel und Gruppen der übergebenen Disc.
    public func rewriteDiscGroups(_ disc: Disc) async throws {
        let compiled = compileDiscTitles(disc)
        try await setDiscTitle(compiled.title)
        try await setDiscTitle(compiled.fullWidthTitle, fullWidth: true)
    }
}
