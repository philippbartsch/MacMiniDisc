// Mehrere Titel auf einmal verschieben. Das Gerät kennt nur das Verschieben eines einzelnen
// Titels; der Plan zerlegt die neue Reihenfolge in einzelne Verschiebungen, je verschobenem
// Titel höchstens eine, und führt die Gruppen dabei mit.

import Foundation

/// Neue Reihenfolge nach dem Verschieben mehrerer Titel und die einzelnen Schritte dorthin.
public struct TrackMovePlan: Sendable, Equatable {
    public struct Step: Sendable, Equatable {
        /// Nummer vor dem Schritt.
        public var source: Int
        /// Nummer nach dem Schritt (wie bei `NetMDInterface.moveTrack`).
        public var destination: Int

        public init(source: Int, destination: Int) {
            self.source = source
            self.destination = destination
        }
    }

    /// Die bisherigen Nummern in der neuen Reihenfolge.
    public var order: [Int]
    public var steps: [Step]
    /// Gruppen nach dem Verschieben.
    public var layout: DiscLayout

    /// Neue Nummern der verschobenen Titel.
    public func newIndices(of tracks: Set<Int>) -> Set<Int> {
        Set(order.indices.filter { tracks.contains(order[$0]) })
    }

    /// Die Schritte rückwärts: stellt die alte Reihenfolge wieder her.
    public var undoSteps: [Step] {
        steps.reversed().map { Step(source: $0.destination, destination: $0.source) }
    }
}

extension DiscLayout {
    /// Wohin die verschobenen Titel in ihre Gruppen kommen.
    public enum MoveGroups: Sendable, Equatable {
        /// Jeder Titel wie beim einzelnen Verschieben in die Gruppe des Titels, dessen Platz er
        /// einnimmt.
        case likeSingleMoves
        /// Alle in diese Gruppe (Index in `groups`) oder in keine (`nil`).
        case fixed(Int?)
    }

    /// Verschiebt die Titel nach oben (`offset` −1) oder unten (+1), jeden um eine Stelle, wie
    /// einzeln nacheinander. Steht einer schon am Anfang bzw. Ende, bewegt sich keiner: `nil`.
    public func shifting(_ tracks: Set<Int>, by offset: Int) throws -> TrackMovePlan? {
        guard !tracks.isEmpty, offset == -1 || offset == 1, tracks.allSatisfy({ (0..<trackCount).contains($0) }) else {
            return nil
        }
        var order = Array(0..<trackCount)
        if offset < 0 {
            guard !tracks.contains(0) else { return nil }
            for i in 1..<trackCount where tracks.contains(order[i]) { order.swapAt(i, i - 1) }
        } else {
            guard !tracks.contains(trackCount - 1) else { return nil }
            for i in (0..<(trackCount - 1)).reversed() where tracks.contains(order[i]) { order.swapAt(i, i + 1) }
        }
        return try plan(moving: tracks, to: order, groups: .likeSingleMoves)
    }

    /// Legt die Titel auf `target` ab: Kommen alle von oben, landen sie dahinter, sonst davor.
    /// Sie behalten ihre Reihenfolge und kommen in die Gruppe von `target`. Ist `target` selbst
    /// dabei, bewegt sich nichts: `nil`.
    public func dropping(_ tracks: Set<Int>, onto target: Int) throws -> TrackMovePlan? {
        guard !tracks.isEmpty, !tracks.contains(target), (0..<trackCount).contains(target),
              tracks.allSatisfy({ (0..<trackCount).contains($0) }) else { return nil }
        var rest = (0..<trackCount).filter { !tracks.contains($0) }
        let below = tracks.allSatisfy { $0 < target }
        let position = rest.firstIndex(of: target)! + (below ? 1 : 0)
        rest.insert(contentsOf: tracks.sorted(), at: position)
        return try plan(moving: tracks, to: rest, groups: .fixed(group(of: target)))
    }

    /// Hängt die Titel ans Ende der Gruppe `group`, in ihrer Reihenfolge.
    public func appending(_ tracks: Set<Int>, toGroup group: Int) throws -> TrackMovePlan? {
        guard !tracks.isEmpty, groups.indices.contains(group), tracks.allSatisfy({ (0..<trackCount).contains($0) }) else {
            return nil
        }
        var rest = (0..<trackCount).filter { !tracks.contains($0) }
        let members = groups[group].tracks
        let position = (rest.lastIndex { members.contains($0) }).map { $0 + 1 }
            ?? rest.firstIndex { $0 >= members.lowerBound } ?? rest.count
        rest.insert(contentsOf: tracks.sorted(), at: position)
        return try plan(moving: tracks, to: rest, groups: .fixed(group))
    }

    /// Zerlegt die neue Reihenfolge `order` in einzelne Verschiebungen der Titel `tracks`: Jeder
    /// kommt der Reihe nach direkt hinter seinen neuen Vorgänger. Die übrigen Titel behalten
    /// ihre Reihenfolge. Liefert `nil`, wenn sich nichts ändert.
    public func plan(moving tracks: Set<Int>, to order: [Int], groups choice: MoveGroups) throws -> TrackMovePlan? {
        guard order.sorted() == Array(0..<trackCount),
              order.filter({ !tracks.contains($0) }) == (0..<trackCount).filter({ !tracks.contains($0) })
        else { throw MoveError.trackOutOfRange }

        var current = Array(0..<trackCount)
        var layout = self
        var steps: [TrackMovePlan.Step] = []
        for (position, track) in order.enumerated() where tracks.contains(track) {
            let source = current.firstIndex(of: track)!
            current.remove(at: source)
            let destination = position == 0 ? 0 : current.firstIndex(of: order[position - 1])! + 1
            current.insert(track, at: destination)
            let group: Int?
            switch choice {
            case .likeSingleMoves: group = layout.group(of: destination)
            case .fixed(let fixed): group = fixed
            }
            let moved = try layout.moving(source, to: destination, group: group)
            guard destination != source || moved != layout else { continue }
            layout = moved
            steps.append(.init(source: source, destination: destination))
        }
        guard !steps.isEmpty else { return nil }
        return TrackMovePlan(order: current, steps: steps, layout: layout)
    }
}
