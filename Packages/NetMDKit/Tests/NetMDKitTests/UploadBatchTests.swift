import Foundation
import Synchronization
import Testing
@testable import NetMDKit

/// Liefert Titel nacheinander aus einer Liste; weitere lassen sich unterwegs anhängen.
final class JobSource: Sendable {
    private let jobs: Mutex<[UploadBatch.Job]>
    init(_ jobs: [UploadBatch.Job]) { self.jobs = Mutex(jobs) }
    func append(_ job: UploadBatch.Job) { jobs.withLock { $0.append(job) } }
    func next() -> UploadBatch.Job? { jobs.withLock { $0.isEmpty ? nil : $0.removeFirst() } }
}

final class EventLog: Sendable {
    private let events = Mutex<[UploadBatch.Event]>([])
    func record(_ event: UploadBatch.Event) { events.withLock { $0.append(event) } }
    var all: [UploadBatch.Event] { events.withLock { $0 } }

    /// Ereignisse eines Titels ohne die Zwischenstände der Übertragung.
    func milestones(of id: UUID) -> [String] {
        let names: [String] = all.compactMap { event in
            switch event {
            case .preparing(let job) where job == id: return "preparing"
            case .transferring(let job, let fraction) where job == id && fraction == 0: return "transferring"
            case .finishing(let job) where job == id: return "finishing"
            case .done(let job, let track) where job == id: return "done \(track.index) \(track.title)"
            case .failed(let job, let message) where job == id: return "failed \(message)"
            case .cancelled(let job) where job == id: return "cancelled"
            default: return nil
            }
        }
        // Der Start der Übertragung kann doppelt gemeldet werden (vom Ablauf und von sendTrack).
        return names.enumerated().filter { $0.offset == 0 || names[$0.offset - 1] != $0.element }.map(\.element)
    }
}

struct TestPrepareError: LocalizedError {
    var errorDescription: String? { "Datei kaputt" }
}

@Suite("Übertragen: Ablauf mit Warteschlange")
struct UploadBatchTests {
    static let second = Data(count: 176_400)

    @Test func uploadsUntilQueueIsEmpty() async throws {
        let simulator = DownloadSessionTests.simulator()
        let (interface, transport) = simulator.interface()
        let disc = try await interface.listContent()

        let first = UploadBatch.Job(title: "Erster")
        let broken = UploadBatch.Job(title: "Kaputt")
        let later = UploadBatch.Job(title: "Später angehängt")
        let source = JobSource([first, broken])
        let log = EventLog()

        let uploaded = try await UploadBatch.run(on: interface, disc: disc) {
            let job = source.next()
            // Während der Übertragung kommt ein weiterer Titel dazu.
            if job?.id == broken.id { source.append(later) }
            return job
        } prepare: { job in
            if job.id == broken.id { throw TestPrepareError() }
            return Self.second
        } events: { log.record($0) }

        #expect(uploaded.map(\.index) == [4, 5])
        #expect(uploaded.map(\.title) == ["Erster", "Spaeter angehaengt"])
        #expect(uploaded.allSatisfy { abs($0.durationSeconds - 1) < 0.02 })
        #expect(log.milestones(of: first.id) == ["preparing", "transferring", "finishing", "done 4 Erster"])
        #expect(log.milestones(of: broken.id) == ["preparing", "failed Datei kaputt"])
        #expect(log.milestones(of: later.id).last == "done 5 Spaeter angehaengt")
        #expect(simulator.disc.disc.tracks.suffix(2).map(\.title) == ["Erster", "Spaeter angehaengt"])
        #expect(await transport.sentCommands.last.map { hex(Array($0.dropFirst())) } == hex("ff 0100 ffff ffff ffff ffff ffff ffff"))
    }

