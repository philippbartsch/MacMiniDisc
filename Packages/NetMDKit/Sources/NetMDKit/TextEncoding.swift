// Port von Teilen aus utils.ts (netmd-js, GPL-2.0): Zeichenkodierung der Titel und Zeitformate.
//
// MiniDisc-Titel liegen in zwei Fassungen auf der Disc:
// - halbbreit: ASCII und Halbbreit-Katakana (JIS X 0201), ein Byte pro Zeichen
// - vollbreit: Shift-JIS mit zwei Bytes pro Zeichen (z. B. „０；Titel／／“)
// netmd-js dekodiert beide mit jconv als Shift-JIS (CP932). Foundation bietet dasselbe als
// `String.Encoding.shiftJIS` (kCFStringEncodingDOSJapanese).

import Foundation

public enum NetMDText {
    /// Entspricht `decodeFromSJIS`. Bricht wie jconv nie ab: Ungültige oder abgeschnittene
    /// Bytes werden zu U+FFFD.
    public static func decodeSJIS(_ bytes: [UInt8]) -> String {
        if let string = String(bytes: bytes, encoding: .shiftJIS) {
            return string
        }

        // Rückfall Zeichen für Zeichen, damit ein kaputtes Byte nicht den ganzen Titel kostet.
        var result = ""
        var index = 0
        while index < bytes.count {
            let byte = bytes[index]
            if isLeadByte(byte), index + 1 < bytes.count,
               let pair = String(bytes: bytes[index...index + 1], encoding: .shiftJIS) {
                result += pair
                index += 2
                continue
            }
            result += String(bytes: [byte], encoding: .shiftJIS) ?? "\u{FFFD}"
            index += 1
        }
        return result
    }

    /// Erstes Byte eines Zwei-Byte-Zeichens in Shift-JIS.
    static func isLeadByte(_ byte: UInt8) -> Bool {
        (0x81...0x9f).contains(byte) || (0xe0...0xfc).contains(byte)
    }

    /// Entspricht `halfWidthToFullWidthRange`: wandelt einen Gruppenbereich wie „1-3“ in
    /// seine vollbreite Schreibweise „１－３“. Andere Zeichen fallen weg, wie im Original.
    public static func halfWidthToFullWidthRange(_ range: String) -> String {
        let mapping: [Character: Character] = [
            "0": "０", "1": "１", "2": "２", "3": "３", "4": "４",
            "5": "５", "6": "６", "7": "７", "8": "８", "9": "９",
            "-": "－", "/": "／", ";": "；",
        ]
        return String(range.compactMap { mapping[$0] })
    }
}

// MARK: - Zeit

/// Frames pro Sekunde auf einer MiniDisc.
public let framesPerSecond = 512

extension DiscTime {
    /// Umkehrung von `totalFrames`.
    public init(frames value: Int) {
        let frames = value % framesPerSecond
        let totalSeconds = value / framesPerSecond
        self.init(
            hours: totalSeconds / 3600,
            minutes: (totalSeconds / 60) % 60,
            seconds: totalSeconds % 60,
            frames: frames
        )
    }
}

/// Entspricht `formatTimeFromFrames`: „hh:mm:ss+fff“ bzw. „hh:mm:ss“.
public func formatTimeFromFrames(_ value: Int, frames: Bool = true) -> String {
    let time = DiscTime(frames: value)
    let base = String(format: "%02d:%02d:%02d", time.hours, time.minutes, time.seconds)
    return frames ? base + String(format: "+%03d", time.frames) : base
}
