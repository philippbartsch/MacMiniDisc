import Foundation
import Testing
@testable import NetMDKit

@Suite("Gruppen bearbeiten")
struct GroupEditingTests {
    static let plain = SimulatedDisc(
        rawTitle: "Test Disc",
        rawFullWidthTitle: "",
        tracks: (1...4).map {
            .init(title: "Track \($0)", fullWidthTitle: "", length: DiscTime(hours: 0, minutes: 1, seconds: 0, frames: 0))
        }
    )

    @Test func addGroup() throws {
        let layout = DiscLayout(trackCount: 4, groups: [])
        let result = try layout.addingGroup(first: 1, count: 2, title: "Seite A")
        #expect(result.groups == [GroupRange(title: "Seite A", fullWidthTitle: nil, first: 1, count: 2)])
    }

    @Test func groupedTracksCannotBeGroupedAgain() throws {
        let layout = try DiscLayout(trackCount: 4, groups: []).addingGroup(first: 1, count: 2, title: "A")
        #expect(throws: DiscLayout.GroupError.alreadyGrouped) {
            try layout.addingGroup(first: 2, count: 2, title: "B")
        }
        #expect(throws: DiscLayout.GroupError.trackOutOfRange) {
            try layout.addingGroup(first: 3, count: 2, title: "B")
        }
    }

    @Test func groupTitlesAreSanitized() throws {
        let layout = try DiscLayout(trackCount: 2, groups: []).addingGroup(first: 0, count: 2, title: "Grüße//Live")
        #expect(layout.groups[0].title == "Gruesse /Live")
    }

    @Test func renameAndRemove() throws {
        let layout = try DiscLayout(trackCount: 4, groups: [])
            .addingGroup(first: 0, count: 2, title: "A")
            .addingGroup(first: 2, count: 1, title: "B")
        let renamed = try layout.renamingGroup(1, title: "C", fullWidthTitle: "シー")
        #expect(renamed.groups.map(\.title) == ["A", "C"])
        #expect(renamed.groups[1].fullWidthTitle == "シー")
        #expect(try renamed.removingGroup(0).groups.map(\.title) == ["C"])
        #expect(throws: DiscLayout.GroupError.noSuchGroup) { try layout.removingGroup(5) }
    }

    /// Wie die App: Aufteilung ändern, Disc-Titel neu schreiben, neu einlesen.
    @Test func roundTripOnSimulatedDisc() async throws {
        let simulated = WritableDisc(Self.plain)
        let interface = simulated.interface()
        var disc = try await interface.listContent()

        // Anlegen
        var expected = disc.withLayout(try disc.layout.addingGroup(first: 0, count: 2, title: "Gruppe A"))
        try await interface.rewriteDiscGroups(expected)
        #expect(simulated.disc.rawTitle == "0;Test Disc//1-2;Gruppe A//")
        #expect(simulated.disc.rawFullWidthTitle == "")
        disc = try await interface.listContent()
        #expect(disc == expected)

        // Umbenennen mit vollbreitem Namen
        expected = disc.withLayout(try disc.layout.renamingGroup(0, title: "Gruppe B", fullWidthTitle: "グループ"))
        try await interface.rewriteDiscGroups(expected)
        #expect(simulated.disc.rawFullWidthTitle == "０；／／１－２；グループ／／")
        disc = try await interface.listContent()
        #expect(disc == expected)

        // Auflösen: wieder der einfache Titel, vollbreit leer
        expected = disc.withLayout(try disc.layout.removingGroup(0))
        try await interface.rewriteDiscGroups(expected)
        #expect(simulated.disc.rawTitle == "Test Disc")
        #expect(simulated.disc.rawFullWidthTitle == "")
        disc = try await interface.listContent()
        #expect(disc == expected)
        #expect(!disc.hasGroups)
    }
}
