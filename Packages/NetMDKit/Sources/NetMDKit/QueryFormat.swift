// Port von query-utils.ts aus netmd-js (GPL-2.0).
//
// NetMD-Befehle und -Antworten werden über kleine Format-Strings beschrieben:
//
//   Hex-Paare        feste Bytes, Leerzeichen werden ignoriert
//   %b %w %d %q      Ganzzahl mit 1, 2, 4, 8 Bytes (Big Endian; %<d = Little Endian)
//   %s               Bytes mit 2 Byte Länge davor und 0-Terminator (Länge zählt den Terminator mit)
//   %x               Bytes mit 2 Byte Länge davor
//   %z               Bytes mit 1 Byte Länge davor
//   %*               rohe Bytes (beim Lesen: der ganze Rest)
//   %#               (nur Lesen) der ganze Rest
//   %B %W            BCD-kodierte Zahl mit 1 oder 2 Bytes
//   %?               (nur Lesen) ein beliebiges Byte überspringen

import Foundation

/// Ein Argument für `formatQuery`.
public enum QueryArgument: Sendable, Equatable, ExpressibleByIntegerLiteral {
    case integer(UInt64)
    case bytes([UInt8])

    public init(integerLiteral value: UInt64) {
        self = .integer(value)
    }

    public static func int<T: BinaryInteger>(_ value: T) -> QueryArgument {
        .integer(UInt64(truncatingIfNeeded: value))
    }
}

/// Ein Wert, den `scanQuery` aus einer Antwort liest.
public enum QueryValue: Sendable, Equatable {
    case integer(UInt64)
    case bytes([UInt8])

    public var integerValue: UInt64? {
        if case .integer(let value) = self { return value }
        return nil
    }

    public var bytesValue: [UInt8]? {
        if case .bytes(let value) = self { return value }
        return nil
    }
}

public enum QueryError: Error, Equatable, CustomStringConvertible {
    case missingArgument(format: String)
    case wrongArgumentType(Character, format: String)
    case unrecognizedFormatCharacter(Character, format: String)
    case invalidHex(String, format: String)
    case mismatch(position: Int, expected: UInt8, actual: UInt8, format: String)
    case unexpectedEndOfInput(format: String)
    case bytesRemaining(Int, format: String)
    case bcdOverflow(value: UInt64, length: Int)
    case unexpectedValueType(index: Int)

    public var description: String {
        switch self {
        case .missingArgument(let format):
            return "Zu wenige Argumente für Format \(format)"
        case .wrongArgumentType(let char, let format):
            return "Falscher Argumenttyp für %\(char) in \(format)"
        case .unrecognizedFormatCharacter(let char, let format):
            return "Unbekanntes Formatzeichen %\(char) in \(format)"
        case .invalidHex(let pair, let format):
            return "Ungültiges Hex-Paar \(pair) in \(format)"
        case .mismatch(let position, let expected, let actual, let format):
            let expectedHex = String(expected, radix: 16)
            let actualHex = String(actual, radix: 16)
            return "Antwort passt nicht zum Format an Position \(position): erwartet \(expectedHex), erhalten \(actualHex) (\(format))"
        case .unexpectedEndOfInput(let format):
            return "Antwort zu kurz für Format \(format)"
        case .bytesRemaining(let count, let format):
            return "\(count) Bytes in der Antwort nicht gelesen (\(format))"
        case .bcdOverflow(let value, let length):
            return "\(value) passt nicht in \(length) BCD-Bytes"
        case .unexpectedValueType(let index):
            return "Unerwarteter Werttyp an Stelle \(index)"
        }
    }
}

private func integerWidth(_ char: Character) -> Int? {
    switch char {
    case "b": return 1
    case "w": return 2
    case "d": return 4
    case "q": return 8
    default: return nil
    }
}

private func hexByte(_ high: Character, _ low: Character, format: String) throws -> UInt8 {
    guard let value = UInt8(String([high, low]), radix: 16) else {
        throw QueryError.invalidHex(String([high, low]), format: format)
    }
    return value
}

/// Baut einen Befehl aus einem Format-String und Argumenten.
public func formatQuery(_ format: String, _ args: QueryArgument...) throws -> [UInt8] {
    try formatQuery(format, arguments: args)
}

public func formatQuery(_ format: String, arguments args: [QueryArgument]) throws -> [UInt8] {
    var result: [UInt8] = []
    var half: Character?
    var littleEndian: Bool?
    var escaped = false
    var argIndex = 0

    func nextArgument() throws -> QueryArgument {
        guard argIndex < args.count else { throw QueryError.missingArgument(format: format) }
        defer { argIndex += 1 }
        return args[argIndex]
    }

    for char in format {
        if escaped {
            if littleEndian == nil, char == "<" || char == ">" {
                littleEndian = (char == "<")
                continue
            }
            escaped = false
            let value = try nextArgument()

            if let width = integerWidth(char) {
                guard case .integer(let number) = value else {
                    throw QueryError.wrongArgumentType(char, format: format)
                }
                for byte in stride(from: width - 1, through: 0, by: -1) {
                    let shiftIndex = littleEndian == true ? width - 1 - byte : byte
                    result.append(UInt8(truncatingIfNeeded: number >> UInt64(shiftIndex * 8)))
                }
                littleEndian = nil
            } else if char == "x" || char == "s" || char == "z" {
                guard case .bytes(let bytes) = value else {
                    throw QueryError.wrongArgumentType(char, format: format)
                }
                var length = bytes.count
                if char == "s" { length += 1 }
                if char != "z" { result.append(UInt8((length >> 8) & 0xff)) }
                result.append(UInt8(length & 0xff))
                result.append(contentsOf: bytes)
                if char == "s" { result.append(0) }
            } else if char == "*" {
                guard case .bytes(let bytes) = value else {
                    throw QueryError.wrongArgumentType(char, format: format)
                }
                result.append(contentsOf: bytes)
            } else if char == "B" || char == "W" {
                guard case .integer(let number) = value else {
                    throw QueryError.wrongArgumentType(char, format: format)
                }
                let length = char == "W" ? 2 : 1
                let converted = try intToBCD(number, length: length)
                if char == "W" { result.append(UInt8((converted >> 8) & 0xff)) }
                result.append(UInt8(converted & 0xff))
            } else {
                throw QueryError.unrecognizedFormatCharacter(char, format: format)
            }
            continue
        }

        if char == "%" {
            precondition(half == nil, "Format-String \(format): % mitten in einem Hex-Paar")
            escaped = true
            continue
        }
        if char == " " { continue }

        if let high = half {
            result.append(try hexByte(high, char, format: format))
            half = nil
        } else {
            half = char
        }
    }
    return result
}

