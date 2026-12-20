// Port von netmd-interface.ts aus netmd-js (GPL-2.0), Meilenstein 1:
// Status, Disc-Flags, Titelanzahl, Kapazität, Position und NetMD-Level.

import Foundation

/// Status-Byte am Anfang jedes Befehls und jeder Antwort (AV/C).
public enum NetMDStatus: UInt8, Sendable {
    case control = 0x00
    case status = 0x01
    case specificInquiry = 0x02
    case notify = 0x03
    case generalInquiry = 0x04
    case notImplemented = 0x08
    case accepted = 0x09
    case rejected = 0x0a
    case inTransition = 0x0b
    case implemented = 0x0c
    case changed = 0x0d
    case interim = 0x0f
}

public enum Descriptor: String, Sendable {
    case discTitleTD = "10 1801"
    case audioUTOC1TD = "10 1802"
    case audioUTOC4TD = "10 1803"
    case dsiTD = "10 1804"
    case audioContentsTD = "10 1001"
    case rootTD = "10 1000"
    case discSubunitIdentifier = "00"
    case operatingStatusBlock = "80 00"
}

public enum DescriptorAction: String, Sendable {
    case openRead = "01"
    case openWrite = "03"
    case close = "00"
}

public struct DiscFlags: OptionSet, Sendable {
    public let rawValue: UInt8
    public init(rawValue: UInt8) { self.rawValue = rawValue }

    public static let writable = DiscFlags(rawValue: 0x10)
    public static let writeProtected = DiscFlags(rawValue: 0x40)
}

/// Zeitangabe einer MiniDisc: Stunden, Minuten, Sekunden, Frames (512 Frames pro Sekunde).
public struct DiscTime: Sendable, Equatable {
    public var hours: Int
    public var minutes: Int
    public var seconds: Int
    public var frames: Int

    public init(hours: Int, minutes: Int, seconds: Int, frames: Int) {
        self.hours = hours
        self.minutes = minutes
        self.seconds = seconds
        self.frames = frames
    }

    /// Entspricht `timeToFrames` in netmd-js.
    public var totalFrames: Int {
        ((hours * 60 + minutes) * 60 + seconds) * 512 + frames
    }
}

/// Belegte, gesamte und freie Zeit, wie das Gerät sie meldet.
public struct DiscCapacity: Sendable, Equatable {
    public var used: DiscTime
    public var total: DiscTime
    public var left: DiscTime
}

/// Wiedergabeposition.
public struct DiscPosition: Sendable, Equatable {
    public var track: Int
    public var time: DiscTime
}

