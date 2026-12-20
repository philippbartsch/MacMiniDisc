import Testing
@testable import NetMDKit

@Suite("Zeichenkodierung")
struct TextEncodingTests {
    @Test func ascii() {
        #expect(NetMDText.decodeSJIS(Array("Mix Tape 1".utf8)) == "Mix Tape 1")
    }

    @Test func backslashAndTildeStayASCII() {
        // CP932 wie jconv: 0x5c und 0x7e sind \ und ~, nicht ¥ und ‾.
        #expect(NetMDText.decodeSJIS([0x5c, 0x7e]) == "\\~")
    }

    @Test func halfWidthKatakana() {
        #expect(NetMDText.decodeSJIS([0xb1, 0xb2, 0xb3]) == "ｱｲｳ")
    }

    @Test func fullWidth() {
        // „０；あ／／“
        let bytes: [UInt8] = [0x82, 0x4f, 0x81, 0x47, 0x82, 0xa0, 0x81, 0x5e, 0x81, 0x5e]
        #expect(NetMDText.decodeSJIS(bytes) == "０；あ／／")
    }

    @Test func empty() {
        #expect(NetMDText.decodeSJIS([]) == "")
    }

    @Test func invalidBytesDoNotLoseTheRest() {
        // 0x80 ist kein gültiges Zeichen, 0x82 am Ende ist ein abgeschnittenes Zwei-Byte-Zeichen.
        #expect(NetMDText.decodeSJIS([0x41, 0x80, 0x42, 0x82]) == "A\u{FFFD}B\u{FFFD}")
    }

    @Test func fullWidthRange() {
        #expect(NetMDText.halfWidthToFullWidthRange("1-3") == "１－３")
        #expect(NetMDText.halfWidthToFullWidthRange("12") == "１２")
        #expect(NetMDText.halfWidthToFullWidthRange("0;//") == "０；／／")
        #expect(NetMDText.halfWidthToFullWidthRange("a1") == "１") // unbekannte Zeichen fallen weg
    }
}

@Suite("Zeit")
struct TimeTests {
    @Test func roundTrip() {
        let time = DiscTime(hours: 1, minutes: 20, seconds: 59, frames: 8)
        #expect(DiscTime(frames: time.totalFrames) == time)
    }

    @Test func format() {
        #expect(formatTimeFromFrames(0) == "00:00:00+000")
        #expect(formatTimeFromFrames((7 * 60 + 30) * 512 + 71) == "00:07:30+071")
        #expect(formatTimeFromFrames((3600 + 20 * 60 + 59) * 512, frames: false) == "01:20:59")
    }
}
