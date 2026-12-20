// Port von query-utils.test.ts aus netmd-js (GPL-2.0).

import Testing
@testable import NetMDKit

@Suite("formatQuery")
struct FormatQueryTests {
    @Test func constant() throws {
        #expect(try formatQuery("00 00 00 01") == [0x00, 0x00, 0x00, 0x01])
    }

    @Test func lengthPrefixedString() throws {
        #expect(try formatQuery("00 00 00 %x", .bytes(Array("ciao".utf8)))
            == [0x00, 0x00, 0x00, 0x00, 0x04, 0x63, 0x69, 0x61, 0x6f])
    }

    @Test func rawBytes() throws {
        #expect(try formatQuery("00 00 00 %*", .bytes([0xff, 0x00])) == [0x00, 0x00, 0x00, 0xff, 0x00])
    }

    @Test func rawString() throws {
        #expect(try formatQuery("00 00 00 %*", .bytes(Array("abc".utf8))) == [0x00, 0x00, 0x00, 0x61, 0x62, 0x63])
    }

    @Test func nullTerminatedString() throws {
        #expect(try formatQuery("00 00 00 %s", .bytes(Array("ciao".utf8)))
            == [0x00, 0x00, 0x00, 0x00, 0x05, 0x63, 0x69, 0x61, 0x6f, 0x00])
    }

    @Test func byte() throws {
        #expect(try formatQuery("00 00 00 %b", 0xff) == [0x00, 0x00, 0x00, 0xff])
    }

    @Test func word() throws {
        #expect(try formatQuery("00 00 00 %w", 0xff01) == [0x00, 0x00, 0x00, 0xff, 0x01])
    }

    @Test func doubleWord() throws {
        #expect(try formatQuery("00 00 00 %d", 0xff01_9922) == [0x00, 0x00, 0x00, 0xff, 0x01, 0x99, 0x22])
    }

    @Test func doubleWordLittleEndian() throws {
        #expect(try formatQuery("00 00 00 %<d", 0xff01_9922) == [0x00, 0x00, 0x00, 0x22, 0x99, 0x01, 0xff])
    }

    @Test func quadWord() throws {
        #expect(try formatQuery("00 00 00 %q", 0xff01_9922_2299_01ff)
            == [0x00, 0x00, 0x00, 0xff, 0x01, 0x99, 0x22, 0x22, 0x99, 0x01, 0xff])
    }

    @Test func oneByteBCD() throws {
        #expect(try formatQuery("00 00 00 %B", 24) == [0x00, 0x00, 0x00, 0x24])
    }

    @Test func twoByteBCD() throws {
        #expect(try formatQuery("00 00 00 %W", 24) == [0x00, 0x00, 0x00, 0x00, 0x24])
    }

    @Test func missingArgumentThrows() {
        #expect(throws: QueryError.self) { try formatQuery("00 %b") }
    }
}

@Suite("scanQuery")
struct ScanQueryTests {
    @Test func constant() throws {
        #expect(try scanQuery([0x00, 0x00, 0x00, 0x01], "00 00 00 01").isEmpty)
    }

    @Test func wildcard() throws {
        #expect(try scanQuery([0x00, 0x00, 0x00, 0x01], "00 00 %? 01").isEmpty)
    }

    /// Wie in netmd-js: Ein fehlendes %?-Byte am Ende ist kein Fehler (kommt beim MZ-N707 vor).
    @Test func wildcardMayBeMissingAtEnd() throws {
        #expect(try scanQuery([0x00, 0x01, 0x00, 0x02, 0xaa, 0xbb], "00 01 %x %?") == [.bytes([0xaa, 0xbb])])
    }

    @Test func remaining() throws {
        #expect(try scanQuery([0x00, 0x00, 0x00, 0x01], "00 00 %*") == [.bytes([0x00, 0x01])])
    }

    @Test func lengthPrefixedString() throws {
        let result = try scanQuery([0x00, 0x00, 0x00, 0x04, 0x63, 0x69, 0x61, 0x6f], "00 00 %x")
        #expect(result == [.bytes(Array("ciao".utf8))])
    }

    @Test func nullTerminatedString() throws {
        let result = try scanQuery([0x00, 0x00, 0x00, 0x05, 0x63, 0x69, 0x61, 0x6f, 0x00], "00 00 %s")
        #expect(result == [.bytes(Array("ciao\0".utf8))])
    }

    @Test func byte() throws {
        #expect(try scanQuery([0x00, 0x00, 0xff], "00 00 %b") == [.integer(0xff)])
    }

    @Test func word() throws {
        #expect(try scanQuery([0x00, 0x00, 0xff, 0x01], "00 00 %w") == [.integer(0xff01)])
    }

    @Test func doubleWord() throws {
        #expect(try scanQuery([0x00, 0x00, 0xff, 0x01, 0xaa, 0x10], "00 00 %d") == [.integer(0xff01_aa10)])
    }

    @Test func quadWord() throws {
        let input: [UInt8] = [0x00, 0x00, 0xff, 0x01, 0xaa, 0x10, 0x10, 0xaa, 0x01, 0xff]
        #expect(try scanQuery(input, "00 00 %q") == [.integer(0xff01_aa10_10aa_01ff)])
    }

    @Test func bcd() throws {
        #expect(try scanQuery([0x12, 0x34, 0x56], "%W %B") == [.integer(1234), .integer(56)])
    }

    @Test func mismatchThrows() {
        #expect(throws: QueryError.self) { try scanQuery([0x00, 0x02], "00 01") }
    }

    @Test func remainingBytesThrow() {
        #expect(throws: QueryError.self) { try scanQuery([0x00, 0x01, 0x02], "00 01") }
    }

    @Test func tooShortThrows() {
        #expect(throws: QueryError.self) { try scanQuery([0x00], "00 01") }
    }
}

@Suite("BCD")
struct BCDTests {
    @Test func oneByte() throws {
        #expect(bcdToInt(try intToBCD(99)) == 99)
    }

    @Test func twoBytes() throws {
        #expect(bcdToInt(try intToBCD(9999, length: 2)) == 9999)
    }

    @Test func threeBytes() throws {
        #expect(bcdToInt(try intToBCD(999_999, length: 3)) == 999_999)
    }

    @Test func overflowThrows() {
        #expect(throws: QueryError.self) { try intToBCD(100) }
    }
}
