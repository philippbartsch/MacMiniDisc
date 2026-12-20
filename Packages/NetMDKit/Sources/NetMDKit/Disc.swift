// Port von listContent und den Typen Disc, Group, Track aus netmd-commands.ts
// (netmd-js, GPL-2.0). Liest den vollständigen Inhalt einer Disc, nur mit Lesebefehlen.

import Foundation

/// Ein Track auf der Disc (`Track` in netmd-js).
public struct DiscTrack: Sendable, Equatable, Identifiable {
    /// Track-Nummer ab 0.
    public var index: Int
    public var title: String
    public var fullWidthTitle: String
    /// Dauer in Frames (512 pro Sekunde).
    public var duration: Int
    public var encoding: TrackEncoding
    public var channels: TrackChannels
    public var flags: TrackFlags

    public var id: Int { index }
    public var durationSeconds: Double { Double(duration) / Double(framesPerSecond) }

    public init(
        index: Int, title: String, fullWidthTitle: String, duration: Int,
        encoding: TrackEncoding, channels: TrackChannels, flags: TrackFlags
    ) {
        self.index = index
        self.title = title
        self.fullWidthTitle = fullWidthTitle
        self.duration = duration
        self.encoding = encoding
        self.channels = channels
        self.flags = flags
    }
}

/// Eine Gruppe von Tracks (`Group` in netmd-js). `title == nil` steht für die Tracks ohne Gruppe.
public struct DiscGroup: Sendable, Equatable, Identifiable {
    /// Position in `Disc.groups`.
    public var index: Int
    public var title: String?
    public var fullWidthTitle: String?
    public var tracks: [DiscTrack]

    public var id: Int { index }
    public var isUngrouped: Bool { title == nil }

    public init(index: Int, title: String?, fullWidthTitle: String?, tracks: [DiscTrack]) {
        self.index = index
        self.title = title
        self.fullWidthTitle = fullWidthTitle
        self.tracks = tracks
    }
}

/// Der vollständige Inhalt einer Disc (`Disc` in netmd-js).
public struct Disc: Sendable, Equatable {
    public var title: String
    public var fullWidthTitle: String
    public var writable: Bool
    public var writeProtected: Bool
    /// Zeiten in Frames (512 pro Sekunde).
    public var usedFrames: Int
    public var totalFrames: Int
    public var leftFrames: Int
    public var trackCount: Int
    public var groups: [DiscGroup]

    public init(title: String, fullWidthTitle: String, writable: Bool, writeProtected: Bool,
                usedFrames: Int, totalFrames: Int, leftFrames: Int, trackCount: Int, groups: [DiscGroup]) {
        self.title = title
        self.fullWidthTitle = fullWidthTitle
        self.writable = writable
        self.writeProtected = writeProtected
        self.usedFrames = usedFrames
        self.totalFrames = totalFrames
        self.leftFrames = leftFrames
        self.trackCount = trackCount
        self.groups = groups
    }

    public var usedSeconds: Double { Double(usedFrames) / Double(framesPerSecond) }
    public var totalSeconds: Double { Double(totalFrames) / Double(framesPerSecond) }
    public var leftSeconds: Double { Double(leftFrames) / Double(framesPerSecond) }

    /// Alle Tracks in Gruppen-Reihenfolge (`getTracks` in netmd-js).
    public var tracks: [DiscTrack] { groups.flatMap(\.tracks) }

    /// Hat die Disc echte Gruppen (nicht nur „ohne Gruppe“)?
    public var hasGroups: Bool { groups.contains { !$0.isUngrouped } }
}

extension DiscCapacity {
    /// Belegte, gesamte und freie Zeit in Frames.
    ///
    /// Manche Geräte (Sharp) melden die Zeit im aktuell gewählten Aufnahmemodus. Wie in
    /// `listContent` von netmd-js wird dann halbiert, bis die Gesamtzeit höchstens 82 Minuten ist.
    public var normalizedFrames: (used: Int, total: Int, left: Int) {
        var used = self.used.totalFrames
        var total = self.total.totalFrames
        var left = self.left.totalFrames
        while total > framesPerSecond * 60 * 82 {
            used /= 2
            total /= 2
            left /= 2
        }
        return (used, total, left)
    }
}

extension NetMDInterface {
    /// Entspricht `listContent`: liest Disc-Titel, Kapazität, Gruppen und alle Tracks.
    ///
    /// Die Reihenfolge der Abfragen ist dieselbe wie in netmd-js.
    /// - Parameter progress: wird nach jedem gelesenen Track mit (gelesen, gesamt) aufgerufen.
    /// - Throws: `CancellationError`, wenn die aufrufende Task abgebrochen wird.
    public func listContent(progress: (@Sendable (_ done: Int, _ total: Int) -> Void)? = nil) async throws -> Disc {
        let flags = try await getDiscFlags()
        let title = try await getDiscTitle()
        let fullWidthTitle = try await getDiscTitle(fullWidth: true)
        let capacity = try await getDiscCapacity()
        let trackCount = try await getTrackCount()
        let frames = capacity.normalizedFrames

        var disc = Disc(
            title: title,
            fullWidthTitle: fullWidthTitle,
            writable: flags.contains(.writable),
            writeProtected: flags.contains(.writeProtected),
            usedFrames: frames.used,
            totalFrames: frames.total,
            leftFrames: frames.left,
            trackCount: trackCount,
            groups: []
        )

        let groupList = try await getTrackGroupList()
        let totalTracks = groupList.reduce(0) { $0 + $1.tracks.count }
        var done = 0
        progress?(done, totalTracks)

        for (groupIndex, entry) in groupList.enumerated() {
            var tracks: [DiscTrack] = []
            for track in entry.tracks {
                try Task.checkCancellation()
                let (encoding, channels) = try await getTrackEncoding(track)
                let duration = try await getTrackLength(track).totalFrames
                let trackFlags = try await getTrackFlags(track)
                let trackTitle = try await getTrackTitle(track)
                let trackFullWidthTitle = try await getTrackTitle(track, fullWidth: true)
                tracks.append(DiscTrack(
                    index: track,
                    title: trackTitle,
                    fullWidthTitle: trackFullWidthTitle,
                    duration: duration,
                    encoding: encoding,
                    channels: channels,
                    flags: trackFlags
                ))
                done += 1
                progress?(done, totalTracks)
            }
            disc.groups.append(DiscGroup(
                index: groupIndex,
                title: entry.title,
                fullWidthTitle: entry.fullWidthTitle,
                tracks: tracks
            ))
        }
        return disc
    }
}
