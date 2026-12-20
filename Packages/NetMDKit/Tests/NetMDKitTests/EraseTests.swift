import Foundation
import Testing
@testable import NetMDKit

@Suite("Löschen")
struct EraseTests {
    @Test func eraseTrackCommandBytes() async throws {
        let disc = WritableDisc(TitleWriteCommandTests.base)
        try await disc.interface().eraseTrack(1)
        // '1840 ff01 00 201001 %w'
        #expect(disc.writeCommands.map(hex) == [hex("1840 ff01 00 201001 0001")])
        #expect(disc.disc.tracks.map(\.title) == ["Intro"])
    }

    @Test func wipeDiscStopsFirst() async throws {
        let disc = WritableDisc(CompileDiscTitlesTests.grouped)
        try await disc.interface().wipeDisc()
        let sent = disc.commands.map(hex)
        #expect(sent.suffix(2) == [hex("18c5 ff 00000000"), hex("1840 ff 0000")])
        #expect(disc.disc.tracks.isEmpty)
        #expect(disc.disc.rawTitle.isEmpty)
    }

    @Test func eraseDiscRejected() async throws {
        let transport = MockTransport { _ in [0x0a, 0x18, 0x40, 0xff, 0x00, 0x00] }
        let interface = NetMDInterface(device: NetMDDevice(transport: transport, model: nil))
        await #expect(throws: NetMDError.self) { try await interface.eraseDisc() }
    }

    /// Löscht Tracks 2 und 4 (ab 1 gezählt) der Disc mit „Seite A“ (2–3) und „Bonus“ (4).
    /// „Bonus“ wird leer und verschwindet, „Seite A“ behält einen Titel.
    @Test func deleteTracksKeepsGroupsInStep() async throws {
        let simulated = WritableDisc(CompileDiscTitlesTests.grouped)
        let interface = simulated.interface()
        let before = try await interface.listContent()

        let expected = try await interface.deleteTracks([1, 3], from: before)

        // Von hinten nach vorn gelöscht, dann der Disc-Titel neu geschrieben.
        let erased = simulated.writeCommands.map(hex).filter { $0.hasPrefix("1840") }
        #expect(erased == [hex("1840 ff01 00 201001 0003"), hex("1840 ff01 00 201001 0001")])
        #expect(simulated.disc.rawTitle == "0;Mein Mix//2;Seite A//")
        #expect(simulated.disc.rawFullWidthTitle == "０；マイミックス／／２；サイドＡ／／")

        let after = try await interface.listContent()
        #expect(after.tracks.sorted { $0.index < $1.index }.map(\.title) == ["Track 1", "Track 3", "Track 5"])
        #expect(after.groups == expected.groups)
        #expect(after.groups.map(\.title) == [nil, "Seite A"])
        #expect(after.groups.map { $0.tracks.map(\.index) } == [[0, 2], [1]])
    }

    @Test func deleteWithoutGroupsDoesNotTouchTitle() async throws {
        let simulated = WritableDisc(GroupEditingTests.plain)
        let interface = simulated.interface()
        let before = try await interface.listContent()
        try await interface.deleteTracks([0], from: before)
        #expect(simulated.writeCommands.map(hex) == [hex("1840 ff01 00 201001 0000")])
        #expect(simulated.disc.rawTitle == "Test Disc")
        #expect(simulated.disc.tracks.count == 3)
    }
}

@Suite("Aufzeichnung Sony MZ-N707: Löschen")
struct RecordedEraseTests {
    /// Schreibbefehle und Antworten vom MZ-N707 (11.12.2026): Titel 2 der Test Disc gelöscht,
    /// danach die ganze Disc. Ohne Gruppen bleibt der Disc-Titel unberührt.
    static let exchanges: [(command: String, reply: String)] = [
        ("1840ff01002010010001", "0918400001002010010001"),   // eraseTrack(1)
        ("18c5ff00000000", "0918c50000000000"),               // stop (wipeDisc)
        ("1840ff0000", "091840000000"),                       // eraseDisc
    ]

    @Test func sameBytesAsOnTheDevice() async throws {
        let simulated = WritableDisc(RecordedTitleWriteTests.testDisc)
        let interface = simulated.interface()
        let before = try await interface.listContent()
        try await interface.deleteTracks([1], from: before)
        try await interface.wipeDisc()

        let sent = simulated.commands.map(hex).filter { $0.hasPrefix("1840") || $0.hasPrefix("18c5") || $0.hasPrefix("1807") }
        #expect(sent == Self.exchanges.map(\.command))
        // Der Simulator antwortet wie das Gerät (jeweils auf der unveränderten Test Disc).
        for (command, reply) in Self.exchanges {
            let fresh = WritableDisc(RecordedTitleWriteTests.testDisc)
            #expect(hex(fresh.respond([0x00] + Self.bytes(command))) == reply)
        }
    }

    static func bytes(_ hex: String) -> [UInt8] {
        stride(from: 0, to: hex.count, by: 2).map {
            let start = hex.index(hex.startIndex, offsetBy: $0)
            return UInt8(hex[start..<hex.index(start, offsetBy: 2)], radix: 16)!
        }
    }
}
