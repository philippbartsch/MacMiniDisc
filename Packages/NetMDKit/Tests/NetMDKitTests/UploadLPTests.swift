// Übertragen in LP2/LP4 und Aufbereiten parallel zur Übertragung.

import Foundation
import Synchronization
import Testing
@testable import NetMDKit

@Suite("Übertragen: LP2/LP4")
struct UploadLPTests {
    /// Eine Sekunde ATRAC3: 44 Frames (LP2 zu 384, LP4 zu 192 Bytes).
    static func oneSecond(_ format: Wireformat) -> Data {
        Data(count: 44 * 2 * format.frameSize)
    }

    @Test("Wireformat, DiscFormat und Frames werden angekündigt", arguments: [
        (Wireformat.lp2, 0x94, 2, TrackEncoding.lp2),
        (Wireformat.lp4, 0xa8, 0, TrackEncoding.lp4),
    ])
    func announcesFormat(format: Wireformat, wire: Int, discFormat: Int, encoding: TrackEncoding) async throws {
        let simulator = DownloadSessionTests.simulator()
        let (interface, _) = simulator.interface()
        let disc = try await interface.listContent()

        let job = UploadBatch.Job(title: "Lang gespielt", format: format)
        let source = JobSource([job])
        let uploaded = try await UploadBatch.run(on: interface, disc: disc) { source.next() } prepare: { _ in
            Self.oneSecond(format)
        } events: { _ in }

        let announcement = try #require(simulator.state.withLock { $0.announcement })
        #expect(announcement.wireformat == wire)
        #expect(announcement.discFormat == discFormat)
        #expect(announcement.frames == 88)
        #expect(simulator.receivedBulk.count == announcement.totalBytes)
        #expect(uploaded.first?.encoding == encoding)
        // Spielzeit: 44 × 1024 Samples.
        #expect(abs((uploaded.first?.durationSeconds ?? 0) - 44 * 1024.0 / 44_100) < 0.01)
        #expect(simulator.isIdle)
    }

    @Test("Platzprüfung in SP-Zeit: LP4 passt, wo SP nicht passt")
    func spaceIsCountedInSPTime() async throws {
        let simulator = DownloadSessionTests.simulator()
        let (interface, _) = simulator.interface()
        var disc = try await interface.listContent()
        disc.leftFrames = 3 * framesPerSecond

        // Je 10 Sekunden: LP4 braucht 2,5 Sekunden SP-Zeit, SP 10 Sekunden.
        let lp4 = UploadBatch.Job(title: "LP4", format: .lp4)
        let sp = UploadBatch.Job(title: "SP")
        let source = JobSource([lp4, sp])
        let log = EventLog()
        let uploaded = try await UploadBatch.run(on: interface, disc: disc) { source.next() } prepare: { job in
            job.format == .lp4 ? Data(count: 431 * 192) : Data(count: 176_400 * 10)
        } events: { log.record($0) }

        #expect(uploaded.map(\.title) == ["LP4"])
        // Am Platz gescheitert: Die Meldung nennt die fehlende Zeit (m:ss, Text je nach Sprache).
        let failure = log.milestones(of: sp.id).last ?? ""
        #expect(failure.hasPrefix("failed ") && failure.contains("0:"))
    }

    @Test("Der nächste Titel wird während der Übertragung aufbereitet")
    func nextIsPreparedDuringTransfer() async throws {
        let simulator = DownloadSessionTests.simulator()
        let (interface, _) = simulator.interface()
        let disc = try await interface.listContent()

        let first = UploadBatch.Job(title: "Eins", format: .lp2)
        let second = UploadBatch.Job(title: "Zwei", format: .lp2)
        let source = JobSource([first, second])
        let log = EventLog()
        let uploaded = try await UploadBatch.run(on: interface, disc: disc) { source.next() } prepare: { _ in
            Self.oneSecond(.lp2)
        } events: { log.record($0) }

        #expect(uploaded.map(\.title) == ["Eins", "Zwei"])
        let events = log.all
        let secondPreparing = try #require(events.firstIndex(of: .preparing(second.id)))
        let firstTransferring = try #require(events.firstIndex(of: .transferring(first.id, fraction: 0)))
        let firstDone = try #require(events.firstIndex { if case .done(first.id, _) = $0 { return true } else { return false } })
        #expect(firstTransferring < secondPreparing || secondPreparing < firstDone)
        #expect(secondPreparing < firstDone)
    }

