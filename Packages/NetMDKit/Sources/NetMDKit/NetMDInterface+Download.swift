// Befehle der gesicherten Download-Sitzung. Port aus netmd-interface.ts (netmd-js, GPL-2.0).
// „Download“ heißt in NetMD die Übertragung vom Computer zum Gerät.

import Foundation

extension NetMDInterface {
    /// Wartet auch dann, wenn die Task abgebrochen ist.
    static func uncancellableSleep(_ duration: Duration) async {
        await Task.detached { try? await Task.sleep(for: duration) }.value
    }
}

/// Ergebnis einer Übertragung.
public struct DownloadResult: Sendable, Equatable {
    /// Nummer des neuen Tracks (ab 0).
    public var track: Int
    /// Entschlüsselte Antwortdaten des Geräts (darin UUID und Content-ID), nur zur Information.
    public var replyData: [UInt8]
}

extension NetMDInterface {
    /// Entspricht `disableNewTrackProtection`.
    public func disableNewTrackProtection(_ value: Int) async throws {
        let reply = try await sendQuery(formatQuery("1800 080046 f0030103 2b ff %w", .int(value)))
        _ = try scanQuery(reply, "1800 080046 f0030103 2b 00 %?%?")
    }

    /// Entspricht `enterSecureSession`.
    public func enterSecureSession() async throws {
        let reply = try await sendQuery(formatQuery("1800 080046 f0030103 80 ff"))
        _ = try scanQuery(reply, "1800 080046 f0030103 80 00")
    }

    /// Entspricht `leaveSecureSession`.
    public func leaveSecureSession() async throws {
        let reply = try await sendQuery(formatQuery("1800 080046 f0030103 81 ff"))
        _ = try scanQuery(reply, "1800 080046 f0030103 81 00")
    }

    /// Entspricht `getLeafID`.
    public func getLeafID() async throws -> [UInt8] {
        let reply = try await sendQuery(formatQuery("1800 080046 f0030103 11 ff"))
        return try scanQuery(reply, "1800 080046 f0030103 11 00 %*").bytes(0)
    }

    /// Entspricht `sendKeyData`: schickt dem Gerät den EKB.
    public func sendKeyData(ekbID: UInt32, chain: [[UInt8]], depth: Int, signature: [UInt8]) async throws {
        guard chain.allSatisfy({ $0.count == 16 }) else {
            throw NetMDCryptoError.invalidLength("Jeder Schlüssel der Kette braucht 16 Bytes")
        }
        guard (1...63).contains(depth) else { throw NetMDCryptoError.invalidLength("Tiefe \(depth)") }
        guard signature.count == 24 else { throw NetMDCryptoError.invalidLength("Signatur mit \(signature.count) Bytes") }
        let dataBytes = 16 + 16 * chain.count + 24
        let reply = try await sendQuery(formatQuery(
            "1800 080046 f0030103 12 ff %w 0000 %w %d %d %d 00000000 %* %*",
            .int(dataBytes), .int(dataBytes), .int(chain.count), .int(depth), .int(ekbID),
            .bytes(chain.flatMap { $0 }), .bytes(signature)
        ))
        _ = try scanQuery(reply, "1800 080046 f0030103 12 01 %?%? %?%?%?%?")
    }

    /// Entspricht `sessionKeyExchange`: tauscht Nonces aus und liefert die des Geräts.
    public func sessionKeyExchange(hostNonce: [UInt8]) async throws -> [UInt8] {
        guard hostNonce.count == 8 else { throw NetMDCryptoError.invalidLength("Host-Nonce mit \(hostNonce.count) Bytes") }
        let reply = try await sendQuery(formatQuery("1800 080046 f0030103 20 ff 000000 %*", .bytes(hostNonce)))
        // „20 %?“ statt „20 00“: Fix für Panasonic SJ-MR270 aus netmd-js.
        return try scanQuery(reply, "1800 080046 f0030103 20 %? 000000 %#").bytes(0)
    }

    /// Entspricht `sessionKeyForget`.
    public func sessionKeyForget() async throws {
        let reply = try await sendQuery(formatQuery("1800 080046 f0030103 21 ff 000000"))
        _ = try scanQuery(reply, "1800 080046 f0030103 21 00 000000")
    }

