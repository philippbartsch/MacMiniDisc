import Foundation
import Synchronization
import Testing
@testable import NetMDKit

/// Simuliert eine Disc auf Befehlsebene: beantwortet alle Abfragen von `listContent`.
struct SimulatedDisc: Sendable {
    struct Track: Sendable {
        var title: String
        var fullWidthTitle: String
        var length: DiscTime
        var encoding: UInt8 = 0x90
        var channels: UInt8 = 0x00
        var flags: UInt8 = 0x00
    }

    var rawTitle: String
    var rawFullWidthTitle: String
    var tracks: [Track]
    var used = DiscTime(hours: 0, minutes: 10, seconds: 0, frames: 0)
    var total = DiscTime(hours: 1, minutes: 20, seconds: 59, frames: 0)
    var left = DiscTime(hours: 1, minutes: 10, seconds: 59, frames: 0)

    static func sjis(_ text: String) -> [UInt8] {
        Array(text.data(using: .shiftJIS) ?? Data())
    }

    func respond(_ command: [UInt8]) -> [UInt8] {
        let body = Array(command.dropFirst())
        func replyList(_ format: String, _ args: [QueryArgument]) -> [UInt8] {
            [0x09] + ((try? formatQuery(format, arguments: args)) ?? [])
        }
        func reply(_ format: String, _ args: QueryArgument...) -> [UInt8] {
            replyList(format, args)
        }
        func time(_ t: DiscTime) -> [QueryArgument] {
            [.int(t.hours), .int(t.minutes), .int(t.seconds), .int(t.frames)]
        }

        if body.starts(with: [0x18, 0x08]) { return [0x09] + body }
        if body == (try? formatQuery("1806 01101000 ff00 0001000b")) {
            return reply("1806 01101000 1000 0001000b 10")
        }
        if let r = try? scanQuery(body, "1806 02201801 00%b 3000 0a00 ff00 %w%w") {
            let wchar = (try? r.int(0)) ?? 0
            let title = Self.sjis(wchar == 1 ? rawFullWidthTitle : rawTitle)
            return reply("1806 02201801 00%b 3000 0a00 1000 %w0000 0000000a %w %*",
                         .int(wchar), .int(title.count + 6), .int(title.count), .bytes(title))
        }
        if body == (try? formatQuery("1806 02101000 3080 0300 ff00 00000000")) {
            return replyList(
                "1806 02101000 3080 0300 1000 001d0000 001b 8003 0017 8000 0005 %W %B %B %B 0005 %W %B %B %B 0005 %W %B %B %B",
                time(used) + time(total) + time(left)
            )
        }
        if body == (try? formatQuery("1806 02101001 3000 1000 ff00 00000000")) {
            return reply("1806 02101001 3000 1000 1000 00080000 0006 0010000200 %b", .int(tracks.count))
        }
        if let r = try? scanQuery(body, "1806 02201001 %w %w %w ff00 00000000"),
           let index = try? r.int(0), let p1 = try? r.int(1), let p2 = try? r.int(2), index < tracks.count {
            let track = tracks[index]
            let info: [UInt8]
            if p1 == 0x3000 && p2 == 0x0100 {
                info = (try? formatQuery("0001 0006 0000 %B %B %B %B", arguments: time(track.length))) ?? []
            } else {
                info = (try? formatQuery("8007 0004 0110 %b %b", .int(track.encoding), .int(track.channels))) ?? []
            }
            return reply("1806 02201001 %w %w %w 1000 00000000 %x", .int(index), .int(p1), .int(p2), .bytes(info))
        }
        if let r = try? scanQuery(body, "1806 01201001 %w ff00 00010008"), let index = try? r.int(0), index < tracks.count {
            return reply("1806 01201001 %w 10 00 00010008 %b", .int(index), .int(tracks[index].flags))
        }
        if let r = try? scanQuery(body, "1806 022018%b %w 3000 0a00 ff00 00000000"),
           let wchar = try? r.int(0), let index = try? r.int(1), index < tracks.count {
            let title = Self.sjis(wchar == 3 ? tracks[index].fullWidthTitle : tracks[index].title)
            return reply("1806 022018%b %w 3000 0a00 1000 00000000 0000000a %x", .int(wchar), .int(index), .bytes(title))
        }
        return [0x08]
    }
}

@Suite("listContent mit simulierter Disc")
struct DiscContentTests {
    static let disc = SimulatedDisc(
        rawTitle: "0;Mein Mix//1-2;Seite A//",
        rawFullWidthTitle: "０；マイミックス／／１－２；サイドＡ／／",
        tracks: [
            .init(title: "Intro", fullWidthTitle: "イントロ", length: DiscTime(hours: 0, minutes: 1, seconds: 5, frames: 42)),
            .init(title: "Song", fullWidthTitle: "", length: DiscTime(hours: 0, minutes: 4, seconds: 30, frames: 0),
                  encoding: 0x92),
            .init(title: "Bonus", fullWidthTitle: "", length: DiscTime(hours: 0, minutes: 2, seconds: 0, frames: 0),
                  encoding: 0x93, channels: 0x01, flags: 0x03),
        ]
    )

    private func makeInterface() -> NetMDInterface {
        let disc = Self.disc
        let transport = MockTransport { disc.respond($0) }
        return NetMDInterface(device: NetMDDevice(transport: transport, model: nil))
    }

    @Test func discFields() async throws {
        let disc = try await makeInterface().listContent()
        #expect(disc.title == "Mein Mix")
        #expect(disc.fullWidthTitle == "マイミックス")
        #expect(disc.writable && !disc.writeProtected)
        #expect(disc.trackCount == 3)
        #expect(Int(disc.usedSeconds) == 600)
        #expect(Int(disc.totalSeconds) == 4859)
        #expect(Int(disc.leftSeconds) == 4259)
    }

    @Test func groupsAndTracks() async throws {
        let disc = try await makeInterface().listContent()
        #expect(disc.hasGroups)
        #expect(disc.groups.map(\.title) == [nil, "Seite A"])
        #expect(disc.groups.map(\.index) == [0, 1])
        #expect(disc.groups[1].fullWidthTitle == "サイドＡ")
        #expect(disc.groups.map { $0.tracks.map(\.index) } == [[2], [0, 1]])
        #expect(disc.tracks.map(\.title) == ["Bonus", "Intro", "Song"])

        let intro = disc.groups[1].tracks[0]
        #expect(intro.fullWidthTitle == "イントロ")
        #expect(intro.duration == DiscTime(hours: 0, minutes: 1, seconds: 5, frames: 42).totalFrames)
        #expect(intro.encoding == .sp && intro.channels == .stereo && !intro.flags.isProtected)

        let bonus = disc.groups[0].tracks[0]
        #expect(bonus.encoding == .lp4 && bonus.channels == .mono && bonus.flags.isProtected)
        #expect(disc.groups[1].tracks[1].encoding == .lp2)
    }

    @Test func progressIsReported() async throws {
        let calls = Mutex<[[Int]]>([])
        _ = try await makeInterface().listContent { done, total in
            calls.withLock { $0.append([done, total]) }
        }
        #expect(calls.withLock { $0 } == [[0, 3], [1, 3], [2, 3], [3, 3]])
    }

    @Test func cancellationStopsReading() async {
        let interface = makeInterface()
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try await interface.listContent()
        }
        await #expect(throws: CancellationError.self) { _ = try await task.value }
    }
}
