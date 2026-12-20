// Port von netmd-ekb.ts (netmd-js, GPL-2.0): Enabling Key Blocks für die gesicherte Sitzung.

import Foundation

/// Ein Enabling Key Block: Schlüsselkette, Tiefe und Signatur, die dem Gerät geschickt werden,
/// und der Root-Key, aus dem zusammen mit den Nonces der Sitzungsschlüssel entsteht.
public protocol EKB: Sendable {
    static func matches(leafID: [UInt8], vendorID: UInt16, productID: UInt16) -> Bool
    var rootKey: [UInt8] { get }
    var ekbID: UInt32 { get }
    var chain: [[UInt8]] { get }
    var depth: Int { get }
    var signature: [UInt8] { get }
}

/// Der frei verfügbare EKB aus netmd-js, passt zu allen Geräten.
public struct EKBOpenSource: EKB {
    public init() {}
    public static func matches(leafID: [UInt8], vendorID: UInt16, productID: UInt16) -> Bool { true }

    public let rootKey: [UInt8] = [
        0x12, 0x34, 0x56, 0x78, 0x9a, 0xbc, 0xde, 0xf0,
        0x0f, 0xed, 0xcb, 0xa9, 0x87, 0x65, 0x43, 0x21,
    ]
    public let ekbID: UInt32 = 0x2642_2642
    public let chain: [[UInt8]] = [
        [0x25, 0x45, 0x06, 0x4d, 0xea, 0xca, 0x14, 0xf9, 0x96, 0xbd, 0xc8, 0xa4, 0x06, 0xc2, 0x2b, 0x81],
        [0xfb, 0x60, 0xbd, 0xdd, 0x0d, 0xbc, 0xab, 0x84, 0x8a, 0x00, 0x5e, 0x03, 0x19, 0x4d, 0x3e, 0xda],
    ]
    public let depth = 9
    public let signature: [UInt8] = [
        0x8f, 0x2b, 0xc3, 0x52, 0xe8, 0x6c, 0x5e, 0xd3, 0x06, 0xdc, 0xae, 0x18,
        0xd2, 0xf3, 0x8c, 0x7f, 0x89, 0xb5, 0xe1, 0x85, 0x55, 0xa1, 0x05, 0xea,
    ]
}

/// EKB für Sony-Decks (JB980, JE780, NT1) mit beschädigtem Schlüsselspeicher (Leaf-ID nur 0xFF).
/// In netmd-js von Sir68k erzeugt.
public struct CorruptedDeckEKB: EKB {
    public init() {}
    public static func matches(leafID: [UInt8], vendorID: UInt16, productID: UInt16) -> Bool {
        leafID.allSatisfy { $0 == 0xff } && vendorID == 0x054c && productID == 0x0081
    }

    /// „WMDPWMDPMiniDisc“
    public let rootKey: [UInt8] = [
        0x57, 0x4d, 0x44, 0x50, 0x57, 0x4d, 0x44, 0x50,
        0x4d, 0x69, 0x6e, 0x69, 0x44, 0x69, 0x73, 0x63,
    ]
    public let ekbID: UInt32 = 0x1337_1337
    public let chain: [[UInt8]] = [
        [0xb1, 0xd4, 0xaf, 0xfa, 0x80, 0xa0, 0xc9, 0x03, 0xc2, 0x58, 0x4b, 0x1b, 0x44, 0xaf, 0xc4, 0xa6],
    ]
    public let depth = 9
    public let signature: [UInt8] = [
        0x6c, 0x2b, 0xc2, 0x8c, 0x45, 0x2b, 0x54, 0xf1, 0xc3, 0x59, 0x72, 0x3b,
        0xe3, 0x19, 0x1f, 0x55, 0x17, 0x25, 0x64, 0x0e, 0x65, 0x8c, 0x81, 0x0b,
    ]
}

/// Entspricht `getEKBForDevice`: der erste passende EKB in der Reihenfolge von netmd-js.
public func ekb(forLeafID leafID: [UInt8], vendorID: UInt16, productID: UInt16) -> any EKB {
    if CorruptedDeckEKB.matches(leafID: leafID, vendorID: vendorID, productID: productID) {
        return CorruptedDeckEKB()
    }
    return EKBOpenSource()
}
