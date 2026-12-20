// Titel und Disc löschen. eraseTrack und eraseDisc sind Ports aus netmd-interface.ts
// (netmd-js, GPL-2.0); deleteTracks und wipeDisc folgen dem NetMD-Dienst von Web MiniDisc Pro.

import Foundation

extension NetMDInterface {
    /// Entspricht `eraseTrack`: löscht einen Track (Zählung ab 0). Die Tracks danach rücken auf.
    /// Wie in netmd-js wird die Antwort nicht geprüft.
    public func eraseTrack(_ track: Int) async throws {
        _ = try await sendQuery(formatQuery("1840 ff01 00 201001 %w", .int(track)))
    }

    /// Entspricht `eraseDisc`: löscht alle Tracks, den Disc-Titel und die Gruppen.
    public func eraseDisc() async throws {
        let reply = try await sendQuery(formatQuery("1840 ff 0000"))
        _ = try scanQuery(reply, "1840 00 0000")
    }

    /// Entspricht `deleteTracks` in Web MiniDisc Pro: löscht die Tracks von hinten nach vorn,
    /// damit die Nummern der übrigen stimmen, und schreibt danach die Gruppen neu.
    /// - Parameter disc: die Disc vor dem Löschen, für die Gruppen.
    /// - Returns: die Disc nach dem Löschen (ohne neue Kapazitätswerte).
    @discardableResult
    public func deleteTracks(_ tracks: Set<Int>, from disc: Disc) async throws -> Disc {
        var layout = disc.layout
        for track in tracks.sorted(by: >) {
            // Wie in Web MiniDisc Pro: hilft Panasonic-Geräten, den richtigen Track zu löschen.
            _ = try await getTrackTitle(track)
            _ = try await getTrackCount()
            layout = layout.removingTrack(track)
            try await eraseTrack(track)
            try? await Task.sleep(for: .milliseconds(100))
        }
        let remaining = (0..<disc.trackCount).filter { !tracks.contains($0) }
        let result = disc.rearranged(order: remaining, layout: layout)
        try await rewriteDiscGroups(result)
        return result
    }

    /// Entspricht `wipeDisc` in Web MiniDisc Pro: Wiedergabe anhalten, dann die Disc löschen.
    public func wipeDisc() async throws {
        await stop()
        try await eraseDisc()
    }
}