    /// Entspricht `setupDownload`: Content-ID und KEK, mit dem Sitzungsschlüssel verschlüsselt.
    public func setupDownload(contentID: [UInt8], kek: [UInt8], sessionKey: [UInt8]) async throws {
        guard contentID.count == 20 else { throw NetMDCryptoError.invalidLength("Content-ID mit \(contentID.count) Bytes") }
        guard kek.count == 8 else { throw NetMDCryptoError.invalidLength("KEK mit \(kek.count) Bytes") }
        guard sessionKey.count == 8 else { throw NetMDCryptoError.invalidLength("Sitzungsschlüssel mit \(sessionKey.count) Bytes") }
        let message: [UInt8] = [1, 1, 1, 1] + contentID + kek
        let encrypted = try NetMDCrypto.desEncryptCBC(key: sessionKey, iv: [UInt8](repeating: 0, count: 8), message)
        let reply = try await sendQuery(formatQuery("1800 080046 f0030103 22 ff 0000 %*", .bytes(encrypted)))
        _ = try scanQuery(reply, "1800 080046 f0030103 22 00 0000")
    }

    /// Entspricht `commitTrack`: bestätigt den übertragenen Track.
    public func commitTrack(_ track: Int, sessionKey: [UInt8]) async throws {
        guard sessionKey.count == 8 else { throw NetMDCryptoError.invalidLength("Sitzungsschlüssel mit \(sessionKey.count) Bytes") }
        let authentication = try NetMDCrypto.desEncryptECB(key: sessionKey, [UInt8](repeating: 0, count: 8))
        let reply = try await sendQuery(formatQuery(
            "1800 080046 f0030103 48 ff 00 1001 %w %*", .int(track), .bytes(authentication)
        ))
        _ = try scanQuery(reply, "1800 080046 f0030103 48 00 00 1001 %?%?")
    }

    /// Entspricht `terminate`.
    public func terminate() async throws {
        _ = try await sendQuery(formatQuery("1800 080046 f0030103 2a ff00"))
    }

    /// Entspricht `sendTrack`: kündigt den Track an, schickt die verschlüsselten Pakete per Bulk
    /// und liest danach die Antwort mit der Nummer des neuen Tracks.
    /// - Parameter progress: (geschrieben, gesamt) in Bytes, inklusive 24 Bytes Paketkopf.
    ///   Abweichend von netmd-js zählt der Kopf mit, damit am Ende „gesamt“ erreicht wird.
    public func sendTrack(
        wireformat: Wireformat,
        discFormat: DiscFormat,
        frames: Int,
        packets: TrackPackets,
        sessionKey: [UInt8],
        progress: (@Sendable (_ written: Int, _ total: Int) -> Void)? = nil
    ) async throws -> DownloadResult {
        guard sessionKey.count == 8 else { throw NetMDCryptoError.invalidLength("Sitzungsschlüssel mit \(sessionKey.count) Bytes") }
        var packets = packets

        // Sharp-Geräte sind langsam (netmd-js wartet ebenso).
        try await Task.sleep(for: .milliseconds(200))

        let totalBytes = packets.totalSize + 24
        var reply = try await sendQuery(formatQuery(
            "1800 080046 f0030103 28 ff 000100 1001 ffff 00 %b %b %d %d",
            .int(wireformat.rawValue), .int(discFormat.rawValue), .int(frames), .int(totalBytes)
        ), acceptInterim: true)
        _ = try scanQuery(reply, "1800 080046 f0030103 28 00 000100 1001 %?%? 00 %*")

        // Ab hier erwartet das Gerät die Daten; ein Abbruch würde es hängen lassen.
        await Self.uncancellableSleep(.milliseconds(200))

        var written = 0
        var first = true
        while let data = try packets.next() {
            progress?(written, totalBytes)
            let binpack = first ? packets.header + data : data
            first = false
            try await device.writeBulk(binpack)
            written += binpack.count
        }
        progress?(written, totalBytes)

        reply = try await readReply()
        _ = try await device.getReplyLength()

        let result = try scanQuery(
            reply, "1800 080046 f0030103 28 00 000100 1001 %w 00 %?%? %?%?%?%? %?%?%?%? %*"
        )
        let encryptedReply = try result.bytes(1)
        var replyData: [UInt8] = []
        if !encryptedReply.isEmpty, encryptedReply.count % 8 == 0 {
            replyData = (try? NetMDCrypto.desDecryptCBC(
                key: sessionKey, iv: [UInt8](repeating: 0, count: 8), encryptedReply
            )) ?? []
        }
        return DownloadResult(track: try result.int(0), replyData: replyData)
    }
}
