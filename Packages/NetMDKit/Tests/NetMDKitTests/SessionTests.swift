import Synchronization
import Testing
@testable import NetMDKit

/// Zählt, wie viele Vorgänge gleichzeitig laufen, und merkt sich die Reihenfolge.
private final class Recorder: Sendable {
    private let state = Mutex((running: 0, maxRunning: 0, order: [Int]()))

    func begin(_ id: Int) {
        state.withLock {
            $0.running += 1
            $0.maxRunning = max($0.maxRunning, $0.running)
            $0.order.append(id)
        }
    }

    func end() { state.withLock { $0.running -= 1 } }
    var maxRunning: Int { state.withLock { $0.maxRunning } }
    var order: [Int] { state.withLock { $0.order } }
}

/// Hält einen Vorgang fest, bis der Test sie öffnet. So hängt kein Test davon ab, wie schnell
/// der Planer Aufgaben startet (früher: feste Wartezeiten, die unter Last zu kurz waren).
private final class Gate: Sendable {
    private let stream: AsyncStream<Void>
    private let continuation: AsyncStream<Void>.Continuation

    init() { (stream, continuation) = AsyncStream.makeStream() }

    func open() { continuation.finish() }

    /// Wartet, bis die Schranke offen ist; endet auch, wenn die Aufgabe abgebrochen wird.
    func wait() async { for await _ in stream {} }
}

private struct WaitTimeout: Error, CustomStringConvertible {
    let limit: Duration
    var description: String { "Bedingung nach \(limit) nicht erfüllt" }
}

/// Wartet, bis `condition` gilt, höchstens `limit`; danach ein Fehler statt endlosem Warten.
private func waitUntil(_ limit: Duration = .seconds(10), _ condition: () async -> Bool) async throws {
    let deadline = ContinuousClock.now + limit
    while await !condition() {
        guard ContinuousClock.now < deadline else { throw WaitTimeout(limit: limit) }
        try await Task.sleep(for: .milliseconds(1))
    }
}

@Suite("Serielle Warteschlange", .timeLimit(.minutes(1)))
struct SerialQueueTests {
    @Test func operationsNeverOverlap() async throws {
        let queue = SerialQueue()
        let recorder = Recorder()
        try await withThrowingTaskGroup(of: Void.self) { group in
            for id in 0..<8 {
                group.addTask {
                    try await queue.run {
                        recorder.begin(id)
                        try await Task.sleep(for: .milliseconds(5))
                        recorder.end()
                    }
                }
            }
            try await group.waitForAll()
        }
        #expect(recorder.maxRunning == 1)
        #expect(recorder.order.count == 8)
    }

    @Test func runsInArrivalOrder() async throws {
        let queue = SerialQueue()
        let recorder = Recorder()
        let gate = Gate()
        defer { gate.open() }
        // Der erste Vorgang hält die Schlange, bis alle anderen eingereiht sind.
        let first = Task {
            try await queue.run {
                recorder.begin(0)
                await gate.wait()
                recorder.end()
            }
        }
        try await waitUntil { await queue.isBusy }
        var tasks: [Task<Void, Error>] = []
        for id in 1...4 {
            tasks.append(Task { try await queue.run { recorder.begin(id); recorder.end() } })
            // Reihenfolge des Eintreffens festlegen
            try await waitUntil { await queue.waiterCount == id }
        }
        gate.open()
        try await first.value
        for task in tasks { try await task.value }
        #expect(recorder.order == [0, 1, 2, 3, 4])
    }

    @Test func runIfIdleSkipsWhileBusy() async throws {
        let queue = SerialQueue()
        let gate = Gate()
        defer { gate.open() }
        let busy = Task { try await queue.run { await gate.wait() } }
        try await waitUntil { await queue.isBusy }
        let skipped = try await queue.runIfIdle { 1 }
        #expect(skipped == nil)
        gate.open()
        try await busy.value
        let ran = try await queue.runIfIdle { 2 }
        #expect(ran == 2)
        #expect(await queue.isBusy == false)
    }

    @Test func cancelledWaiterDoesNotRunAndFreesTheQueue() async throws {
        let queue = SerialQueue()
        let recorder = Recorder()
        let gate = Gate()
        defer { gate.open() }
        let first = Task { try await queue.run { await gate.wait() } }
        try await waitUntil { await queue.isBusy }
        let waiting = Task { try await queue.run { recorder.begin(1); recorder.end() } }
        // Der zweite Vorgang wartet sicher, weil der erste erst nach dem Abbruch fertig wird.
        try await waitUntil { await queue.waiterCount == 1 }
        waiting.cancel()
        gate.open()
        try await first.value
        await #expect(throws: CancellationError.self) { try await waiting.value }
        #expect(recorder.order.isEmpty)
        // Die Schlange ist danach wieder frei.
        #expect(try await queue.run { 3 } == 3)
        #expect(await queue.isBusy == false)
    }

    @Test("Warten mit Zeitlimit endet mit Fehler statt zu hängen")
    func waitUntilGivesUp() async {
        await #expect(throws: WaitTimeout.self) {
            try await waitUntil(.milliseconds(20)) { false }
        }
    }

    @Test func errorReleasesTheQueue() async throws {
        let queue = SerialQueue()
        await #expect(throws: NetMDError.self) {
            try await queue.run { throw NetMDError.emptyReply }
        }
        #expect(await queue.isBusy == false)
    }
}

@Suite("Disc-Wechsel erkennen")
struct DiscChangeTests {
    private func status(_ present: Bool, _ state: DeviceState) -> DeviceStatus {
        DeviceStatus(discPresent: present, state: state, track: present ? 0 : nil, time: nil)
    }

    @Test func insertedAfterReadingTOC() {
        let none = status(false, .noDisc)
        let reading = status(false, .readingTOC)
        let ready = status(true, .ready)
        #expect(DeviceStatus.discChange(from: none, to: reading) == .none)
        #expect(DeviceStatus.discChange(from: reading, to: ready) == .inserted)
        #expect(DeviceStatus.discChange(from: none, to: ready) == .inserted)
    }

    @Test func removed() {
        #expect(DeviceStatus.discChange(from: status(true, .ready), to: status(false, .noDisc)) == .removed)
        #expect(DeviceStatus.discChange(from: status(true, .playing), to: status(false, .readingTOC)) == .removed)
    }

    @Test func playbackChangesAreNoDiscChange() {
        #expect(DeviceStatus.discChange(from: status(true, .ready), to: status(true, .playing)) == .none)
        #expect(DeviceStatus.discChange(from: status(false, .noDisc), to: status(false, .noDisc)) == .none)
    }
}
