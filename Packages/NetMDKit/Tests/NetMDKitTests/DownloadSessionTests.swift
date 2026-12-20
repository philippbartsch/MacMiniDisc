import CryptoKit
import Foundation
import Synchronization
import Testing
@testable import NetMDKit

@Suite("Download-Sitzung: Befehlsbytes wie netmd-js")
struct DownloadSessionTests {
    static func simulator() -> DownloadSimulator {
        DownloadSimulator(
            disc: WritableDisc(GroupEditingTests.plain),
            deviceNonce: CryptoVectors.deviceNonce,
            replyPlain: CryptoVectors.replyPlain
        )
    }

    @Test func sessionAndDownload() async throws {
        let simulator = Self.simulator()
        let (interface, transport) = simulator.interface()

        var session = try await MDSession.start(on: interface, hostNonce: CryptoVectors.hostNonce)
        #expect(session.sessionKey == CryptoVectors.sessionKey)

        let track = MDTrack(title: "Sinus 440 Hz", format: .pcm, data: CryptoVectors.data, chunkSize: 0x400)
        let progress = Mutex<[Int]>([])
        let result = try await session.download(track, rawKey: CryptoVectors.rawKey) { written, total in
            progress.withLock { $0.append(written) }
            #expect(total == 6144 + 24)
        }
        try await session.close()

        // Der neue Track ist Nummer 4 (ab 0) und hat seinen Titel.
        #expect(result.track == 4)
        #expect(result.replyData == CryptoVectors.replyPlain)
        #expect(simulator.disc.disc.tracks.last?.title == "Sinus 440 Hz")
        #expect(simulator.state.withLock { $0.committed } == [4])
        #expect(progress.withLock { $0.last } == 6144 + 24)

        // Bulk: Kopf + verschlüsselter Strom, erster Transfer genau 0x400 Bytes.
        let bulk = await transport.bulkWrites
        #expect(bulk.first?.count == 0x400)
        let received = simulator.receivedBulk
        #expect(Array(received.prefix(24)) == [0, 0, 0, 0, 0x00, 0x00, 0x18, 0x00] + CryptoVectors.packetKey + [UInt8](repeating: 0, count: 8))
        #expect(SHA256.hash(data: Array(received.dropFirst(24))).map { String(format: "%02x", $0) }.joined() == CryptoVectors.streamSHA256)

        let sent = await transport.sentCommands.map { hex(Array($0.dropFirst())) }
        let secure = sent.filter { $0.hasPrefix("1800080046f0030103") }
        let ekb = EKBOpenSource()
        #expect(secure == [
            hex("1800 080046 f0030103 80 ff"),
            hex("1800 080046 f0030103 11 ff"),
            hex("1800 080046 f0030103 12 ff 0048 0000 0048 00000002 00000009 26422642 00000000")
                + hex(ekb.chain.flatMap { $0 }) + hex(ekb.signature),
            hex("1800 080046 f0030103 20 ff 000000 0001020304050607"),
            hex("1800 080046 f0030103 22 ff 0000") + hex(CryptoVectors.setupDownloadArgument),
            hex("1800 080046 f0030103 28 ff 000100 1001 ffff 00 00 06 00000003 00001818"),
            hex("1800 080046 f0030103 48 ff 00 1001 0004") + hex(CryptoVectors.commitAuthentication),
            hex("1800 080046 f0030103 21 ff 000000"),
            hex("1800 080046 f0030103 81 ff"),
        ])
        // Titel kommt zwischen sendTrack und commitTrack.
        let titleIndex = sent.firstIndex { $0.hasPrefix("1807022018020004") }
        let commitIndex = sent.firstIndex { $0.hasPrefix("1800080046f003010348") }
        #expect(titleIndex != nil && commitIndex != nil && titleIndex! < commitIndex!)
    }

    @Test func fullWidthTitleIsWrittenToo() async throws {
        let simulator = Self.simulator()
        let (interface, _) = simulator.interface()
        let session = try await MDSession.start(on: interface, hostNonce: CryptoVectors.hostNonce)
        let track = MDTrack(title: "Test", fullWidthTitle: "テスト", format: .pcm, data: Data(count: 4096))
        _ = try await session.download(track, rawKey: CryptoVectors.rawKey)
        #expect(simulator.disc.disc.tracks.last?.fullWidthTitle == "テスト")
    }

    @Test func prepareAndDownloadInOneGo() async throws {
        let simulator = Self.simulator()
        let (interface, transport) = simulator.interface()
        let result = try await interface.download(MDTrack(title: "Kurz", format: .pcm, data: Data(count: 2048)))
        #expect(result.track == 4)
        let sent = await transport.sentCommands.map { hex(Array($0.dropFirst())) }
        // acquire vor der Sitzung, release am Ende; dazwischen kein Fehler.
        #expect(sent.contains(hex("ff 010c ffff ffff ffff ffff ffff ffff")))
        #expect(sent.last == hex("ff 0100 ffff ffff ffff ffff ffff ffff"))
        #expect(sent.contains(hex("1800 080046 f0030103 2b ff 0001")))
        #expect(simulator.state.withLock { $0.acquired } == false)
    }
}