    /// Titel von einer Audio-CD: Der nächste wird noch eingelesen. Der fertige Titel geht gleich
    /// auf die Disc; erst danach wartet die Übertragung auf den nächsten.
    @Test func readyTrackDoesNotWaitForIncomingOne() async throws {
        let simulator = DownloadSessionTests.simulator()
        let (interface, _) = simulator.interface()
        let disc = try await interface.listContent()

        let first = UploadBatch.Job(title: "Eins")
        let incoming = UploadBatch.Job(title: "Von der CD")
        let source = JobSource([first])
        let log = EventLog()
        /// Ob „Eins“ schon auf der Disc war, als die Übertragung auf den nächsten Titel wartete.
        let firstDoneWhenWaiting = Mutex<Bool?>(nil)
        let uploaded = try await UploadBatch.run(on: interface, disc: disc) {
            if let job = source.next() { return job }
            // Wie `nextJobWaitingForIncoming`: wartet, bis der nächste Titel eingelesen ist.
            let alreadyWaited = firstDoneWhenWaiting.withLock { (state: inout Bool?) -> Bool in
                if state != nil { return true }
                state = log.milestones(of: first.id).last?.hasPrefix("done") == true
                return false
            }
            return alreadyWaited ? nil : incoming
        } nextIfReady: {
            source.next()
        } prepare: { _ in
            Self.second
        } events: { log.record($0) }

        #expect(uploaded.map(\.title) == ["Eins", "Von der CD"])
        #expect(firstDoneWhenWaiting.withLock { $0 } == true)
        #expect(log.milestones(of: incoming.id).last == "done 5 Von der CD")
    }

    @Test func tooLongTrackIsSkipped() async throws {
        let simulator = DownloadSessionTests.simulator()
        let (interface, _) = simulator.interface()
        var disc = try await interface.listContent()
        disc.leftFrames = 3 * framesPerSecond

        let long = UploadBatch.Job(title: "Zu lang")
        let short = UploadBatch.Job(title: "Passt")
        let source = JobSource([long, short])
        let log = EventLog()
        let uploaded = try await UploadBatch.run(on: interface, disc: disc) { source.next() } prepare: { job in
            job.id == long.id ? Data(count: 176_400 * 5) : Self.second
        } events: { log.record($0) }

        #expect(uploaded.map(\.title) == ["Passt"])
        let noSpace = UploadSpace.notEnoughTime(missing: 3).message ?? ""
        #expect(noSpace.contains("0:03"))
        #expect(log.milestones(of: long.id) == ["preparing", "failed \(noSpace)"])
    }