/// Befehlsebene über `NetMDDevice`.
public actor NetMDInterface {
    static let maxInterimReadAttempts = 4
    static let interimResponseRetryInterval: Duration = .milliseconds(100)

    public let device: NetMDDevice

    public init(device: NetMDDevice) {
        self.device = device
    }

    // MARK: - Grundlagen

    func changeDescriptorState(_ descriptor: Descriptor, _ action: DescriptorAction) async {
        // Fehler werden wie in netmd-js nur protokolliert.
        do {
            _ = try await sendQuery(formatQuery("1808 \(descriptor.rawValue) \(action.rawValue) 00"))
        } catch {
            NetMDLog.protocol.debug("changeDescriptorState \(descriptor.rawValue, privacy: .public) \(action.rawValue, privacy: .public): \(String(describing: error), privacy: .public)")
        }
    }

    public func sendQuery(_ query: [UInt8], test: Bool = false, acceptInterim: Bool = false) async throws -> [UInt8] {
        try await sendCommand(query, test: test)
        return try await readReply(acceptInterim: acceptInterim)
    }

    public func sendCommand(_ query: [UInt8], test: Bool = false) async throws {
        let status: NetMDStatus = test ? .specificInquiry : .control
        NetMDLog.protocol.debug("→ \(hexString([status.rawValue] + query), privacy: .public)")
        try await device.sendCommand([status.rawValue] + query)
    }

    public func readReply(acceptInterim: Bool = false) async throws -> [UInt8] {
        var attempt = 0
        while attempt < Self.maxInterimReadAttempts {
            let data = try await device.readReply()
            NetMDLog.protocol.debug("← \(hexString(data), privacy: .public)")
            guard let statusByte = data.first else { throw NetMDError.emptyReply }

            switch NetMDStatus(rawValue: statusByte) {
            case .notImplemented:
                throw NetMDError.notImplemented(hexString(data))
            case .rejected:
                throw NetMDError.rejected(hexString(data))
            case .interim where !acceptInterim:
                try await Task.sleep(for: Self.interimResponseRetryInterval * ((1 << attempt) - 1))
                attempt += 1
                continue
            default:
                return Array(data.dropFirst())
            }
        }
        throw NetMDError.rejected(String(localized: "Zu viele Zwischenantworten (interim)", bundle: .module))
    }

    // MARK: - Steuerung

    /// Gerät für exklusive Nutzung reservieren (nötig für manche Sharp-Geräte).
    public func acquire() async throws {
        let reply = try await sendQuery(formatQuery("ff 010c ffff ffff ffff ffff ffff ffff"))
        _ = try scanQuery(reply, "ff 010c ffff ffff ffff ffff ffff ffff")
    }

    public func release() async throws {
        let reply = try await sendQuery(formatQuery("ff 0100 ffff ffff ffff ffff ffff ffff"))
        _ = try scanQuery(reply, "ff 0100 ffff ffff ffff ffff ffff ffff")
    }

    // MARK: - Status

    /// Rohdaten des Operating-Status-Blocks.
    public func getStatus() async throws -> [UInt8] {
        await changeDescriptorState(.operatingStatusBlock, .openRead)
        let reply = try await sendQuery(formatQuery("1809 8001 0230 8800 0030 8804 00 ff00 00000000"))
        let result = try scanQuery(reply, "1809 8001 0230 8800 0030 8804 00 1000 00090000 %x")
        await changeDescriptorState(.operatingStatusBlock, .close)
        return try result.bytes(0)
    }

    public func isDiscPresent() async throws -> Bool {
        let status = try await getStatus()
        return status.count > 4 && status[4] == 0x40
    }

    func getPlaybackStatus(_ p1: UInt16, _ p2: UInt16) async throws -> [UInt8] {
        await changeDescriptorState(.operatingStatusBlock, .openRead)
        let reply = try await sendQuery(
            formatQuery("1809 8001 0330 %w 0030 8805 0030 %w 00 ff00 00000000", .int(p1), .int(p2))
        )
        let result = try scanQuery(reply, "1809 8001 0330 %?%? %?%? %?%? %?%? %?%? %? 1000 00%?0000 %x %?")
        await changeDescriptorState(.operatingStatusBlock, .close)
        return try result.bytes(0)
    }

    public func getPlaybackStatus1() async throws -> [UInt8] {
        try await getPlaybackStatus(0x8801, 0x8807)
    }

    public func getPlaybackStatus2() async throws -> [UInt8] {
        try await getPlaybackStatus(0x8802, 0x8806)
    }

    /// Aktuelle Position, oder `nil`, wenn das Gerät die Abfrage ablehnt (z. B. ohne Disc).
    public func getPosition() async throws -> DiscPosition? {
        await changeDescriptorState(.operatingStatusBlock, .openRead)
        let reply: [UInt8]
        do {
            reply = try await sendQuery(
                formatQuery("1809 8001 0430 8802 0030 8805 0030 0003 0030 0002 00 ff00 00000000")
            )
        } catch NetMDError.rejected {
            return nil
        }
        let result = try scanQuery(
            reply,
            "1809 8001 0430 %?%? %?%? %?%? %?%? %?%? %?%? %?%? %? %?00 00%?0000 000b 0002 0007 00 %w %B %B %B %B"
        )
        await changeDescriptorState(.operatingStatusBlock, .close)
        return DiscPosition(
            track: try result.int(0),
            time: DiscTime(
                hours: try result.int(1),
                minutes: try result.int(2),
                seconds: try result.int(3),
                frames: try result.int(4)
            )
        )
    }

    // MARK: - Disc

    public func getDiscFlags() async throws -> DiscFlags {
        await changeDescriptorState(.rootTD, .openRead)
        let reply = try await sendQuery(formatQuery("1806 01101000 ff00 0001000b"))
        let result = try scanQuery(reply, "1806 01101000 1000 0001000b %b")
        await changeDescriptorState(.rootTD, .close)
        return DiscFlags(rawValue: UInt8(truncatingIfNeeded: try result.int(0)))
    }

    public func getTrackCount() async throws -> Int {
        await changeDescriptorState(.audioContentsTD, .openRead)
        let reply = try await sendQuery(formatQuery("1806 02101001 3000 1000 ff00 00000000"))
        let result = try scanQuery(reply, "1806 02101001 %?%? %?%? 1000 00%?0000 0006 0010000200%b")
        await changeDescriptorState(.audioContentsTD, .close)
        return try result.int(0)
    }

    public func getDiscCapacity() async throws -> DiscCapacity {
        await changeDescriptorState(.rootTD, .openRead)
        let reply = try await sendQuery(formatQuery("1806 02101000 3080 0300 ff00 00000000"))
        let result = try scanQuery(
            reply,
            "1806 02101000 3080 0300 1000 001d0000 001b %?03 0017 8000 0005 %W %B %B %B 0005 %W %B %B %B 0005 %W %B %B %B"
        )
        await changeDescriptorState(.rootTD, .close)

        func time(at offset: Int) throws -> DiscTime {
            DiscTime(
                hours: try result.int(offset),
                minutes: try result.int(offset + 1),
                seconds: try result.int(offset + 2),
                frames: try result.int(offset + 3)
            )
        }
        return DiscCapacity(used: try time(at: 0), total: try time(at: 4), left: try time(at: 8))
    }

    // MARK: - Gerät

    /// NetMD-Level des Geräts (0x20 = Level 1, 0x50 = Level 2, 0x70 = Level 3).
    public func getNetMDLevel() async throws -> Int {
        await changeDescriptorState(.discSubunitIdentifier, .openRead)
        let reply = try await sendQuery(formatQuery("1809 00 ff00 0000 0000"))
        let result = try scanQuery(reply, "1809 00 1000 %?%? %?%? %w %b %b %b %b %w %*")
        await changeDescriptorState(.discSubunitIdentifier, .close)

        let sizeOfListID = try result.int(2)
        let amountOfRootObjectLists = try result.int(5)
        let buffer = try result.bytes(6)
        var offset = 0

        func byte() throws -> Int {
            guard offset < buffer.count else { throw NetMDError.emptyReply }
            defer { offset += 1 }
            return Int(buffer[offset])
        }
        func multibyte(_ count: Int) throws -> Int {
            var value = 0
            for _ in 0..<count { value = (value << 8) | (try byte()) }
            return value
        }

        for _ in 0..<amountOfRootObjectLists { _ = try multibyte(sizeOfListID) }
        _ = try multibyte(2) // subunitDependentLength
        _ = try multibyte(2) // subunitFieldsLength
        _ = try byte()       // attributes
        _ = try byte()       // discSubunitVersion
        let supportedMediaTypes = try byte()

        var miniDiscProfile: Int?
        for _ in 0..<supportedMediaTypes {
            let mediaType = try multibyte(2)
            let implementationProfileID = try byte()
            _ = try byte()       // mediaTypeAttributes
            _ = try multibyte(2) // typeDepLength
            _ = try byte()       // mdAudioVersion
            _ = try byte()       // supportsMDClip
            if mediaType == 0x301 { miniDiscProfile = implementationProfileID }
        }
        guard let miniDiscProfile else { throw NetMDError.notAMiniDiscRecorder }
        return miniDiscProfile
    }
}
