// Wiedergabe steuern. Port aus netmd-interface.ts (netmd-js, GPL-2.0); `skipTrack` folgt
// `control` in Web MiniDisc Pro.

import Foundation

/// Richtung für `skipTrack`.
public enum TrackDirection: Sendable {
    case next, previous
}

extension NetMDInterface {
    /// Aktionen für `18c3`, wie `Action` in netmd-js.
    enum PlayAction: UInt8 {
        case play = 0x75
        case pause = 0x7d
        case fastForward = 0x39
        case rewind = 0x49
    }

    /// Spurwechsel für `1850 ff10`, wie `Track` in netmd-js.
    enum TrackChange: Int {
        case previous = 0x0002
        case next = 0x8001
        case restart = 0x0001
    }

    func play(_ action: PlayAction) async throws {
        let reply = try await sendQuery(formatQuery("18c3 ff %b 000000", .int(action.rawValue)))
        _ = try scanQuery(reply, "18c3 00 %b 000000")
    }

    /// Entspricht `play`.
    public func play() async throws { try await play(.play) }
    /// Entspricht `pause`.
    public func pause() async throws { try await play(.pause) }
    /// Entspricht `fast_forward`.
    public func fastForward() async throws { try await play(.fastForward) }
    /// Entspricht `rewind`.
    public func rewind() async throws { try await play(.rewind) }

    /// Entspricht `stop`. Fehler werden wie in netmd-js ignoriert (manche Geräte, z. B. LAM-1,
    /// lehnen den Befehl ab, wenn nichts läuft).
    public func stop() async {
        do {
            let reply = try await sendQuery(formatQuery("18c5 ff 00000000"))
            _ = try scanQuery(reply, "18c5 00 00000000")
        } catch {
            NetMDLog.protocol.debug("stop ignoriert: \(String(describing: error), privacy: .public)")
        }
    }

    /// Entspricht `gotoTrack`: springt an den Anfang eines Tracks (Zählung ab 0).
    /// - Returns: der Track, den das Gerät meldet.
    @discardableResult
    public func gotoTrack(_ track: Int) async throws -> Int {
        let reply = try await sendQuery(formatQuery("1850 ff010000 0000 %w", .int(track)))
        return try scanQuery(reply, "1850 00010000 0000 %w").int(0)
    }

    /// Entspricht `gotoTime`: springt an eine Stelle innerhalb eines Tracks.
    /// - Returns: der Track, den das Gerät meldet.
    @discardableResult
    public func gotoTime(_ track: Int, _ time: DiscTime) async throws -> Int {
        let reply = try await sendQuery(formatQuery(
            "1850 ff000000 0000 %w %B%B%B%B",
            .int(track), .int(time.hours), .int(time.minutes), .int(time.seconds), .int(time.frames)
        ))
        return try scanQuery(reply, "1850 00000000 %?%? %w %B%B%B%B").int(0)
    }

    func trackChange(_ change: TrackChange) async throws {
        let reply = try await sendQuery(formatQuery("1850 ff10 00000000 %w", .int(change.rawValue)))
        _ = try scanQuery(reply, "1850 0010 00000000 %?%?")
    }

    /// Entspricht `nextTrack`.
    public func nextTrack() async throws { try await trackChange(.next) }
    /// Entspricht `previousTrack`.
    public func previousTrack() async throws { try await trackChange(.previous) }
    /// Entspricht `restartTrack`.
    public func restartTrack() async throws { try await trackChange(.restart) }

    /// Nächster oder vorheriger Titel. Kennt das Gerät den Befehl nicht, wird wie in Web
    /// MiniDisc Pro angehalten, direkt zum Nachbartitel gesprungen und wieder abgespielt.
    /// - Parameters:
    ///   - current: aktueller Track laut Gerätestatus.
    ///   - trackCount: Anzahl der Tracks, damit der Ersatzweg nicht über das Ende hinaus springt.
    public func skipTrack(_ direction: TrackDirection, current: Int?, trackCount: Int) async throws {
        do {
            switch direction {
            case .next: try await nextTrack()
            case .previous: try await previousTrack()
            }
        } catch {
            guard let current else { return }
            let target = direction == .next ? current + 1 : current - 1
            guard (0..<trackCount).contains(target) else { return }
            NetMDLog.protocol.debug("Spurwechsel abgelehnt, springe direkt: \(String(describing: error), privacy: .public)")
            await stop()
            try await gotoTrack(target)
            try await play()
        }
    }
}
