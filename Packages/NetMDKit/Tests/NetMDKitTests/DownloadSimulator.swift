import Foundation
import Synchronization
@testable import NetMDKit

/// Simuliert die gesicherte Download-Sitzung eines Geräts. Titelbefehle beantwortet die
/// darunterliegende `WritableDisc`, an die ein übertragener Track angehängt wird.
final class DownloadSimulator: Sendable {
    struct State {
        var secureSession = false
        var sessionKey: [UInt8]?
        var expectedBulkBytes = 0
        var receivedBulk: [UInt8] = []
        var announcement: (wireformat: Int, discFormat: Int, frames: Int, totalBytes: Int)?
        var committed: [Int] = []
        var acquired = false
        /// Befehle der Sitzung (Byte nach f0030103), die das Gerät ablehnt.
        var failing: Set<UInt8> = []
    }

    /// Lässt das Gerät diese Sitzungsbefehle ablehnen (z. B. 0x28 für sendTrack).
    func fail(_ commands: UInt8...) {
        state.withLock { $0.failing.formUnion(commands) }
    }

    /// Ist das Gerät wieder frei: keine Sitzung, kein Sitzungsschlüssel, nicht reserviert?
    var isIdle: Bool {
        state.withLock { !$0.secureSession && $0.sessionKey == nil && !$0.acquired }
    }

    let disc: WritableDisc
    let deviceNonce: [UInt8]
    let leafID: [UInt8]
    let rootKey: [UInt8]
    /// Klartext der verschlüsselten Antwort auf sendTrack (32 Bytes).
    let replyPlain: [UInt8]
    let state = Mutex(State())

    init(disc: WritableDisc, deviceNonce: [UInt8], leafID: [UInt8] = [UInt8](repeating: 0x42, count: 8),
         rootKey: [UInt8] = EKBOpenSource().rootKey, replyPlain: [UInt8] = [UInt8](repeating: 0, count: 32)) {
        self.disc = disc
        self.deviceNonce = deviceNonce
        self.leafID = leafID
        self.rootKey = rootKey
        self.replyPlain = replyPlain
    }

    func interface(vendorID: UInt16 = 0x054c, productID: UInt16 = 0x0086) -> (NetMDInterface, MockTransport) {
        let model = NetMDDeviceModel(vendorID: vendorID, productID: productID, name: "Test")
        let transport = MockTransport(respond: { [self] in respond($0) }, bulkOut: { [self] in bulk($0) })
        return (NetMDInterface(device: NetMDDevice(transport: transport, model: model)), transport)
    }

    private func reply(_ format: String, _ args: QueryArgument...) -> [UInt8] {
        [0x09] + ((try? formatQuery(format, arguments: args)) ?? [])
    }

    func respond(_ command: [UInt8]) -> [UInt8] {
        let body = Array(command.dropFirst())
        func matches(_ hex: String) -> Bool { body.starts(with: (try? formatQuery(hex)) ?? [0xff, 0xff]) }

        if matches("ff 010c") { state.withLock { $0.acquired = true }; return [0x09] + body }
        if matches("ff 0100") { state.withLock { $0.acquired = false }; return [0x09] + body }
        let prefix = (try? formatQuery("1800 080046 f0030103")) ?? []
        if body.starts(with: prefix), body.count > prefix.count,
           state.withLock({ $0.failing.contains(body[prefix.count]) }) {
            return [0x0a] + body
        }
        if matches("1800 080046 f0030103 2b ff") { return reply("1800 080046 f0030103 2b 00 0001") }
        if matches("1800 080046 f0030103 80 ff") {
            state.withLock { $0.secureSession = true }
            return reply("1800 080046 f0030103 80 00")
        }
        if matches("1800 080046 f0030103 81 ff") {
            let open = state.withLock { s -> Bool in defer { s.secureSession = false }; return s.secureSession }
            return open ? reply("1800 080046 f0030103 81 00") : [0x0a] + body
        }
        if matches("1800 080046 f0030103 11 ff") { return reply("1800 080046 f0030103 11 00 %*", .bytes(leafID)) }
        if matches("1800 080046 f0030103 12 ff") { return reply("1800 080046 f0030103 12 01 0000 00000000") }
        if let r = try? scanQuery(body, "1800 080046 f0030103 20 ff 000000 %*"), let host = try? r.bytes(0) {
            let key = try? NetMDCrypto.retailMAC(key: rootKey, host + deviceNonce)
            state.withLock { $0.sessionKey = key }
            return reply("1800 080046 f0030103 20 00 000000 %*", .bytes(deviceNonce))
        }
        if matches("1800 080046 f0030103 21 ff") {
            let had = state.withLock { s -> Bool in defer { s.sessionKey = nil }; return s.sessionKey != nil }
            return had ? reply("1800 080046 f0030103 21 00 000000") : [0x0a] + body
        }
        if matches("1800 080046 f0030103 22 ff") { return reply("1800 080046 f0030103 22 00 0000") }
        if let r = try? scanQuery(body, "1800 080046 f0030103 28 ff 000100 1001 ffff 00 %b %b %d %d"),
           let wire = try? r.int(0), let format = try? r.int(1), let frames = try? r.int(2), let total = try? r.int(3) {
            state.withLock {
                $0.announcement = (wire, format, frames, total)
                $0.expectedBulkBytes = total
                $0.receivedBulk = []
            }
            // Zwischenantwort (interim), wie bei echten Geräten.
            return [0x0f] + ((try? formatQuery("1800 080046 f0030103 28 00 000100 1001 ffff 00")) ?? []) + [0x00, 0x00]
        }
        if let r = try? scanQuery(body, "1800 080046 f0030103 48 ff 00 1001 %w %*"), let track = try? r.int(0) {
            state.withLock { $0.committed.append(track) }
            return reply("1800 080046 f0030103 48 00 00 1001 %w", .int(track))
        }
        // Gerätestatus wie vom MZ-N707 im Leerlauf („ready“) aufgezeichnet.
        for (query, answer) in RecordedMZN707Tests.replies.prefix(4) where matches(query) {
            return [0x09] + ((try? formatQuery(answer)) ?? [])
        }
        return disc.respond(command)
    }

    func bulk(_ data: [UInt8]) -> [UInt8]? {
        let done = state.withLock { s -> Bool in
            s.receivedBulk += data
            return s.receivedBulk.count >= s.expectedBulkBytes
        }
        guard done else { return nil }
        let (key, frames) = state.withLock { ($0.sessionKey ?? [], $0.announcement?.frames ?? 0) }
        let track = disc.appendTrack(frames: frames)
        let encrypted = (try? NetMDCrypto.desEncryptCBC(key: key, iv: [UInt8](repeating: 0, count: 8), replyPlain)) ?? []
        return reply("1800 080046 f0030103 28 00 000100 1001 %w 00 0000 00000000 00000000 %*", .int(track), .bytes(encrypted))
    }

    var receivedBulk: [UInt8] { state.withLock { $0.receivedBulk } }
}

extension WritableDisc {
    /// Hängt einen leeren SP-Track an und liefert seine Nummer.
    func appendTrack(frames: Int) -> Int {
        let seconds = frames * 2048 / (44_100 * 4)
        return mutate { disc in
            disc.tracks.append(.init(
                title: "", fullWidthTitle: "",
                length: DiscTime(hours: 0, minutes: seconds / 60, seconds: seconds % 60, frames: 0)
            ))
            return disc.tracks.count - 1
        }
    }
}
