import CryptoKit
import Foundation
import Testing
@testable import NetMDKit

/// Erwartete Werte aus Tools/make_crypto_vectors.py: Der Algorithmus von netmd-js Schritt für
/// Schritt mit dem System-openssl (LibreSSL) nachgerechnet, unabhängig von CommonCrypto.
enum CryptoVectors {
    static let hostNonce = bytes("0001020304050607")
    static let deviceNonce = bytes("f0e1d2c3b4a59687")
    static let sessionKey = bytes("3b1a33e58ced808d")
    static let setupDownloadArgument = bytes("a237a1beeda12865674c1753f604a5f5075157f47f6b88f8ce685a54f7368fa8")
    static let commitAuthentication = bytes("052ff91e1a399430")
    static let rawKey = bytes("0011223344556677")
    static let packetKey = bytes("cabf9d936f9ffb6c")
    static let streamHead = "3cc1aaa1f318641a9c2bfdf34bb6eb43"
    static let streamTail = "499775867148904670b34287f6152a9b"
    static let streamSHA256 = "cc9a6d3b0379ba9490f74dd823377b0e212994d91720b3bc6f9d8bb7feefee02"
    static let replyPlain = bytes("555549443132333400000000434349442d303132333435363738394142434445")

    /// 5000 Bytes Testdaten, aufgefüllt auf 3 Frames (6144 Bytes).
    static let data = Data((0..<5000).map { UInt8(truncatingIfNeeded: $0 * 7 + 3) })

    static func bytes(_ hex: String) -> [UInt8] {
        stride(from: 0, to: hex.count, by: 2).map {
            let start = hex.index(hex.startIndex, offsetBy: $0)
            return UInt8(hex[start..<hex.index(start, offsetBy: 2)], radix: 16)!
        }
    }
}

@Suite("Kryptografie wie netmd-js")
struct CryptoTests {
    @Test func knownDESVector() throws {
        // NBS-Testvektor: Schlüssel 0123456789abcdef, Klartext „Now is t“.
        let encrypted = try NetMDCrypto.desEncryptECB(key: CryptoVectors.bytes("0123456789abcdef"), Array("Now is t".utf8))
        #expect(hex(encrypted) == "3fa40e8a984d4815")
        #expect(try NetMDCrypto.desDecryptECB(key: CryptoVectors.bytes("0123456789abcdef"), encrypted) == Array("Now is t".utf8))
    }

    @Test func retailMACGivesSessionKey() throws {
        let key = try NetMDCrypto.retailMAC(key: EKBOpenSource().rootKey, CryptoVectors.hostNonce + CryptoVectors.deviceNonce)
        #expect(key == CryptoVectors.sessionKey)
        // Mehrere Blöcke vor dem letzten: prüft die CBC-Kette im ersten Schritt.
        #expect(hex(try NetMDCrypto.retailMAC(key: EKBOpenSource().rootKey, Array(0..<32))) == "32e6094f1f75b687")
    }

    @Test func packetKeyAndStream() throws {
        let track = MDTrack(title: "", format: .pcm, data: CryptoVectors.data, chunkSize: 0x400)
        #expect(track.totalSize == 6144)
        #expect(track.frameCount == 3)

        var packets = try track.packets(rawKey: CryptoVectors.rawKey)
        #expect(packets.key == CryptoVectors.packetKey)
        #expect(packets.header == [0, 0, 0, 0, 0x00, 0x00, 0x18, 0x00] + CryptoVectors.packetKey + [UInt8](repeating: 0, count: 8))

        var sizes: [Int] = []
        var stream: [UInt8] = []
        while let packet = try packets.next() {
            sizes.append(packet.count)
            stream += packet
        }
        // Erstes Paket 24 Bytes kürzer (Platz für den Kopf), wie in encrypt-generator.ts.
        #expect(sizes == [1000, 1024, 1024, 1024, 1024, 1024, 24])
        #expect(hex(Array(stream.prefix(16))) == CryptoVectors.streamHead)
        #expect(hex(Array(stream.suffix(16))) == CryptoVectors.streamTail)
        #expect(SHA256.hash(data: stream).map { String(format: "%02x", $0) }.joined() == CryptoVectors.streamSHA256)
    }

    /// Die Paketgröße verteilt den Datenstrom nur anders auf Transfers; die Bytes bleiben gleich.
    @Test(arguments: [0x400, 0x4000, 0x100000])
    func chunkSizeDoesNotChangeStream(chunkSize: Int) throws {
        var packets = try MDTrack(title: "", format: .pcm, data: CryptoVectors.data, chunkSize: chunkSize)
            .packets(rawKey: CryptoVectors.rawKey)
        var stream: [UInt8] = []
        while let packet = try packets.next() { stream += packet }
        #expect(SHA256.hash(data: stream).map { String(format: "%02x", $0) }.joined() == CryptoVectors.streamSHA256)
    }

    @Test func formats() {
        #expect(Wireformat.pcm.frameSize == 2048)
        #expect(Wireformat.lp2.frameSize == 192)
        #expect(Wireformat.l105kbps.frameSize == 152)
        #expect(Wireformat.lp4.frameSize == 96)
        #expect(Wireformat.pcm.discFormat == .spStereo)
        #expect(Wireformat.l105kbps.discFormat == .lp2)
        // 1 Sekunde PCM: 176 400 Bytes, aufgefüllt auf 87 Frames.
        let second = MDTrack(title: "", format: .pcm, data: Data(count: 176_400))
        #expect(second.frameCount == 87)
        #expect(second.totalSize == 87 * 2048)
    }

    @Test func ekbSelection() {
        let deck = ekb(forLeafID: [UInt8](repeating: 0xff, count: 8), vendorID: 0x054c, productID: 0x0081)
        #expect(deck.ekbID == 0x1337_1337)
        let normal = ekb(forLeafID: [UInt8](repeating: 0xff, count: 8), vendorID: 0x054c, productID: 0x0086)
        #expect(normal.ekbID == 0x2642_2642)
        #expect(EKBOpenSource().chain.count == 2)
    }
}
