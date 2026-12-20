import Foundation
import Testing
@testable import NetMDKit

private func layout(_ count: Int, _ groups: [(String, Int, Int)]) -> DiscLayout {
    DiscLayout(trackCount: count, groups: groups.map { GroupRange(title: $0.0, fullWidthTitle: nil, first: $0.1, count: $0.2) })
}

@Suite("Gruppen beim Verschieben")
struct DiscLayoutTests {
    @Test func moveWithoutGroups() throws {
        #expect(try layout(3, []).moving(0, to: 2, group: nil) == layout(3, []))
    }

    @Test func moveIntoGroup() throws {
        // 5 Tracks, Gruppe A = Tracks 2–3. Track 0 an die Stelle von Track 3, in Gruppe A.
        let result = try layout(5, [("A", 2, 2)]).moving(0, to: 3, group: 0)
        #expect(result == layout(5, [("A", 1, 3)]))
    }

    @Test func moveOutOfGroupBehindIt() throws {
        // Gruppe A = 1–3, Track 2 hinter die Gruppe, ohne Gruppe.
        let start = layout(5, [("A", 1, 3)])
        let destination = start.endOfGroup(0, whenMoving: 2)
        #expect(destination == 3)
        #expect(try start.moving(2, to: destination, group: nil) == layout(5, [("A", 1, 2)]))
    }

    @Test func lastTrackLeavingRemovesGroup() throws {
        #expect(try layout(3, [("A", 1, 1)]).moving(1, to: 0, group: nil) == layout(3, []))
    }

    @Test func movingWithinGroupKeepsIt() throws {
        let start = layout(4, [("A", 0, 2), ("B", 2, 2)])
        #expect(try start.moving(0, to: 1, group: 0) == start)
        #expect(try start.moving(3, to: 2, group: 1) == start)
    }

    @Test func moveBetweenGroups() throws {
        // A = 0–1, B = 2–3. Track 0 ans Ende von B.
        let start = layout(4, [("A", 0, 2), ("B", 2, 2)])
        let destination = start.endOfGroup(1, whenMoving: 0)
        #expect(destination == 3)
        #expect(try start.moving(0, to: destination, group: 1) == layout(4, [("A", 0, 1), ("B", 1, 3)]))
    }

    @Test func ungroupedTrackCannotSplitAGroup() {
        #expect(throws: DiscLayout.MoveError.wouldSplitGroup) {
            try layout(5, [("A", 1, 3)]).moving(4, to: 2, group: nil)
        }
        #expect(throws: DiscLayout.MoveError.notAdjacentToGroup) {
            try layout(5, [("A", 3, 2)]).moving(0, to: 0, group: 0)
        }
    }

    @Test func removingTrack() {
        #expect(layout(5, [("A", 1, 2), ("B", 3, 2)]).removingTrack(1) == layout(4, [("A", 1, 1), ("B", 2, 2)]))
        #expect(layout(3, [("A", 1, 1)]).removingTrack(1) == layout(2, []))
    }
}

@Suite("Disc-Titel mit Gruppen zusammensetzen (compileDiscTitles)")
struct CompileDiscTitlesTests {
    static let grouped = SimulatedDisc(
        rawTitle: "0;Mein Mix//2-3;Seite A//4;Bonus//",
        rawFullWidthTitle: "０；マイミックス／／２－３；サイドＡ／／４；／／",
        tracks: (1...5).map {
            .init(title: "Track \($0)", fullWidthTitle: "", length: DiscTime(hours: 0, minutes: 1, seconds: 0, frames: 0))
        }
    )

    @Test func roundTripThroughParser() async throws {
        let disc = try await WritableDisc(Self.grouped).interface().listContent()
        let compiled = compileDiscTitles(disc)
        #expect(compiled.title == Self.grouped.rawTitle)
        #expect(compiled.fullWidthTitle == Self.grouped.rawFullWidthTitle)
        let parsed = parseTrackGroups(rawTitle: compiled.title, rawFullWidthTitle: compiled.fullWidthTitle, trackCount: 5)
        #expect(parsed.map(\.title) == [nil, "Seite A", "Bonus"])
        #expect(parsed.map(\.tracks) == [[0, 4], [1, 2], [3]])
    }

    @Test func withoutGroupsPlainTitle() async throws {
        let plain = SimulatedDisc(rawTitle: "Test Disc", rawFullWidthTitle: "", tracks: Self.grouped.tracks)
        let disc = try await WritableDisc(plain).interface().listContent()
        #expect(compileDiscTitles(disc) == (title: "Test Disc", fullWidthTitle: ""))
    }

    @Test func noFullWidthWhenNothingIsFullWidth() async throws {
        let halfOnly = SimulatedDisc(rawTitle: "0;Mix//1-2;A//", rawFullWidthTitle: "", tracks: Self.grouped.tracks)
        let disc = try await WritableDisc(halfOnly).interface().listContent()
        #expect(compileDiscTitles(disc) == (title: "0;Mix//1-2;A//", fullWidthTitle: ""))
    }
}

@Suite("Verschieben auf simulierter Disc")
struct MoveTrackTests {
    @Test func commandBytes() async throws {
        let disc = WritableDisc(TitleWriteCommandTests.base)
        try await disc.interface().moveTrack(0, to: 1)
        // '1843 ff00 00 201001 %w 201001 %w'
        #expect(disc.writeCommands.map(hex) == [hex("1843 ff00 00 201001 0000 201001 0001")])
        #expect(disc.disc.tracks.map(\.title) == ["Song", "Intro"])
    }

    /// Verschiebt wie die App: Track umsetzen, Gruppen neu schreiben, Ergebnis lokal berechnen.
    /// Danach muss das Neueinlesen genau die lokal berechnete Disc ergeben.
    @Test(arguments: [
        (source: 0, destination: 3, group: 1 as Int?),   // in „Seite A“ hinein
        (source: 2, destination: 3, group: nil),          // aus „Seite A“ heraus
        (source: 4, destination: 0, group: nil),          // ganz nach vorn
        (source: 3, destination: 1, group: 0),            // „Bonus“ wird leer und verschwindet
    ])
    func localResultMatchesDevice(source: Int, destination: Int, group: Int?) async throws {
        let simulated = WritableDisc(CompileDiscTitlesTests.grouped)
        let interface = simulated.interface()
        let before = try await interface.listContent()

        let newLayout = try before.layout.moving(source, to: destination, group: group)
        let expected = before.movingTrack(source, to: destination, layout: newLayout)

        try await interface.moveTrack(source, to: destination)
        try await interface.rewriteDiscGroups(expected)
        let after = try await interface.listContent()

        #expect(after == expected)
        #expect(after.tracks.count == 5)
    }
}
