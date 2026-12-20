import Foundation
import Testing
@testable import NetMDKit

/// Nach jeder Übertragung, ob erfolgreich, abgebrochen oder mit Fehler, muss das Gerät wieder
/// frei sein: Sitzungsschlüssel vergessen, Sitzung verlassen, Reservierung aufgehoben.
@Suite("Übertragen: Aufräumen in jedem Fall")
struct UploadCleanupTests {
    static func run(_ simulator: DownloadSimulator, jobs: [UploadBatch.Job],
                    prepare: @escaping @Sendable (UploadBatch.Job) async throws -> Data = { _ in Data(count: 4096) })
        async throws -> (sent: [String], log: EventLog) {
        let (interface, transport) = simulator.interface()
        let disc = try await interface.listContent()
        let source = JobSource(jobs)
        let log = EventLog()
        do {
            try await UploadBatch.run(on: interface, disc: disc) { source.next() } prepare: { try await prepare($0) }
                events: { log.record($0) }
        } catch {
            // Fehler prüft der jeweilige Test über die Ereignisse und den Gerätezustand.
            let sent = await transport.sentCommands.map { hex(Array($0.dropFirst())) }
            throw CleanupFailure(underlying: error, sent: sent, log: log)
        }
        return (await transport.sentCommands.map { hex(Array($0.dropFirst())) }, log)
    }

    struct CleanupFailure: Error {
        let underlying: Error
        let sent: [String]
        let log: EventLog
    }

    static let closing = [
        hex("1800 080046 f0030103 21 ff 000000"),
        hex("1800 080046 f0030103 81 ff"),
        hex("ff 0100 ffff ffff ffff ffff ffff ffff"),
    ]

    @Test func success() async throws {
        let simulator = DownloadSessionTests.simulator()
        let (sent, _) = try await Self.run(simulator, jobs: [UploadBatch.Job(title: "Eins")])
        #expect(Array(sent.suffix(3)) == Self.closing)
        #expect(simulator.isIdle)
    }

    @Test func cancelledBeforeFirstTrack() async throws {
        let simulator = DownloadSessionTests.simulator()
        let job = UploadBatch.Job(title: "Abgebrochen")
        let (sent, log) = try await Self.run(simulator, jobs: [job]) { _ in throw CancellationError() }
        #expect(log.milestones(of: job.id) == ["preparing", "cancelled"])
        // Ohne Titel kein Sitzungsschlüssel-Fehler: Die Sitzung wird trotzdem verlassen.
        #expect(Array(sent.suffix(3)) == Self.closing)
        #expect(simulator.isIdle)
    }

    /// Fehler beim Öffnen der Sitzung (Schlüssel abgelehnt): Sitzung verlassen, Gerät freigeben.
    @Test func keyDataRejected() async throws {
        let simulator = DownloadSessionTests.simulator()
        simulator.fail(0x12)
        let (interface, transport) = simulator.interface()
        await #expect(throws: NetMDError.self) { _ = try await UploadSession.begin(on: interface) }
        let sent = await transport.sentCommands.map { hex(Array($0.dropFirst())) }
        #expect(Array(sent.suffix(2)) == Array(Self.closing.suffix(2)))
        #expect(simulator.isIdle)
    }

    @Test(arguments: [UInt8(0x22), 0x28, 0x48])
    func deviceRejectsDuringTrack(command: UInt8) async throws {
        let simulator = DownloadSessionTests.simulator()
        simulator.fail(command)
        let job = UploadBatch.Job(title: "Fehler")
        do {
            _ = try await Self.run(simulator, jobs: [job, UploadBatch.Job(title: "Danach")])
            Issue.record("Die Übertragung hätte scheitern müssen")
        } catch let failure as CleanupFailure {
            #expect(failure.underlying is NetMDError)
            #expect(Array(failure.sent.suffix(3)) == Self.closing)
            #expect(!failure.log.milestones(of: job.id).contains { $0.hasPrefix("done") })
        }
        #expect(simulator.isIdle)
        #expect(simulator.state.withLock { $0.committed }.isEmpty)
    }

    /// Eine Sitzung, die ein anderes Programm offen gelassen hat, lässt sich beenden; ohne
    /// offene Sitzung passiert nichts.
    @Test func staleSessionIsEnded() async throws {
        let simulator = DownloadSessionTests.simulator()
        let (interface, _) = simulator.interface()
        try await interface.enterSecureSession()
        _ = try await interface.sessionKeyExchange(hostNonce: CryptoVectors.hostNonce)
        #expect(!simulator.isIdle)
        await interface.endStaleSecureSession()
        #expect(simulator.isIdle)
        await interface.endStaleSecureSession()
        #expect(simulator.isIdle)
    }
}