/// Liest eine Antwort anhand eines Format-Strings. Feste Bytes werden geprüft.
public func scanQuery(_ input: [UInt8], _ format: String) throws -> [QueryValue] {
    var result: [QueryValue] = []
    var position = 0
    var half: Character?
    var littleEndian: Bool?
    var escaped = false

    func take() throws -> UInt8 {
        guard position < input.count else { throw QueryError.unexpectedEndOfInput(format: format) }
        defer { position += 1 }
        return input[position]
    }

    func takeAll() -> [UInt8] {
        let rest = Array(input[position...])
        position = input.count
        return rest
    }

    for char in format {
        if escaped {
            if littleEndian == nil, char == "<" || char == ">" {
                littleEndian = (char == "<")
                continue
            }
            escaped = false

            if char == "?" {
                // Wie in netmd-js (inputStack.shift()): Fehlt das Byte am Ende, ist das kein Fehler.
                // Der MZ-N707 lässt z. B. bei getPlaybackStatus das letzte %? weg.
                if position < input.count { position += 1 }
                continue
            }

            if let width = integerWidth(char) {
                var value: UInt64 = 0
                for byte in stride(from: width - 1, through: 0, by: -1) {
                    let shiftIndex = littleEndian == true ? width - 1 - byte : byte
                    value |= UInt64(try take()) << UInt64(shiftIndex * 8)
                }
                littleEndian = nil
                result.append(.integer(value))
            } else if char == "s" || char == "x" || char == "z" {
                let length: Int
                if char == "z" {
                    length = Int(try take())
                } else {
                    length = (Int(try take()) << 8) | Int(try take())
                }
                // Wie im Original: Ist die Antwort kürzer als angegeben, wird der Rest genommen.
                let end = min(position + length, input.count)
                result.append(.bytes(Array(input[position..<end])))
                position = end
            } else if char == "*" || char == "#" {
                result.append(.bytes(takeAll()))
            } else if char == "B" {
                result.append(.integer(bcdToInt(UInt64(try take()))))
            } else if char == "W" {
                let value = (UInt64(try take()) << 8) | UInt64(try take())
                result.append(.integer(bcdToInt(value)))
            } else {
                throw QueryError.unrecognizedFormatCharacter(char, format: format)
            }
            continue
        }

        if char == "%" {
            precondition(half == nil, "Format-String \(format): % mitten in einem Hex-Paar")
            escaped = true
            continue
        }
        if char == " " { continue }

        if let high = half {
            let expected = try hexByte(high, char, format: format)
            let index = position
            let actual = try take()
            if expected != actual {
                throw QueryError.mismatch(position: index, expected: expected, actual: actual, format: format)
            }
            half = nil
        } else {
            half = char
        }
    }

    if position != input.count {
        throw QueryError.bytesRemaining(input.count - position, format: format)
    }
    return result
}

/// BCD (z. B. 0x1234) in eine Zahl (1234) umwandeln.
public func bcdToInt(_ bcd: UInt64) -> UInt64 {
    var value: UInt64 = 0
    var multiplier: UInt64 = 1
    var rest = bcd
    while rest != 0 {
        value += (rest & 0xf) * multiplier
        rest >>= 4
        multiplier *= 10
    }
    return value
}

/// Zahl (1234) in BCD (0x1234) umwandeln.
public func intToBCD(_ value: UInt64, length: Int = 1) throws -> UInt64 {
    precondition(length >= 1 && length <= 4, "BCD-Länge muss zwischen 1 und 4 liegen")
    var limit: UInt64 = 1
    for _ in 0..<(length * 2) { limit *= 10 }
    guard value < limit else { throw QueryError.bcdOverflow(value: value, length: length) }
    var bcd: UInt64 = 0
    var nibble: UInt64 = 0
    var rest = value
    while rest != 0 {
        bcd |= (rest % 10) << (4 * nibble)
        rest /= 10
        nibble += 1
    }
    return bcd
}

// MARK: - Bequemer Zugriff auf gelesene Werte

extension Array where Element == QueryValue {
    func int(_ index: Int) throws -> Int {
        guard index < count, let value = self[index].integerValue else {
            throw QueryError.unexpectedValueType(index: index)
        }
        return Int(truncatingIfNeeded: value)
    }

    func bytes(_ index: Int) throws -> [UInt8] {
        guard index < count, let value = self[index].bytesValue else {
            throw QueryError.unexpectedValueType(index: index)
        }
        return value
    }
}
