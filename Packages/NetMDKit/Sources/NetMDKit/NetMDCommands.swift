// Port von Teilen aus netmd-commands.ts (netmd-js, GPL-2.0): höhere Abfragen,
// die mehrere Befehle zusammenfassen.

import Foundation

/// Betriebszustand des Geräts.
public enum DeviceState: String, Sendable {
    case ready, playing, paused, fastForward, rewind, readingTOC, writingTOC, noDisc, discBlank, readyForTransfer, unknown

    init(operatingStatus: Int) {
        switch operatingStatus {
        case 50687: self = .ready
        case 50037: self = .playing
        case 50045: self = .paused
        case 49983: self = .fastForward
        case 49999: self = .rewind
        case 65315: self = .readingTOC
        // 0xff24: nicht in netmd-js. Meldet ein Sony MZ-N707, solange er das Inhaltsverzeichnis
        // auf die Disc schreibt (gemessen 12.12.2026, sieben bis neun Sekunden).
        case 65316: self = .writingTOC
        case 65296: self = .noDisc
        case 65535: self = .discBlank
        case 65319: self = .readyForTransfer
        default: self = .unknown
        }
    }
}

public struct DeviceStatus: Sendable, Equatable {
    public var discPresent: Bool
    public var state: DeviceState
    public var track: Int?
    /// Position innerhalb des Titels.
    public var time: (minute: Int, second: Int, frame: Int)?

    public static func == (lhs: DeviceStatus, rhs: DeviceStatus) -> Bool {
        lhs.discPresent == rhs.discPresent && lhs.state == rhs.state && lhs.track == rhs.track
            && lhs.time?.minute == rhs.time?.minute && lhs.time?.second == rhs.time?.second
            && lhs.time?.frame == rhs.time?.frame
    }
}

/// Zusammenfassung einer Disc für Meilenstein 1 (ohne Titel und Track-Liste).
public struct DiscSummary: Sendable, Equatable {
    public var writable: Bool
    public var writeProtected: Bool
    public var trackCount: Int
    /// Werte in Frames (512 pro Sekunde), wie in netmd-js.
    public var usedFrames: Int
    public var totalFrames: Int
    public var leftFrames: Int

    public var usedSeconds: Double { Double(usedFrames) / 512 }
    public var totalSeconds: Double { Double(totalFrames) / 512 }
    public var leftSeconds: Double { Double(leftFrames) / 512 }
}

extension NetMDInterface {
    /// Entspricht `getDeviceStatus` in netmd-js.
    public func getDeviceStatus() async throws -> DeviceStatus {
        let status = try await getStatus()
        let playback = try await getPlaybackStatus2()
        let operatingStatus = Self.operatingStatus(fromPlaybackStatus2: playback)
        let position = try await getPosition()

        let discPresent = status.count > 4 ? status[4] != 0x80 : false
        var state = DeviceState(operatingStatus: operatingStatus)
        if state == .playing && !discPresent {
            state = .ready
        }

        return DeviceStatus(
            discPresent: discPresent && state != .readingTOC && state != .noDisc,
            state: state,
            track: position?.track,
            time: position.map {
                (minute: $0.time.minutes + $0.time.hours * 60, second: $0.time.seconds, frame: $0.time.frames)
            }
        )
    }

    /// Betriebszustand aus den Bytes von `getPlaybackStatus2`.
    static func operatingStatus(fromPlaybackStatus2 playback: [UInt8]) -> Int {
        playback.count > 5 ? (Int(playback[4]) << 8) | Int(playback[5]) : 0
    }

    /// Nur der Betriebszustand (eine Abfrage statt drei wie `getDeviceStatus`).
    public func getOperatingState() async throws -> DeviceState {
        DeviceState(operatingStatus: Self.operatingStatus(fromPlaybackStatus2: try await getPlaybackStatus2()))
    }

    /// Flags, Titelanzahl und Kapazität (Teil von `listContent` in netmd-js).
    public func getDiscSummary() async throws -> DiscSummary {
        let flags = try await getDiscFlags()
        let capacity = try await getDiscCapacity()
        let trackCount = try await getTrackCount()

        let frames = capacity.normalizedFrames

        return DiscSummary(
            writable: flags.contains(.writable),
            writeProtected: flags.contains(.writeProtected),
            trackCount: trackCount,
            usedFrames: frames.used,
            totalFrames: frames.total,
            leftFrames: frames.left
        )
    }
}

/// Öffnet ein angeschlossenes Gerät und liefert die Befehlsebene.
public enum NetMDConnector {
    public static func connect(to usbDevice: NetMDUSBDevice) async throws -> NetMDInterface {
        let transport = try await IOUSBHostTransport.open(registryID: usbDevice.registryID)
        let device = NetMDDevice(transport: transport, model: usbDevice.model)
        do {
            try await device.initialize()
        } catch {
            await device.close()
            throw error
        }
        return NetMDInterface(device: device)
    }
}
