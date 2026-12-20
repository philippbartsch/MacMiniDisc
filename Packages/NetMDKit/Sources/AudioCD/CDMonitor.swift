// Audio-CDs im Laufwerk beobachten und auswerfen, über DiskArbitration.
//
// macOS bindet eine Audio-CD als Volume vom Typ „cddafs“ ein, die ganze CD (z. B. disk4) auf
// einmal. DiskArbitration meldet, wenn eine CD erscheint, eingebunden wird (Volume-Pfad) und
// verschwindet; dafür braucht es keine Rechte und keine Rückfrage.

import DiskArbitration
import Foundation
import os

let cdLog = Logger(subsystem: "MacMiniDisc.AudioCD", category: "cd")

public enum CDMonitorError: Error, Equatable, LocalizedError {
    case notFound
    case ejectFailed(String)

    public var errorDescription: String? {
        switch self {
        case .notFound:
            return String(localized: "Die CD ist nicht mehr im Laufwerk.", bundle: .module)
        case .ejectFailed(let detail):
            return String(localized: "Die CD lässt sich nicht auswerfen: \(detail)", bundle: .module)
        }
    }
}

/// Meldet die eingebundenen Audio-CDs, sobald sich etwas ändert, auf der Haupt-Queue.
public final class CDMonitor: @unchecked Sendable {
    private let handler: @Sendable ([CDVolume]) -> Void
    private var session: DASession?
    /// Bekannte cddafs-Volumes nach BSD-Name. Nur auf der Haupt-Queue benutzt.
    private var volumes: [String: CDVolume] = [:]

    public init(handler: @escaping @Sendable ([CDVolume]) -> Void) {
        self.handler = handler
    }

    deinit {
        if let session { DASessionSetDispatchQueue(session, nil) }
    }

    public func start() {
        guard session == nil, let session = DASessionCreate(kCFAllocatorDefault) else { return }
        self.session = session
        let context = Unmanaged.passUnretained(self).toOpaque()
        DARegisterDiskAppearedCallback(session, nil, { disk, context in
            guard let context else { return }
            Unmanaged<CDMonitor>.fromOpaque(context).takeUnretainedValue().update(disk)
        }, context)
        DARegisterDiskDescriptionChangedCallback(session, nil, nil, { disk, _, context in
            guard let context else { return }
            Unmanaged<CDMonitor>.fromOpaque(context).takeUnretainedValue().update(disk)
        }, context)
        DARegisterDiskDisappearedCallback(session, nil, { disk, context in
            guard let context else { return }
            Unmanaged<CDMonitor>.fromOpaque(context).takeUnretainedValue().remove(disk)
        }, context)
        DASessionSetDispatchQueue(session, .main)
    }

    private func update(_ disk: DADisk) {
        guard let name = DADiskGetBSDName(disk).map({ String(cString: $0) }) else { return }
        let description = DADiskCopyDescription(disk) as? [CFString: Any] ?? [:]
        let volume = Self.volume(bsdName: name, description: description)
        guard volumes[name] != volume else { return }
        if let volume {
            cdLog.info("Audio-CD \(name, privacy: .public): \(volume.name, privacy: .public)")
            volumes[name] = volume
        } else {
            volumes[name] = nil
        }
        report()
    }

    private func remove(_ disk: DADisk) {
        guard let name = DADiskGetBSDName(disk).map({ String(cString: $0) }), volumes[name] != nil else { return }
        cdLog.info("Audio-CD \(name, privacy: .public) verschwunden")
        volumes[name] = nil
        report()
    }

    private func report() {
        handler(volumes.values.sorted { $0.bsdName < $1.bsdName })
    }

    /// Ein eingebundenes cddafs-Volume aus der Beschreibung von DiskArbitration, sonst `nil`.
    static func volume(bsdName: String, description: [CFString: Any]) -> CDVolume? {
        guard (description[kDADiskDescriptionVolumeKindKey] as? String) == "cddafs",
              let url = description[kDADiskDescriptionVolumePathKey] as? URL else { return nil }
        let name = description[kDADiskDescriptionVolumeNameKey] as? String ?? url.lastPathComponent
        return CDVolume(bsdName: bsdName, url: url, name: name, drive: driveName(description))
    }

    /// „Apple SuperDrive“ aus Hersteller und Modell; Laufwerke füllen beide oft mit Leerzeichen auf.
    static func driveName(_ description: [CFString: Any]) -> String? {
        let parts = [kDADiskDescriptionDeviceVendorKey, kDADiskDescriptionDeviceModelKey].compactMap { key in
            (description[key] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        }.filter { !$0.isEmpty }
        return parts.isEmpty ? nil : parts.joined(separator: " ")
    }

    /// Wirft die CD aus: erst aushängen, dann auswerfen. Offene Dateien darauf verhindern das.
    public static func eject(_ volume: CDVolume) async throws {
        guard let session = DASessionCreate(kCFAllocatorDefault),
              let disk = DADiskCreateFromBSDName(kCFAllocatorDefault, session, volume.bsdName) else {
            throw CDMonitorError.notFound
        }
        let whole = DADiskCopyWholeDisk(disk) ?? disk
        DASessionSetDispatchQueue(session, .main)
        defer { DASessionSetDispatchQueue(session, nil) }
        try await perform { context in
            DADiskUnmount(whole, DADiskUnmountOptions(kDADiskUnmountOptionWhole), { _, dissenter, context in
                CDMonitor.finish(context, dissenter)
            }, context)
        }
        try await perform { context in
            DADiskEject(whole, DADiskEjectOptions(kDADiskEjectOptionDefault), { _, dissenter, context in
                CDMonitor.finish(context, dissenter)
            }, context)
        }
        cdLog.info("Audio-CD \(volume.bsdName, privacy: .public) ausgeworfen")
    }

    private typealias Completion = CheckedContinuation<Void, Error>

    private final class Box {
        let continuation: Completion
        init(_ continuation: Completion) { self.continuation = continuation }
    }

    private static func perform(_ start: (UnsafeMutableRawPointer) -> Void) async throws {
        try await withCheckedThrowingContinuation { (continuation: Completion) in
            start(Unmanaged.passRetained(Box(continuation)).toOpaque())
        }
    }

    private static func finish(_ context: UnsafeMutableRawPointer?, _ dissenter: DADissenter?) {
        guard let context else { return }
        let box = Unmanaged<Box>.fromOpaque(context).takeRetainedValue()
        if let dissenter {
            let status = DADissenterGetStatus(dissenter)
            let text = DADissenterGetStatusString(dissenter).map { $0 as String } ?? String(format: "0x%08x", status)
            box.continuation.resume(throwing: CDMonitorError.ejectFailed(text))
        } else {
            box.continuation.resume()
        }
    }
}
