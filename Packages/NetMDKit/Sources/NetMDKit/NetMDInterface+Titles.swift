// Port von netmd-interface.ts aus netmd-js (GPL-2.0), Meilenstein 2:
// Disc-Titel, Titel der Tracks und Track-Infos (Länge, Format, Schutz). Nur lesend.

import Foundation

/// Aufnahmeformat eines Tracks (`Encoding` in netmd-js).
public struct TrackEncoding: RawRepresentable, Hashable, Sendable {
    public let rawValue: UInt8
    public init(rawValue: UInt8) { self.rawValue = rawValue }

    public static let sp = TrackEncoding(rawValue: 0x90)
    public static let lp2 = TrackEncoding(rawValue: 0x92)
    public static let lp4 = TrackEncoding(rawValue: 0x93)

    /// „SP“, „LP2“, „LP4“ oder der Rohwert.
    public var name: String {
        switch self {
        case .sp: return "SP"
        case .lp2: return "LP2"
        case .lp4: return "LP4"
        default: return String(format: "0x%02x", rawValue)
        }
    }
}

/// Kanäle eines Tracks (`Channels` in netmd-js: 0x00 Stereo, 0x01 Mono).
public struct TrackChannels: RawRepresentable, Hashable, Sendable {
    public let rawValue: UInt8
    public init(rawValue: UInt8) { self.rawValue = rawValue }

    public static let stereo = TrackChannels(rawValue: 0x00)
    public static let mono = TrackChannels(rawValue: 0x01)

    public var name: String {
        switch self {
        case .stereo: return "Stereo"
        case .mono: return "Mono"
        default: return String(format: "0x%02x", rawValue)
        }
    }
}

/// Schutz-Flags eines Tracks (`TrackFlag` in netmd-js).
public struct TrackFlags: RawRepresentable, Hashable, Sendable {
    public let rawValue: UInt8
    public init(rawValue: UInt8) { self.rawValue = rawValue }

    public static let unprotected = TrackFlags(rawValue: 0x00)
    public static let protected = TrackFlags(rawValue: 0x03)

    /// Der Track ist gegen Bearbeiten geschützt (z. B. per SonicStage überspielt).
    public var isProtected: Bool { self == .protected }
}

extension NetMDInterface {
    /// Höchstzahl an Teilstücken beim Lesen des Disc-Titels. Schützt vor einer Endlosschleife,
    /// falls ein Gerät unsinnige Längen meldet (netmd-js hat keinen solchen Schutz).
    static let maxDiscTitleChunks = 64

    /// Entspricht `_getDiscTitle`: der rohe Disc-Titel samt Gruppen-Informationen,
    /// z. B. „0;Mein Mix//1-3;Seite A//“.
    ///
    /// Der Titel kommt in Teilstücken. Anders als netmd-js werden zuerst alle Bytes gesammelt
    /// und dann einmal dekodiert, damit ein Zwei-Byte-Zeichen an einer Stückgrenze nicht zerfällt.
    public func getRawDiscTitle(fullWidth: Bool = false) async throws -> String {
        await changeDescriptorState(.audioContentsTD, .openRead)
        await changeDescriptorState(.discTitleTD, .openRead)

        let wcharValue: UInt64 = fullWidth ? 1 : 0
        var done = 0
        var remaining = 0
        var total = 1
        var bytes: [UInt8] = []
        var chunks = 0

        while done < total {
            guard chunks < Self.maxDiscTitleChunks else {
                throw NetMDError.usb(
                    String(localized: "Disc-Titel: zu viele Teilstücke (\(done) von \(total) Bytes gelesen)", bundle: .module)
                )
            }
            chunks += 1

            let reply = try await sendQuery(formatQuery(
                "1806 02201801 00%b 3000 0a00 ff00 %w%w",
                .integer(wcharValue), .int(remaining), .int(done)
            ))
            var chunkSize: Int
            if remaining == 0 {
                let result = try scanQuery(reply, "1806 02201801 00%? 3000 0a00 1000 %w0000 %?%?000a %w %*")
                chunkSize = try result.int(0)
                total = try result.int(1)
                bytes += try result.bytes(2)
                chunkSize -= 6
            } else {
                let result = try scanQuery(reply, "1806 02201801 00%? 3000 0a00 1000 %w%?%? %*")
                chunkSize = try result.int(0)
                bytes += try result.bytes(1)
            }
            guard chunkSize > 0 || done + chunkSize >= total else {
                throw NetMDError.usb(String(localized: "Disc-Titel: leeres Teilstück bei \(done) von \(total) Bytes", bundle: .module))
            }
            done += chunkSize
            remaining = total - done
        }

        await changeDescriptorState(.discTitleTD, .close)
        await changeDescriptorState(.audioContentsTD, .close)
        return NetMDText.decodeSJIS(bytes)
    }

