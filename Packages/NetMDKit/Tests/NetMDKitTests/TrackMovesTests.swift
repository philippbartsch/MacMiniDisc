import Foundation
import Testing
@testable import NetMDKit

private func layout(_ count: Int, _ groups: [(String, Int, Int)] = []) -> DiscLayout {
    DiscLayout(trackCount: count, groups: groups.map { GroupRange(title: $0.0, fullWidthTitle: nil, first: $0.1, count: $0.2) })
}

/// Spielt die Schritte wie das Gerät nach (einzeln verschieben).
private func replay(_ steps: [TrackMovePlan.Step], count: Int) -> [Int] {
    var order = Array(0..<count)
    for step in steps { order.insert(order.remove(at: step.source), at: step.destination) }
    return order
}

@Suite("Mehrere Titel verschieben")
struct TrackMovesTests {
    @Test("⌥⌘↑: jeder ausgewählte Titel eine Stelle nach oben")
    func shiftUp() throws {
        let plan = try #require(try layout(6).shifting([2, 3, 5], by: -1))
        #expect(plan.order == [0, 2, 3, 1, 5, 4])
        #expect(replay(plan.steps, count: 6) == plan.order)
        #expect(plan.steps.count == 3)
        #expect(plan.newIndices(of: [2, 3, 5]) == [1, 2, 4])
    }

    @Test("⌥⌘↓: jeder ausgewählte Titel eine Stelle nach unten")
    func shiftDown() throws {
        let plan = try #require(try layout(6).shifting([0, 1, 3], by: 1))
        #expect(plan.order == [2, 0, 1, 4, 3, 5])
        #expect(replay(plan.steps, count: 6) == plan.order)
        #expect(plan.newIndices(of: [0, 1, 3]) == [1, 2, 4])
    }

    @Test("Am Anfang oder Ende bewegt sich nichts")
    func shiftAtEdge() throws {
        #expect(try layout(4).shifting([0, 2], by: -1) == nil)
        #expect(try layout(4).shifting([1, 3], by: 1) == nil)
        #expect(try layout(4).shifting([], by: 1) == nil)
    }

    @Test("Von oben abgelegt: hinter das Ziel, Reihenfolge bleibt")
    func dropBelow() throws {
        let plan = try #require(try layout(7).dropping([1, 2], onto: 5))
        #expect(plan.order == [0, 3, 4, 5, 1, 2, 6])
        #expect(replay(plan.steps, count: 7) == plan.order)
        #expect(plan.steps.count == 2)
    }

    @Test("Von unten oder gemischt abgelegt: vor das Ziel")
    func dropAbove() throws {
        let up = try #require(try layout(7).dropping([4, 6], onto: 1))
        #expect(up.order == [0, 4, 6, 1, 2, 3, 5])
        #expect(replay(up.steps, count: 7) == up.order)

        let mixed = try #require(try layout(7).dropping([0, 5], onto: 3))
        #expect(mixed.order == [1, 2, 0, 5, 3, 4, 6])
        #expect(replay(mixed.steps, count: 7) == mixed.order)
    }

    @Test("Auf einen ausgewählten Titel abgelegt: nichts")
    func dropOntoSelection() throws {
        #expect(try layout(4).dropping([1, 2], onto: 2) == nil)
    }

    @Test("Rückgängig stellt die alte Reihenfolge her")
    func undo() throws {
        let plan = try #require(try layout(8).dropping([0, 3, 7], onto: 5))
        var order = plan.order
        for step in plan.undoSteps { order.insert(order.remove(at: step.source), at: step.destination) }
        #expect(order == Array(0..<8))
    }

    @Test("Abgelegt auf einen Titel in einer Gruppe: alle kommen in die Gruppe")
    func dropIntoGroup() throws {
        // A = 3–4. Tracks 0 und 1 auf Track 4: dahinter, in A.
        let plan = try #require(try layout(6, [("A", 3, 2)]).dropping([0, 1], onto: 4))
        #expect(plan.order == [2, 3, 4, 0, 1, 5])
        #expect(plan.layout == layout(6, [("A", 1, 4)]))
    }

    @Test("Aus einer Gruppe heraus abgelegt: die Gruppe schrumpft")
    func dropOutOfGroup() throws {
        // A = 0–2. Tracks 1 und 2 auf Track 4 (ohne Gruppe).
        let plan = try #require(try layout(5, [("A", 0, 3)]).dropping([1, 2], onto: 4))
        #expect(plan.order == [0, 3, 4, 1, 2])
        #expect(plan.layout == layout(5, [("A", 0, 1)]))
    }

    @Test("Ans Ende einer Gruppe")
    func appendToGroup() throws {
        // A = 1–2, B = 3–4. Tracks 0 und 4 ans Ende von A.
        let plan = try #require(try layout(6, [("A", 1, 2), ("B", 3, 2)]).appending([0, 4], toGroup: 0))
        #expect(plan.order == [1, 2, 0, 4, 3, 5])
        #expect(replay(plan.steps, count: 6) == plan.order)
        #expect(plan.layout == layout(6, [("A", 0, 4), ("B", 4, 1)]))
    }

    @Test("Verschieben innerhalb einer Gruppe lässt sie stehen")
    func shiftWithinGroup() throws {
        let start = layout(5, [("A", 1, 3)])
        let plan = try #require(try start.shifting([2, 3], by: -1))
        #expect(plan.order == [0, 2, 3, 1, 4])
        #expect(plan.layout == start)
    }

    @Test("Wie einzelne Schritte: ein Titel in einer Gruppe einzeln und gemeinsam gleich")
    func singleShiftMatchesMove() throws {
        let start = layout(5, [("A", 2, 2)])
        let plan = try #require(try start.shifting([1], by: 1))
        #expect(plan.layout == (try start.moving(1, to: 2, group: start.group(of: 2))))
    }
}
