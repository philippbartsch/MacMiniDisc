import Foundation
import Synchronization
import Testing
@testable import NetMDKit

@Suite("Übertragen: Platz und Titelnamen")
struct UploadPlanningTests {
    static func disc(leftSeconds: Int, tracks: Int = 2) -> Disc {
        Disc(title: "Test Disc", fullWidthTitle: "", writable: true, writeProtected: false,
             usedFrames: 0, totalFrames: 80 * 60 * 512, leftFrames: leftSeconds * 512,
             trackCount: tracks, groups: [])
    }

    @Test func spaceCheck() {
        let disc = Self.disc(leftSeconds: 300)
        #expect(UploadSpace.check(disc: disc, durations: [180, 100]) == .fits)
        guard case .notEnoughTime(let missing) = UploadSpace.check(disc: disc, durations: [180, 130]) else {
            Issue.record("Platz hätte nicht reichen dürfen")
            return
        }
        #expect(abs(missing - 10) < 0.1)
        // Der Text hängt von der Sprache ab, die fehlende Zeit (aufgerundet) nicht.
        #expect(UploadSpace.check(disc: disc, durations: [180, 130]).message?.contains("0:11") == true)
        #expect(UploadSpace.check(disc: Self.disc(leftSeconds: 300, tracks: 254), durations: [10, 10])
            == .tooManyTracks(free: 1))
        // Aufrunden auf ganze Frames: genau passend bleibt passend, ein Hauch mehr nicht.
        let exact = Self.disc(leftSeconds: 1)
        #expect(UploadSpace.check(disc: exact, durations: [0.99]) == .fits)
    }

    @Test func titleBudgetShortensAndCounts() {
        var budget = TitleBudget(halfWidth: 21, fullWidth: 14)
        let first = budget.fit("Grüße aus Köln", fullWidthTitle: "テスト")
        #expect(first.title == "Gruesse aus Koeln")   // 17 Zeichen passen, verbraucht 3 Zellen = 21
        #expect(first.fullWidthTitle == "テスト")       // 6 Bytes → 7 verbraucht
        #expect(budget.halfWidth == 0)
        #expect(budget.fullWidth == 7)
        let second = budget.fit("Noch einer", fullWidthTitle: "ながいタイトル")
        #expect(second.title == "")                   // kein Platz mehr
        #expect(second.fullWidthTitle == "ながい")      // 7 Bytes Platz → 3 Zeichen
    }
}

@Suite("Übertragen: Sitzung mit mehreren Titeln")
struct UploadSessionTests {
    @Test func twoTracksInOneSession() async throws {
        let simulator = DownloadSessionTests.simulator()
        let (interface, transport) = simulator.interface()

        var upload = try await UploadSession.begin(on: interface)
        let first = try await upload.upload(MDTrack(title: "Eins", format: .pcm, data: Data(count: 5000)))
        let second = try await upload.upload(MDTrack(title: "Zwei", format: .pcm, data: Data(count: 2048)))
        try await upload.end()

        #expect(first.track == 4)
        #expect(second.track == 5)
        #expect(simulator.disc.disc.tracks.suffix(2).map(\.title) == ["Eins", "Zwei"])
        #expect(simulator.state.withLock { $0.committed } == [4, 5])

        let sent = await transport.sentCommands.map { hex(Array($0.dropFirst())) }
        let sessionCommands = sent.filter { $0.hasPrefix("1800080046f0030103") }.map { String($0.prefix(20)) }
        #expect(sessionCommands == [
            "1800080046f003010321",   // prepareDownload: alte Sitzung vergessen (abgelehnt, egal)
            "1800080046f00301032b",   // disableNewTrackProtection
            "1800080046f003010380",   // enterSecureSession (nur einmal)
            "1800080046f003010311",
            "1800080046f003010312",
            "1800080046f003010320",
            "1800080046f003010322", "1800080046f003010328", "1800080046f003010348",   // Titel 1
            "1800080046f003010322", "1800080046f003010328", "1800080046f003010348",   // Titel 2
            "1800080046f003010321",
            "1800080046f003010381",
        ])
        #expect(sent.last == hex("ff 0100 ffff ffff ffff ffff ffff ffff"))
    }

    /// Ein begonnener Titel läuft zu Ende, auch wenn die Task abgebrochen wird.
    @Test func cancelledTaskStillFinishesTrack() async throws {
        let simulator = DownloadSessionTests.simulator()
        let (interface, _) = simulator.interface()
        let upload = try await UploadSession.begin(on: interface)

        let task = Task { try await upload.upload(MDTrack(title: "Ganz", format: .pcm, data: Data(count: 8192))) }
        task.cancel()
        let result = try await task.value
        #expect(result.track == 4)
        #expect(simulator.state.withLock { $0.committed } == [4])
        #expect(simulator.disc.disc.tracks.last?.title == "Ganz")
    }

    @Test func abandonAfterError() async throws {
        let simulator = DownloadSessionTests.simulator()
        let (interface, transport) = simulator.interface()
        var upload = try await UploadSession.begin(on: interface)
        await upload.abandon()
        await #expect(throws: NetMDError.self) {
            _ = try await upload.upload(MDTrack(title: "", format: .pcm, data: Data(count: 2048)))
        }
        let sent = await transport.sentCommands.map { hex(Array($0.dropFirst())) }
        #expect(sent.suffix(3) == [
            hex("1800 080046 f0030103 21 ff 000000"),
            hex("1800 080046 f0030103 81 ff"),
            hex("ff 0100 ffff ffff ffff ffff ffff ffff"),
        ])
    }
}