    /// Entspricht `getDiscTitle`: der Disc-Titel ohne Gruppen-Informationen.
    public func getDiscTitle(fullWidth: Bool = false) async throws -> String {
        discTitle(fromRaw: try await getRawDiscTitle(fullWidth: fullWidth), fullWidth: fullWidth)
    }

    /// Titel eines Tracks (Zählung ab 0).
    public func getTrackTitle(_ track: Int, fullWidth: Bool = false) async throws -> String {
        let descriptor: Descriptor = fullWidth ? .audioUTOC4TD : .audioUTOC1TD
        await changeDescriptorState(descriptor, .openRead)
        let reply = try await sendQuery(formatQuery(
            "1806 022018%b %w 3000 0a00 ff00 00000000",
            .integer(fullWidth ? 3 : 2), .int(track)
        ))
        let result = try scanQuery(reply, "1806 022018%? %?%? %?%? %?%? 1000 00%?0000 00%?000a %x")
        await changeDescriptorState(descriptor, .close)
        return NetMDText.decodeSJIS(try result.bytes(0))
    }

    /// Entspricht `_getTrackInfo`: rohe Info-Bytes eines Tracks.
    func getTrackInfo(_ track: Int, _ p1: UInt16, _ p2: UInt16) async throws -> [UInt8] {
        await changeDescriptorState(.audioContentsTD, .openRead)
        let reply = try await sendQuery(formatQuery(
            "1806 02201001 %w %w %w ff00 00000000",
            .int(track), .int(p1), .int(p2)
        ))
        let result = try scanQuery(reply, "1806 02201001 %?%? %?%? %?%? 1000 00%?0000 %x")
        await changeDescriptorState(.audioContentsTD, .close)
        return try result.bytes(0)
    }

    /// Länge eines Tracks.
    public func getTrackLength(_ track: Int) async throws -> DiscTime {
        let raw = try await getTrackInfo(track, 0x3000, 0x0100)
        let result = try scanQuery(raw, "0001 0006 0000 %B %B %B %B")
        return DiscTime(
            hours: try result.int(0),
            minutes: try result.int(1),
            seconds: try result.int(2),
            frames: try result.int(3)
        )
    }

    /// Aufnahmeformat und Kanäle eines Tracks.
    public func getTrackEncoding(_ track: Int) async throws -> (encoding: TrackEncoding, channels: TrackChannels) {
        let raw = try await getTrackInfo(track, 0x3080, 0x0700)
        let result = try scanQuery(raw, "8007 0004 0110 %b %b")
        return (
            TrackEncoding(rawValue: UInt8(truncatingIfNeeded: try result.int(0))),
            TrackChannels(rawValue: UInt8(truncatingIfNeeded: try result.int(1)))
        )
    }

    /// Schutz-Flags eines Tracks.
    public func getTrackFlags(_ track: Int) async throws -> TrackFlags {
        await changeDescriptorState(.audioContentsTD, .openRead)
        let reply = try await sendQuery(formatQuery("1806 01201001 %w ff00 00010008", .int(track)))
        let result = try scanQuery(reply, "1806 01201001 %?%? 10 00 00010008 %b")
        await changeDescriptorState(.audioContentsTD, .close)
        return TrackFlags(rawValue: UInt8(truncatingIfNeeded: try result.int(0)))
    }
}

/// Entfernt die Gruppen-Informationen aus einem rohen Disc-Titel (Teil von `getDiscTitle`).
///
/// „0;Mein Mix//1-3;Seite A//“ → „Mein Mix“. Endet der Titel auf „//“, aber der erste Eintrag
/// beginnt nicht mit „0;“, hat die Disc keinen eigenen Titel. Ohne „//“ am Ende bleibt der
/// Titel unverändert.
public func discTitle(fromRaw raw: String, fullWidth: Bool) -> String {
    let delimiter = fullWidth ? "／／" : "//"
    let titleMarker = fullWidth ? "０；" : "0;"
    guard raw.hasSuffix(delimiter) else { return raw }
    let firstEntry = raw.components(separatedBy: delimiter)[0]
    if firstEntry.hasPrefix(titleMarker) {
        return String(firstEntry.dropFirst(titleMarker.count))
    }
    return ""
}
