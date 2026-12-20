import Foundation
import Synchronization
@testable import NetMDKit

/// Eine simulierte Disc, die auch Schreibbefehle annimmt: Titel setzen, Tracks verschieben und
/// löschen, Disc löschen. Lesebefehle beantwortet `SimulatedDisc`.
final class WritableDisc: Sendable {
    private let state: Mutex<SimulatedDisc>
    /// Alle Befehle ohne Status-Byte, in Sendereihenfolge.
    private let log = Mutex<[[UInt8]]>([])
    /// Wiedergabe: angesprungener Track und zuletzt gesendete Aktion (18c3).
    private let playback = Mutex<(track: Int, action: UInt8?)>((0, nil))
    /// Simuliert Geräte, die „nächster/vorheriger Titel“ nicht kennen.
    let rejectsTrackChange: Bool

    init(_ disc: SimulatedDisc, rejectsTrackChange: Bool = false) {
        state = Mutex(disc)
        self.rejectsTrackChange = rejectsTrackChange
    }

    var playbackTrack: Int { playback.withLock { $0.track } }
    var playbackAction: UInt8? { playback.withLock { $0.action } }

    var disc: SimulatedDisc { state.withLock { $0 } }

    func mutate<T>(_ change: (inout SimulatedDisc) -> T) -> T {
        state.withLock { change(&$0) }
    }
    var commands: [[UInt8]] { log.withLock { $0 } }

    /// Nur die Befehle, die etwas verändern (1807 Titel, 1840 Löschen, 1843 Verschieben).
    /// Wiedergabebefehle (18c3, 18c5, 1850) zählen nicht dazu.
    var writeCommands: [[UInt8]] {
        commands.filter { $0.starts(with: [0x18, 0x07]) || $0.starts(with: [0x18, 0x40]) || $0.starts(with: [0x18, 0x43]) }
    }

    func interface(vendorID: UInt16 = 0x054c) -> NetMDInterface {
        let model = NetMDDeviceModel(vendorID: vendorID, productID: 0x0086, name: "Test")
        let transport = MockTransport { [self] cmd in self.respond(cmd) }
        return NetMDInterface(device: NetMDDevice(transport: transport, model: model))
    }

    func respond(_ command: [UInt8]) -> [UInt8] {
        let body = Array(command.dropFirst())
        log.withLock { $0.append(body) }
        func reply(_ format: String, _ args: QueryArgument...) -> [UInt8] {
            [0x09] + ((try? formatQuery(format, arguments: args)) ?? [])
        }

        // Disc-Titel (Deskriptor 1801) vor Track-Titel prüfen: beide beginnen mit 1807 022018.
        if let r = try? scanQuery(body, "1807 02201801 00%b 3000 0a00 5000 %w 0000 %w %*"),
           let wchar = try? r.int(0), let new = try? r.int(1), let old = try? r.int(2), let bytes = try? r.bytes(3) {
            guard bytes.count == new else { return [0x0a] }
            let title = NetMDText.decodeSJIS(bytes)
            state.withLock {
                if wchar == 1 { $0.rawFullWidthTitle = title } else { $0.rawTitle = title }
            }
            return reply("1807 02201801 00%b 3000 0a00 5000 %w 0000 %w", .int(wchar), .int(new), .int(old))
        }
        if let r = try? scanQuery(body, "1807 022018%b %w 3000 0a00 5000 %w 0000 %w %*"),
           let wchar = try? r.int(0), wchar == 2 || wchar == 3,
           let index = try? r.int(1), let new = try? r.int(2), let old = try? r.int(3), let bytes = try? r.bytes(4) {
            let ok = state.withLock { disc -> Bool in
                guard index < disc.tracks.count, bytes.count == new else { return false }
                let title = NetMDText.decodeSJIS(bytes)
                if wchar == 3 { disc.tracks[index].fullWidthTitle = title } else { disc.tracks[index].title = title }
                return true
            }
            guard ok else { return [0x0a] }
            return reply("1807 022018%b %w 3000 0a00 5000 %w 0000 %w", .int(wchar), .int(index), .int(new), .int(old))
        }
        if let r = try? scanQuery(body, "1843 ff00 00 201001 %w 201001 %w"),
           let source = try? r.int(0), let dest = try? r.int(1) {
            let ok = state.withLock { disc -> Bool in
                guard source < disc.tracks.count, dest < disc.tracks.count else { return false }
                disc.tracks.insert(disc.tracks.remove(at: source), at: dest)
                return true
            }
            // Antwort wie vom MZ-N707 aufgezeichnet (ohne das „00“ aus dem auskommentierten Muster in netmd-js).
            return ok ? reply("1843 0000 00 201001 %w 201001 %w", .int(source), .int(dest)) : [0x0a]
        }
        if let r = try? scanQuery(body, "1840 ff01 00 201001 %w"), let index = try? r.int(0) {
            let ok = state.withLock { disc -> Bool in
                guard index < disc.tracks.count else { return false }
                disc.tracks.remove(at: index)
                return true
            }
            return ok ? reply("1840 0001 00 201001 %w", .int(index)) : [0x0a]
        }
        if body == (try? formatQuery("18c5 ff 00000000")) {
            playback.withLock { $0.action = nil }
            return reply("18c5 00 00000000")
        }
        if let r = try? scanQuery(body, "18c3 ff %b 000000"), let action = try? r.int(0) {
            playback.withLock { $0.action = UInt8(action) }
            return reply("18c3 00 %b 000000", .int(action))
        }
        let trackCount = state.withLock { $0.tracks.count }
        if let r = try? scanQuery(body, "1850 ff010000 0000 %w"), let track = try? r.int(0) {
            guard track < trackCount else { return [0x0a] }
            playback.withLock { $0.track = track }
            return reply("1850 00010000 0000 %w", .int(track))
        }
        if let r = try? scanQuery(body, "1850 ff000000 0000 %w %B%B%B%B"), let track = try? r.int(0) {
            guard track < trackCount else { return [0x0a] }
            playback.withLock { $0.track = track }
            return reply("1850 00000000 0000 %w %B%B%B%B", .int(track),
                         .int((try? r.int(1)) ?? 0), .int((try? r.int(2)) ?? 0),
                         .int((try? r.int(3)) ?? 0), .int((try? r.int(4)) ?? 0))
        }
        if let r = try? scanQuery(body, "1850 ff10 00000000 %w"), let change = try? r.int(0) {
            guard !rejectsTrackChange else { return [0x08] + body }
            let track = playback.withLock { state -> Int in
                switch change {
                case 0x8001: state.track = min(state.track + 1, trackCount - 1)
                case 0x0002: state.track = max(state.track - 1, 0)
                default: break
                }
                return state.track
            }
            return reply("1850 0010 00000000 %w", .int(track))
        }
        if body == (try? formatQuery("1840 ff 0000")) {
            state.withLock {
                $0.tracks = []
                $0.rawTitle = ""
                $0.rawFullWidthTitle = ""
            }
            return reply("1840 00 0000")
        }
        return state.withLock { $0 }.respond(command)
    }
}

/// Hex-Text ohne Leerzeichen.
func hex(_ bytes: [UInt8]) -> String {
    bytes.map { String(format: "%02x", $0) }.joined()
}

/// Hex-Text eines Formats ohne Argumente, zum Vergleich mit `hex(_:)`.
func hex(_ format: String) -> String {
    format.replacingOccurrences(of: " ", with: "").lowercased()
}
