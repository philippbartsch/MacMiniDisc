// DES und 3DES für die gesicherte Übertragung. netmd-js nutzt dafür crypto-js; hier übernimmt
// CommonCrypto (CCCrypt) dieselben Operationen. Alle Funktionen arbeiten ohne Padding: Die
// Eingaben sind immer ganze 8-Byte-Blöcke. Wo netmd-js mit Pkcs7-Padding verschlüsselt und das
// Ergebnis danach kürzt, ist das Ergebnis dasselbe wie hier ohne Padding.

import CommonCrypto
import Foundation

public enum NetMDCryptoError: Error, Equatable {
    case invalidLength(String)
    case cryptor(Int32)
}

enum NetMDCrypto {
    static let blockSize = 8

    // MARK: - DES

    static func desEncryptECB(key: [UInt8], _ data: [UInt8]) throws -> [UInt8] {
        try crypt(kCCEncrypt, algorithm: kCCAlgorithmDES, key: key, iv: nil, data)
    }

    static func desDecryptECB(key: [UInt8], _ data: [UInt8]) throws -> [UInt8] {
        try crypt(kCCDecrypt, algorithm: kCCAlgorithmDES, key: key, iv: nil, data)
    }

    static func desEncryptCBC(key: [UInt8], iv: [UInt8], _ data: [UInt8]) throws -> [UInt8] {
        try crypt(kCCEncrypt, algorithm: kCCAlgorithmDES, key: key, iv: iv, data)
    }

    static func desDecryptCBC(key: [UInt8], iv: [UInt8], _ data: [UInt8]) throws -> [UInt8] {
        try crypt(kCCDecrypt, algorithm: kCCAlgorithmDES, key: key, iv: iv, data)
    }

    // MARK: - 3DES

    /// 3DES (EDE) im CBC-Modus. Ein 16-Byte-Schlüssel K1|K2 wird wie bei crypto-js als
    /// K1|K2|K1 verwendet.
    static func tripleDESEncryptCBC(key: [UInt8], iv: [UInt8], _ data: [UInt8]) throws -> [UInt8] {
        let fullKey: [UInt8]
        switch key.count {
        case 8: fullKey = key + key + key
        case 16: fullKey = key + Array(key[0..<8])
        case 24: fullKey = key
        default: throw NetMDCryptoError.invalidLength("3DES-Schlüssel mit \(key.count) Bytes")
        }
        return try crypt(kCCEncrypt, algorithm: kCCAlgorithm3DES, key: fullKey, iv: iv, data)
    }

    // MARK: - Retail-MAC

    /// Entspricht `retailmac` in netmd-interface.ts: alle Blöcke bis auf den letzten mit DES-CBC
    /// (erste Schlüsselhälfte), den letzten mit 3DES-CBC (ganzer Schlüssel). Liefert 8 Bytes.
    static func retailMAC(key: [UInt8], _ value: [UInt8], iv: [UInt8] = [UInt8](repeating: 0, count: 8)) throws -> [UInt8] {
        guard key.count == 16 else { throw NetMDCryptoError.invalidLength("MAC-Schlüssel mit \(key.count) Bytes") }
        guard value.count >= 8, value.count % 8 == 0 else {
            throw NetMDCryptoError.invalidLength("MAC-Eingabe mit \(value.count) Bytes")
        }
        let beginning = Array(value[0..<(value.count - 8)])
        let end = Array(value[(value.count - 8)...])
        var chainIV = iv
        if !beginning.isEmpty {
            let step1 = try desEncryptCBC(key: Array(key[0..<8]), iv: iv, beginning)
            chainIV = Array(step1.suffix(8))
        }
        return Array(try tripleDESEncryptCBC(key: key, iv: chainIV, end).prefix(8))
    }

    // MARK: - CCCrypt

    private static func crypt(
        _ operation: Int, algorithm: Int, key: [UInt8], iv: [UInt8]?, _ data: [UInt8]
    ) throws -> [UInt8] {
        guard data.count % blockSize == 0 else {
            throw NetMDCryptoError.invalidLength("Daten mit \(data.count) Bytes sind kein Vielfaches von 8")
        }
        if let iv, iv.count != blockSize {
            throw NetMDCryptoError.invalidLength("IV mit \(iv.count) Bytes")
        }
        let expectedKey = algorithm == kCCAlgorithmDES ? kCCKeySizeDES : kCCKeySize3DES
        guard key.count == expectedKey else {
            throw NetMDCryptoError.invalidLength("Schlüssel mit \(key.count) Bytes")
        }
        if data.isEmpty { return [] }

        var output = [UInt8](repeating: 0, count: data.count)
        var moved = 0
        let options = iv == nil ? CCOptions(kCCOptionECBMode) : CCOptions(0)
        let status = key.withUnsafeBytes { keyBytes in
            data.withUnsafeBytes { dataBytes in
                output.withUnsafeMutableBytes { outBytes in
                    (iv ?? []).withUnsafeBytes { ivBytes in
                        CCCrypt(
                            CCOperation(operation), CCAlgorithm(algorithm), options,
                            keyBytes.baseAddress, key.count,
                            iv == nil ? nil : ivBytes.baseAddress,
                            dataBytes.baseAddress, data.count,
                            outBytes.baseAddress, outBytes.count,
                            &moved
                        )
                    }
                }
            }
        }
        guard status == kCCSuccess, moved == data.count else { throw NetMDCryptoError.cryptor(status) }
        return output
    }
}

/// Verschlüsselt einen Datenstrom in Stücken mit DES-CBC. Der IV läuft über die Stücke weiter,
/// wie in `getAsyncPacketIterator` (encrypt-generator.ts).
struct DESCBCStream {
    let key: [UInt8]
    private(set) var iv: [UInt8]

    init(key: [UInt8], iv: [UInt8] = [UInt8](repeating: 0, count: 8)) {
        self.key = key
        self.iv = iv
    }

    mutating func encrypt(_ chunk: [UInt8]) throws -> [UInt8] {
        let encrypted = try NetMDCrypto.desEncryptCBC(key: key, iv: iv, chunk)
        if encrypted.count >= 8 { iv = Array(encrypted.suffix(8)) }
        return encrypted
    }
}
