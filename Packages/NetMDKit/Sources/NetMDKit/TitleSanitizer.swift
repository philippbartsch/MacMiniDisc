// Port der Titel-Bereinigung aus utils.ts (netmd-js, GPL-2.0): sanitizeHalfWidthTitle,
// sanitizeFullWidthTitle, aggressiveSanitizeTitle, getHalfWidthTitleLength und encodeToSJIS.
//
// Eine MiniDisc speichert Titel halbbreit (ASCII und Halbbreit-Katakana, ein Byte pro Zeichen)
// und optional vollbreit (Shift-JIS, zwei Bytes pro Zeichen). Bevor ein Titel geschrieben wird,
// bringt die Bereinigung ihn in diese Form. Passt die Byte-Länge danach nicht, könnte die Disc
// beschädigt werden; dann bleibt wie im Original nur reines ASCII übrig.
//
// Abweichungen vom Original, jeweils mit gleichem Ergebnis für übliche Titel:
// - Zeichen werden als Unicode-Skalare verarbeitet, nicht als UTF-16-Einheiten. Zeichen
//   außerhalb der BMP (z. B. Emoji) fallen dadurch weg, statt zu zwei Leerzeichen zu werden.
// - `removeDiacritics` (npm-Paket „diacritics“) wird mit der ICU-Umschrift „Latin-ASCII“
//   nachgebildet. Die ersetzt auch typografische Zeichen („–“ → „-“, „€“ → „EUR“).
// - Im ASCII-Rückfall wird vorher NFKC angewandt, damit vollbreite Buchstaben und Ziffern
//   als ASCII erhalten bleiben statt zu verschwinden.

import Foundation

public enum TitleSanitizer {
    private static func table(_ pairs: [(String, String)]) -> [String: String] {
        Dictionary(pairs, uniquingKeysWith: { _, last in last })
    }

    static let halfWidthMap = table(TitleTables.halfWidth)
    static let jpMap = table(TitleTables.fullWidthJP)
    static let ruMap = table(TitleTables.fullWidthRU)
    static let deMap = table(TitleTables.fullWidthDE)
    static let multiByteMap = Dictionary(TitleTables.multiByteChars, uniquingKeysWith: { _, last in last })
    static let allowedHalfWidthKana = Set(TitleTables.halfWidth.map(\.1))
    static let dakutenPossible = Set(TitleTables.dakutenPossible.unicodeScalars)
    static let handakutenPossible = Set(TitleTables.handakutenPossible.unicodeScalars)

    /// Zerlegt einen Text in einzelne Zeichen (Unicode-Skalare) als Strings.
    static func units(_ text: String) -> [String] {
        text.unicodeScalars.map { String($0) }
    }

    /// Entspricht `removeDiacritics`: „é“ → „e“, „Æ“ → „AE“.
    static func removeDiacritics(_ text: String) -> String {
        text.applyingTransform(StringTransform("Latin-ASCII"), reverse: false) ?? text
    }

    /// Entspricht `getHalfWidthTitleLength`: Bytes eines halbbreiten Titels, wobei Kana mit
    /// (Han-)Dakuten als zwei Zeichen zählen.
    public static func halfWidthLength(_ title: String) -> Int {
        title.utf16.count + units(title).reduce(0) { $0 + (multiByteMap[$1] ?? 0) }
    }

    /// Entspricht `aggressiveSanitizeTitle`: nur ASCII.
    public static func aggressive(_ title: String) -> String {
        let ascii = removeDiacritics(title.precomposedStringWithCompatibilityMapping)
            .decomposedStringWithCanonicalMapping
        return String(String.UnicodeScalarView(ascii.unicodeScalars.filter { $0.value <= 0x7f }))
    }

    /// Entspricht `sanitizeFullWidthTitle`.
    ///
    /// - Parameter justRemap: Nur halbbreite Zeichen auf vollbreite abbilden und Kyrillisch und
    ///   deutsche Umlaute umschreiben, ohne Längenprüfung (Vorstufe von `halfWidth`).
    public static func fullWidth(_ title: String, justRemap: Bool = false) -> String {
        let newTitle = units(title)
            .map { jpMap[$0] ?? $0 }
            .map { ruMap[$0] ?? $0 }
            .map { deMap[$0] ?? $0 }
            .joined()
        if justRemap { return newTitle }

        // Jedes Zeichen eines vollbreiten Titels belegt zwei Bytes.
        let encoded = NetMDText.encodeSJIS(newTitle)
        if encoded.count != title.utf16.count * 2 { return aggressive(title) }
        return NetMDText.decodeSJIS(encoded)
    }

    /// Entspricht `sanitizeHalfWidthTitle`.
    public static func halfWidth(_ title: String) -> String {
        enum CharType { case normal, dakuten, handakuten }

        // Kana mit nachgestelltem (Han-)Dakuten zu einem Zeichen zusammenfassen. Funktioniert nur
        // für vollbreite Kana; die werden danach ohnehin halbbreit.
        var dakutenFix: [Unicode.Scalar] = []
        var type = CharType.normal
        for char in fullWidth(title, justRemap: true).unicodeScalars.reversed() {
            if type == .dakuten, dakutenPossible.contains(char), let next = Unicode.Scalar(char.value + 1) {
                dakutenFix.append(next)
                type = .normal
                continue
            }
            if type != .normal, handakutenPossible.contains(char), let next = Unicode.Scalar(char.value + 2) {
                dakutenFix.append(next)
                type = .normal
                continue
            }
            switch char.value {
            case 0x309B, 0x3099, 0xFF9E:
                type = .dakuten
            case 0x309C, 0x309A, 0xFF9F:
                type = .handakuten
            default:
                type = .normal
                dakutenFix.append(char)
            }
        }
        let fixedTitle = String(String.UnicodeScalarView(dakutenFix.reversed()))

        func check(_ unit: String) -> String? {
            if let mapped = halfWidthMap[unit], !mapped.isEmpty { return mapped }
            if let first = unit.utf16.first, first < 0x7f { return unit }
            if allowedHalfWidthKana.contains(unit) { return unit }
            return nil
        }

        let newTitle = units(fixedTitle)
            .map { check($0) ?? check(removeDiacritics($0)) ?? " " }
            .joined()

        // Stimmt die Byte-Länge nicht mit der erwarteten überein, könnte die Disc beschädigt
        // werden. Dann nur ASCII.
        if NetMDText.encodeSJIS(newTitle).count != halfWidthLength(fixedTitle) {
            return aggressive(fixedTitle)
        }
        return newTitle
    }
}

extension NetMDText {
    /// Entspricht `encodeToSJIS` (jconv): ASCII und Halbbreit-Katakana mit einem Byte, alles
    /// andere mit zwei. Zeichen ohne Shift-JIS-Entsprechung werden wie bei jconv zu „・“.
    public static func encodeSJIS(_ text: String) -> [UInt8] {
        var bytes: [UInt8] = []
        bytes.reserveCapacity(text.utf16.count * 2)
        for unit in text.utf16 {
            if unit < 0x80 {
                bytes.append(UInt8(unit))
            } else if (0xFF61...0xFF9F).contains(unit) {
                bytes.append(UInt8(unit - 0xFEC0))
            } else if let scalar = Unicode.Scalar(unit),
                      let encoded = String(scalar).data(using: .shiftJIS), encoded.count == 2 {
                bytes.append(contentsOf: encoded)
            } else {
                bytes.append(contentsOf: [0x81, 0x45]) // „・“
            }
        }
        return bytes
    }
}
