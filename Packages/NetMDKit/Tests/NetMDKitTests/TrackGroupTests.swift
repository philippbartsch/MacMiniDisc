import Testing
@testable import NetMDKit

@Suite("Gruppen-Parser")
struct TrackGroupTests {
    @Test func noGroups() {
        let groups = parseTrackGroups(rawTitle: "Mein Mix", rawFullWidthTitle: "", trackCount: 3)
        #expect(groups == [TrackGroupEntry(title: nil, fullWidthTitle: nil, tracks: [0, 1, 2])])
    }

    @Test func noTracks() {
        #expect(parseTrackGroups(rawTitle: "", rawFullWidthTitle: "", trackCount: 0).isEmpty)
    }

    @Test func groupsAndUngroupedTracks() {
        let groups = parseTrackGroups(
            rawTitle: "0;Mein Mix//1-3;Seite A//4;Single//",
            rawFullWidthTitle: "",
            trackCount: 5
        )
        #expect(groups == [
            TrackGroupEntry(title: nil, fullWidthTitle: nil, tracks: [4]),
            TrackGroupEntry(title: "Seite A", fullWidthTitle: nil, tracks: [0, 1, 2]),
            TrackGroupEntry(title: "Single", fullWidthTitle: nil, tracks: [3]),
        ])
    }

    @Test func allTracksGrouped() {
        let groups = parseTrackGroups(rawTitle: "1-2;A//3;B//", rawFullWidthTitle: "", trackCount: 3)
        #expect(groups.map(\.title) == ["A", "B"])
        #expect(groups.map(\.tracks) == [[0, 1], [2]])
    }

    @Test func fullWidthNames() {
        let groups = parseTrackGroups(
            rawTitle: "0;Mix//1-2;Seite A//",
            rawFullWidthTitle: "０；ミックス／／１－２；サイドＡ／／",
            trackCount: 2
        )
        #expect(groups == [TrackGroupEntry(title: "Seite A", fullWidthTitle: "サイドＡ", tracks: [0, 1])])
    }

    @Test func nameMayContainSemicolon() {
        let groups = parseTrackGroups(rawTitle: "1;A;B//", rawFullWidthTitle: "", trackCount: 1)
        #expect(groups.first?.title == "A;B")
    }

    @Test func emptyGroupName() {
        let groups = parseTrackGroups(rawTitle: "1-2;//", rawFullWidthTitle: "", trackCount: 2)
        #expect(groups == [TrackGroupEntry(title: "", fullWidthTitle: nil, tracks: [0, 1])])
    }

    @Test func rangeIsClampedToTrackCount() {
        // Wie in netmd-js: Gruppen werden beim Löschen eines Tracks nicht immer angepasst.
        let groups = parseTrackGroups(rawTitle: "1-10;Alles//", rawFullWidthTitle: "", trackCount: 3)
        #expect(groups.map(\.tracks) == [[0, 1, 2]])
    }

    @Test func slashesWithoutGroupsAreNoGroups() {
        let groups = parseTrackGroups(rawTitle: "http://example", rawFullWidthTitle: "", trackCount: 1)
        #expect(groups == [TrackGroupEntry(title: nil, fullWidthTitle: nil, tracks: [0])])
    }

    // Abweichungen von netmd-js: dort brechen diese Fälle das Lesen der Disc ab.

    @Test func malformedRangeIsSkipped() {
        let groups = parseTrackGroups(rawTitle: "Mix; Vol 2//", rawFullWidthTitle: "", trackCount: 2)
        #expect(groups == [TrackGroupEntry(title: nil, fullWidthTitle: nil, tracks: [0, 1])])
    }

    @Test func rangeBehindLastTrackIsSkipped() {
        let groups = parseTrackGroups(rawTitle: "5-6;Weg//", rawFullWidthTitle: "", trackCount: 3)
        #expect(groups == [TrackGroupEntry(title: nil, fullWidthTitle: nil, tracks: [0, 1, 2])])
    }

    @Test func overlappingTracksStayInFirstGroup() {
        let groups = parseTrackGroups(rawTitle: "1-2;A//2-3;B//", rawFullWidthTitle: "", trackCount: 3)
        #expect(groups.map(\.tracks) == [[0, 1], [2]])
    }
}