    @Test func cancellingWhilePreparingEndsCleanly() async throws {
        let simulator = DownloadSessionTests.simulator()
        let (interface, transport) = simulator.interface()
        let disc = try await interface.listContent()

        let first = UploadBatch.Job(title: "Eins")
        let cancelled = UploadBatch.Job(title: "Abgebrochen")
        let never = UploadBatch.Job(title: "Nie")
        let source = JobSource([first, cancelled, never])
        let log = EventLog()
        let uploaded = try await UploadBatch.run(on: interface, disc: disc) { source.next() } prepare: { job in
            if job.id == cancelled.id { throw CancellationError() }
            return Self.second
        } events: { log.record($0) }

        #expect(uploaded.count == 1)
        #expect(log.milestones(of: cancelled.id) == ["preparing", "cancelled"])
        #expect(log.milestones(of: never.id).isEmpty)
        let sent = await transport.sentCommands.map { hex(Array($0.dropFirst())) }
        #expect(sent.suffix(3) == [
            hex("1800 080046 f0030103 21 ff 000000"),
            hex("1800 080046 f0030103 81 ff"),
            hex("ff 0100 ffff ffff ffff ffff ffff ffff"),
        ])
    }

    /// Abbrechen, während der erste Titel übertragen wird: Der zweite ist da schon fertig
    /// aufbereitet, wird aber nicht mehr übertragen. Die Sitzung endet wie nach dem letzten Titel.
    @Test func cancellingDuringTransferSkipsPreparedTrack() async throws {
        let simulator = DownloadSessionTests.simulator()
        let (interface, transport) = simulator.interface()
        let disc = try await interface.listContent()

        let first = UploadBatch.Job(title: "Eins")
        let prepared = UploadBatch.Job(title: "Schon fertig")
        let never = UploadBatch.Job(title: "Nie")
        let source = JobSource([first, prepared, never])
        let log = EventLog()
        let cancelled = Mutex(false)
        let uploaded = try await UploadBatch.run(on: interface, disc: disc) { source.next() } prepare: { _ in
            Self.second
        } events: { event in
            log.record(event)
            // Der Klick auf „Abbrechen“ mitten in der Übertragung des ersten Titels.
            if case .transferring(first.id, _) = event {
                cancelled.withLock { $0 = true }
            }
        } shouldTransfer: { _ in
            !cancelled.withLock { $0 }
        }

        #expect(uploaded.map(\.title) == ["Eins"])
        #expect(log.milestones(of: first.id) == ["preparing", "transferring", "finishing", "done 4 Eins"])
        #expect(log.milestones(of: prepared.id) == ["preparing", "cancelled"])
        #expect(log.milestones(of: never.id).isEmpty)
        #expect(simulator.disc.disc.tracks.count == 5)
        let sent = await transport.sentCommands.map { hex(Array($0.dropFirst())) }
        #expect(sent.suffix(3) == [
            hex("1800 080046 f0030103 21 ff 000000"),
            hex("1800 080046 f0030103 81 ff"),
            hex("ff 0100 ffff ffff ffff ffff ffff ffff"),
        ])
    }

    @Test func titlesShareTheRemainingSpace() async throws {
        let simulator = DownloadSessionTests.simulator()
        let (interface, _) = simulator.interface()
        var disc = try await interface.listContent()
        // Die Disc mit Titeln zu je einer Zelle füllen, bis nur noch 3 Zellen (21 Zeichen) frei sind.
        while TitleLimits.remainingCharacters(for: disc).halfWidth > 21 {
            disc = disc.appendingTrack(DiscTrack(index: 0, title: "Siebene", fullWidthTitle: "", duration: 512,
                                                 encoding: .sp, channels: .stereo, flags: .unprotected))
        }
        // Der erste Name belegt 2 Zellen, für den zweiten bleibt eine.
        let source = JobSource([UploadBatch.Job(title: "Erster T"), UploadBatch.Job(title: "Zweiter Titel")])
        let uploaded = try await UploadBatch.run(on: interface, disc: disc) { source.next() } prepare: { _ in
            Self.second
        } events: { _ in }
        #expect(uploaded.map(\.title) == ["Erster T", "Zweiter"])
    }

    @Test func appendingTrackKeepsGroups() {
        let tracks = (0..<3).map {
            DiscTrack(index: $0, title: "T\($0)", fullWidthTitle: "", duration: 512 * 60,
                      encoding: .sp, channels: .stereo, flags: .unprotected)
        }
        let disc = Disc(
            title: "Test", fullWidthTitle: "", writable: true, writeProtected: false,
            usedFrames: 512 * 180, totalFrames: 512 * 4800, leftFrames: 512 * 4620, trackCount: 3,
            groups: [
                DiscGroup(index: 0, title: nil, fullWidthTitle: nil, tracks: [tracks[0]]),
                DiscGroup(index: 1, title: "Seite B", fullWidthTitle: nil, tracks: [tracks[1], tracks[2]]),
            ]
        )
        let new = DiscTrack(index: 3, title: "Neu", fullWidthTitle: "", duration: 512 * 25,
                            encoding: .sp, channels: .stereo, flags: .unprotected)
        let result = disc.appendingTrack(new)
        #expect(result.trackCount == 4)
        #expect(result.usedFrames == 512 * 205)
        #expect(result.leftFrames == 512 * 4595)
        #expect(result.groups.first { $0.isUngrouped }?.tracks.map(\.title) == ["T0", "Neu"])
        #expect(result.groups.first { $0.title == "Seite B" }?.tracks.map(\.index) == [1, 2])
        #expect(result.tracks.first { $0.title == "Neu" }?.index == 3)
    }
}
