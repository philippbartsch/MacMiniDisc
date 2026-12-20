// Gruppen anlegen, umbenennen und auflösen. Entspricht addGroup, renameGroup und deleteGroup im
// NetMD-Dienst von Web MiniDisc Pro: Die Gruppen stehen im Disc-Titel, deshalb ändert jede
// dieser Aktionen nur die Aufteilung und schreibt dann den Disc-Titel neu (`rewriteDiscGroups`).

import Foundation

extension DiscLayout {
    public enum GroupError: Error, Equatable, LocalizedError {
        case emptySelection
        case trackOutOfRange
        /// Mindestens ein Track steht schon in einer Gruppe.
        case alreadyGrouped
        case noSuchGroup

        public var errorDescription: String? {
            switch self {
            case .emptySelection: return String(localized: "Es ist kein Titel ausgewählt.", bundle: .module)
            case .trackOutOfRange: return String(localized: "Diesen Titel gibt es nicht.", bundle: .module)
            case .alreadyGrouped: return String(localized: "Ein Titel kann nur in einer Gruppe stehen.", bundle: .module)
            case .noSuchGroup: return String(localized: "Diese Gruppe gibt es nicht mehr.", bundle: .module)
            }
        }
    }

    /// Neue Gruppe aus `count` Tracks ab `first`. Die Tracks dürfen in keiner Gruppe stehen
    /// (wie in Web MiniDisc Pro).
    public func addingGroup(first: Int, count: Int, title: String, fullWidthTitle: String? = nil) throws -> DiscLayout {
        guard count > 0 else { throw GroupError.emptySelection }
        guard first >= 0, first + count <= trackCount else { throw GroupError.trackOutOfRange }
        guard !groups.contains(where: { $0.tracks.overlaps(first..<(first + count)) }) else {
            throw GroupError.alreadyGrouped
        }
        var result = self
        result.groups.append(GroupRange(
            title: Self.sanitizedGroupTitle(title),
            fullWidthTitle: fullWidthTitle.map(Self.sanitizedFullWidthGroupTitle),
            first: first, count: count
        ))
        result.groups.sort { $0.first < $1.first }
        return result
    }

    /// Benennt eine Gruppe um. `fullWidthTitle == nil` lässt den vollbreiten Namen unverändert.
    public func renamingGroup(_ index: Int, title: String, fullWidthTitle: String? = nil) throws -> DiscLayout {
        guard groups.indices.contains(index) else { throw GroupError.noSuchGroup }
        var result = self
        result.groups[index].title = Self.sanitizedGroupTitle(title)
        if let fullWidthTitle {
            result.groups[index].fullWidthTitle = Self.sanitizedFullWidthGroupTitle(fullWidthTitle)
        }
        return result
    }

    /// Löst eine Gruppe auf; ihre Tracks stehen danach ohne Gruppe da.
    public func removingGroup(_ index: Int) throws -> DiscLayout {
        guard groups.indices.contains(index) else { throw GroupError.noSuchGroup }
        var result = self
        result.groups.remove(at: index)
        return result
    }

    /// Gruppennamen so, wie sie auf der Disc landen. „//“ würde als Trenner gelesen und wird
    /// wie beim Disc-Titel in Web MiniDisc Pro entschärft.
    static func sanitizedGroupTitle(_ title: String) -> String {
        TitleSanitizer.halfWidth(title.replacingOccurrences(of: "//", with: " /"))
    }

    static func sanitizedFullWidthGroupTitle(_ title: String) -> String {
        TitleSanitizer.fullWidth(title.replacingOccurrences(of: "／／", with: "／"))
    }
}

extension Disc {
    /// Dieselbe Disc mit anderer Gruppenaufteilung, Track-Reihenfolge unverändert.
    public func withLayout(_ layout: DiscLayout) -> Disc {
        rearranged(order: Array(0..<trackCount), layout: layout)
    }
}
