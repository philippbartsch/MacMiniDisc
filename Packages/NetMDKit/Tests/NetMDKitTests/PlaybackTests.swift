import Foundation
import Synchronization
import Testing
@testable import NetMDKit

@Suite("Wiedergabe: Befehlsbytes wie netmd-js")
struct PlaybackTests {
    static let twoTracks = TitleWriteCommandTests.base

    @Test func playPauseFastForwardRewind() async throws {
        let disc = WritableDisc(Self.twoTracks)
        let interface = disc.interface()
        try await interface.play()
        try await interface.pause()
        try await interface.fastForward()
        try await interface.rewind()
        await interface.stop()
        #expect(disc.commands.map(hex) == [
            hex("18c3 ff 75 000000"), hex("18c3 ff 7d 000000"),
            hex("18c3 ff 39 000000"), hex("18c3 ff 49 000000"),
            hex("18c5 ff 00000000"),
        ])
        #expect(disc.playbackAction == nil)
    }

    @Test func stopIgnoresRejection() async {
        let transport = MockTransport { _ in [0x0a, 0x18, 0xc5, 0xff, 0x00, 0x00, 0x00, 0x00] }
        await NetMDInterface(device: NetMDDevice(transport: transport, model: nil)).stop()
    }

    @Test func gotoTrackAndTime() async throws {
        let disc = WritableDisc(Self.twoTracks)
        let interface = disc.interface()
        #expect(try await interface.gotoTrack(1) == 1)
        #expect(try await interface.gotoTime(0, DiscTime(hours: 0, minutes: 1, seconds: 23, frames: 4)) == 0)
        #expect(disc.commands.map(hex) == [
            hex("1850 ff010000 0000 0001"),
            hex("1850 ff000000 0000 0000 00 01 23 04"),
        ])
        await #expect(throws: NetMDError.self) { try await interface.gotoTrack(5) }
    }

    @Test func nextAndPrevious() async throws {
        let disc = WritableDisc(Self.twoTracks)
        let interface = disc.interface()
        try await interface.nextTrack()
        #expect(disc.playbackTrack == 1)
        try await interface.previousTrack()
        try await interface.restartTrack()
        #expect(disc.commands.map(hex) == [
            hex("1850 ff10 00000000 8001"), hex("1850 ff10 00000000 0002"), hex("1850 ff10 00000000 0001"),
        ])
    }

    @Test func skipFallsBackToGotoAndPlay() async throws {
        let disc = WritableDisc(Self.twoTracks, rejectsTrackChange: true)
        try await disc.interface().skipTrack(.next, current: 0, trackCount: 2)
        #expect(disc.commands.map(hex) == [
            hex("1850 ff10 00000000 8001"),
            hex("18c5 ff 00000000"),
            hex("1850 ff010000 0000 0001"),
            hex("18c3 ff 75 000000"),
        ])
        #expect(disc.playbackTrack == 1)
        #expect(disc.playbackAction == 0x75)
    }

    @Test func skipFallbackStopsAtTheEnds() async throws {
        let disc = WritableDisc(Self.twoTracks, rejectsTrackChange: true)
        let interface = disc.interface()
        try await interface.skipTrack(.next, current: 1, trackCount: 2)
        try await interface.skipTrack(.previous, current: 0, trackCount: 2)
        try await interface.skipTrack(.next, current: nil, trackCount: 2)
        #expect(disc.commands.map(hex).allSatisfy { $0.hasPrefix("1850ff10") })
    }
}

@Suite("Aufzeichnung Sony MZ-N707: Wiedergabe")
struct RecordedPlaybackTests {
    /// Befehle und Antworten vom MZ-N707 (11.12.2026, Test Disc mit zwei Titeln), ohne Status-Byte
    /// beim Befehl. Alle wurden mit „accepted“ (09) beantwortet.
    static let exchanges: [(command: String, reply: String)] = [
        ("1850ff01000000000000", "0918500001000000000000"),                     // gotoTrack(0)
        ("18c3ff75000000", "0918c30075000000"),                                 // play
        ("18c3ff7d000000", "0918c3007d000000"),                                 // pause
        ("1850ff10000000008001", "0918500010000000008001"),                     // nextTrack
        ("1850ff10000000000002", "0918500010000000000002"),                     // previousTrack
        ("1850ff0000000000000100010000", "091850000000000000000100010000"),     // gotoTime(1, 0:01:00)
        ("18c3ff39000000", "0918c30039000000"),                                 // fastForward
        ("18c3ff49000000", "0918c30049000000"),                                 // rewind
        ("18c5ff00000000", "0918c50000000000"),                                 // stop
    ]

    @Test func sameBytesAndRepliesScan() async throws {
        let replies = Dictionary(uniqueKeysWithValues: Self.exchanges.map { ($0.command, $0.reply) })
        let sent = Mutex<[String]>([])
        let transport = MockTransport { command in
            let body = hex(Array(command.dropFirst()))
            sent.withLock { $0.append(body) }
            return replies[body].map(Self.bytes) ?? [0x0a]
        }
        let interface = NetMDInterface(device: NetMDDevice(transport: transport, model: nil))

        #expect(try await interface.gotoTrack(0) == 0)
        try await interface.play()
        try await interface.pause()
        try await interface.nextTrack()
        try await interface.previousTrack()
        #expect(try await interface.gotoTime(1, DiscTime(hours: 0, minutes: 1, seconds: 0, frames: 0)) == 1)
        try await interface.fastForward()
        try await interface.rewind()
        await interface.stop()

        #expect(sent.withLock { $0 } == Self.exchanges.map(\.command))
    }

    static func bytes(_ hex: String) -> [UInt8] {
        stride(from: 0, to: hex.count, by: 2).map {
            let start = hex.index(hex.startIndex, offsetBy: $0)
            return UInt8(hex[start..<hex.index(start, offsetBy: 2)], radix: 16)!
        }
    }
}