    @Test("Der Name gilt, wie er direkt vor der Übertragung ist")
    func titleIsTakenBeforeTransfer() async throws {
        let simulator = DownloadSessionTests.simulator()
        let (interface, _) = simulator.interface()
        let disc = try await interface.listContent()

        let job = UploadBatch.Job(title: "Alt", format: .lp4)
        let source = JobSource([job])
        let uploaded = try await UploadBatch.run(on: interface, disc: disc) { source.next() } prepare: { _ in
            Self.oneSecond(.lp4)
        } events: { _ in
        } currentTitles: { _ in
            ("Neu", "ノイ")
        }
        #expect(uploaded.map(\.title) == ["Neu"])
        #expect(uploaded.map(\.fullWidthTitle) == ["ノイ"])
        let after = try await interface.listContent()
        #expect(after.tracks.last?.title == "Neu")
        #expect(after.tracks.last?.fullWidthTitle == "ノイ")
    }

    @Test("Ein Gerätefehler bricht das Aufbereiten des nächsten Titels ab")
    func deviceErrorCancelsPreparation() async throws {
        let simulator = DownloadSessionTests.simulator()
        let (interface, _) = simulator.interface()
        let disc = try await interface.listContent()
        simulator.fail(0x28)

        let first = UploadBatch.Job(title: "Eins", format: .lp2)
        let second = UploadBatch.Job(title: "Zwei", format: .lp2)
        let source = JobSource([first, second])
        let secondCancelled = Mutex(false)
        await #expect(throws: (any Error).self) {
            try await UploadBatch.run(on: interface, disc: disc) { source.next() } prepare: { job in
                if job.id == second.id {
                    do {
                        try await Task.sleep(for: .seconds(30))
                    } catch {
                        secondCancelled.withLock { $0 = true }
                        throw error
                    }
                }
                return Self.oneSecond(.lp2)
            } events: { _ in }
        }
        for _ in 0..<100 where !secondCancelled.withLock({ $0 }) {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(secondCancelled.withLock { $0 })
        #expect(simulator.isIdle)
    }

    @Test("Platzprüfung vorab je Format")
    func spaceCheckPerFormat() {
        // 30 Minuten frei. Genau 60 Minuten LP2 passen nicht ganz, weil jeder Titel auf ganze
        // Sound Groups aufgerundet wird.
        let disc = UploadPlanningTests.disc(leftSeconds: 30 * 60)
        let almostHour: [TimeInterval] = [59 * 60]
        #expect(UploadSpace.check(disc: disc, durations: almostHour, format: .lp2) == .fits)
        #expect(UploadSpace.check(disc: disc, durations: almostHour + almostHour, format: .lp4) == .fits)
        #expect(UploadSpace.check(disc: disc, durations: almostHour + [120], format: .lp2) != .fits)
        guard case .notEnoughTime(let missing) = UploadSpace.check(disc: disc, durations: almostHour) else {
            Issue.record("SP hätte nicht passen dürfen")
            return
        }
        #expect(abs(missing - 29 * 60) < 1)
    }

    @Test("Platzprüfung für gemischte Formate")
    func spaceCheckMixedFormats() {
        let disc = UploadPlanningTests.disc(leftSeconds: 10 * 60)
        // 4 + 8/2 + 7/4 = 9:45 Minuten SP-Zeit.
        let mixed: [(duration: TimeInterval, format: Wireformat)] = [(240, .pcm), (480, .lp2), (420, .lp4)]
        #expect(UploadSpace.check(disc: disc, tracks: mixed) == .fits)
        guard case .notEnoughTime(let missing) = UploadSpace.check(disc: disc, tracks: mixed + [(60, .pcm)]) else {
            Issue.record("Hätte nicht passen dürfen")
            return
        }
        #expect(abs(missing - 45) < 0.1)
    }

    /// Am MZ-N707 beobachtet: Nach einem LP2-Titel mit 45 s stieg die belegte Zeit um 45 s, die
    /// freie sank um 26 s (22,5 s plus Aufrundung).
    @Test("Ein LP-Titel belegt auf der Disc nur einen Teil seiner Spielzeit")
    func appendingLPTrack() {
        let disc = UploadPlanningTests.disc(leftSeconds: 600)
        let lp2 = DiscTrack(index: 0, title: "LP2", fullWidthTitle: "", duration: 512 * 60,
                            encoding: .lp2, channels: .stereo, flags: .unprotected)
        let lp4 = DiscTrack(index: 0, title: "LP4", fullWidthTitle: "", duration: 512 * 60,
                            encoding: .lp4, channels: .stereo, flags: .unprotected)
        let result = disc.appendingTrack(lp2).appendingTrack(lp4)
        #expect(result.usedFrames == 512 * 120)
        #expect(result.leftFrames == 512 * (600 - 45))
    }
}
