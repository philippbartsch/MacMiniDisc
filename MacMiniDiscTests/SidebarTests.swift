import NetMDKit
import Testing
@testable import MacMiniDisc

@Suite("Seitenleiste")
struct SidebarTests {
    /// Eine Disc aus Gruppen; `nil` als Titel steht für die Titel ohne Gruppe. Jeder Titel dauert 10 s.
    private func disc(_ groups: [(String?, [Int])]) -> Disc {
        let count = groups.reduce(0) { $0 + $1.1.count }
        let discGroups = groups.enumerated().map { position, group in
            DiscGroup(index: position, title: group.0, fullWidthTitle: nil, tracks: group.1.map { index in
                DiscTrack(index: index, title: "Titel \(index + 1)", fullWidthTitle: "", duration: 10 * 512,
                          encoding: .sp, channels: .stereo, flags: .unprotected)
            })
        }
        return Disc(title: "Test Disc", fullWidthTitle: "", writable: true, writeProtected: false,
                    usedFrames: count * 10 * 512, totalFrames: 80 * 60 * 512, leftFrames: 0, trackCount: count,
                    groups: discGroups)
    }

    @Test("Ohne Gruppen gibt es unter der Disc keine Einträge")
    func noGroups() {
        #expect(SidebarEntry.entries(for: disc([(nil, [0, 1, 2])])).isEmpty)
    }

    @Test("Gruppen in Disc-Reihenfolge, „Ohne Gruppe“ zuletzt, wenn es lose Titel gibt")
    func groupsAndLooseTracks() {
        let entries = SidebarEntry.entries(for: disc([(nil, [0, 5]), ("Seite B", [3, 4]), ("Seite A", [1, 2])]))
        #expect(entries.map(\.title) == ["Seite A", "Seite B", "Ohne Gruppe"])
        #expect(entries.map(\.item) == [.group(2), .group(1), .ungrouped])
        #expect(entries.map(\.trackCount) == [2, 2, 2])
        #expect(entries[0].frames == 20 * 512)
        // Seite A ist die erste Gruppe auf der Disc, also Gruppe 0 im Layout.
        #expect(entries.map(\.layoutGroup) == [0, 1, nil])
    }

    @Test("Alle Titel in Gruppen: kein Eintrag „Ohne Gruppe“; Gruppe ohne Namen bekommt einen")
    func allGrouped() {
        let entries = SidebarEntry.entries(for: disc([(nil, []), ("", [0, 1]), ("Seite B", [2])]))
        #expect(entries.map(\.title) == ["Gruppe ohne Namen", "Seite B"])
    }

    @Test("Die Auswahl filtert die Titeltabelle")
    func filter() {
        let disc = disc([(nil, [0, 5]), ("Seite A", [1, 2]), ("Seite B", [3, 4])])
        func numbers(_ item: SidebarItem) -> [String] {
            DiscRow.rows(for: disc, filter: item.trackFilter ?? .all).map(\.number)
        }
        #expect(numbers(.disc) == ["1", "2–3", "4–5", "6"])
        #expect(numbers(.group(1)) == ["2", "3"])
        #expect(numbers(.group(2)) == ["4", "5"])
        #expect(numbers(.ungrouped) == ["1", "6"])
        #expect(SidebarItem.queue.trackFilter == nil)
    }

    @Test("Verschwindet die gewählte Gruppe, ist wieder die ganze Disc gewählt")
    func validation() {
        let grouped = disc([(nil, [0]), ("Seite A", [1, 2])])
        let plain = disc([(nil, [0, 1, 2])])
        #expect(SidebarItem.group(1).validated(for: grouped) == .group(1))
        #expect(SidebarItem.ungrouped.validated(for: grouped) == .ungrouped)
        #expect(SidebarItem.group(1).validated(for: plain) == .disc)
        #expect(SidebarItem.ungrouped.validated(for: plain) == .disc)
        #expect(SidebarItem.group(1).validated(for: nil) == .disc)
        #expect(SidebarItem.queue.validated(for: nil) == .queue)
        #expect(SidebarItem.disc.validated(for: nil) == .disc)
    }

    @Test("Platz der Warteschlange: was sie belegen wird und was danach frei ist")
    func queueSpace() throws {
        var disc = disc([(nil, [0])])
        disc.leftFrames = 10 * 60 * 512
        #expect(QueueSpace.make(disc: disc, tracks: []) == nil)

        let sp = try #require(QueueSpace.make(disc: disc, tracks: [(60, .pcm), (60, .pcm)]))
        #expect(sp.fits)
        #expect((120 * 512)...(121 * 512) ~= sp.frames)
        #expect(sp.framesLeftAfter == disc.leftFrames - sp.frames)
        // Danach knapp 8 Minuten frei in SP, doppelt so viel in LP2.
        #expect(sp.text(in: .sp) == "nach Übertragung 7:59 frei")
        #expect(sp.text(in: .lp2) == "nach Übertragung 15:59 frei")

        // LP2 braucht die Hälfte des Platzes.
        let lp2 = try #require(QueueSpace.make(disc: disc, tracks: [(120, .lp2)]))
        #expect((60 * 512)...(61 * 512) ~= lp2.frames)
    }

    @Test("Passt die Warteschlange nicht, nennt die Belegung, was fehlt")
    func queueSpaceDoesNotFit() throws {
        var disc = disc([(nil, [0])])
        disc.leftFrames = 60 * 512
        let tooLong = try #require(QueueSpace.make(disc: disc, tracks: [(120, .pcm)]))
        #expect(!tooLong.fits)
        #expect(tooLong.text(in: .lp2) == "passt nicht, 1:00 fehlen")

        disc.leftFrames = 60 * 60 * 512
        disc.trackCount = 255
        let tooMany = try #require(QueueSpace.make(disc: disc, tracks: [(10, .pcm)]))
        #expect(!tooMany.fits)
        #expect(tooMany.text(in: .sp) == "passt nicht, zu viele Titel")
    }
}
