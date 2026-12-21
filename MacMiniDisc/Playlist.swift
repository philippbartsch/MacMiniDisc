import Foundation
import NetMDKit

extension RecordingMode: Codable {}

/// Die MiniDisc, an der der Playlist-Composer die Spielzeit misst: eine leere MD mit 60, 74 oder
/// 80 Minuten oder die MD, die gerade im Player liegt.
enum PlaylistTarget: Codable, Hashable {
    case blank(minutes: Int)
    case inserted

    static let blankLengths = [60, 74, 80]
    static let standard = PlaylistTarget.blank(minutes: 80)

    /// „MD 80“, „Eingelegte MD“.
    var label: String {
        switch self {
        case .blank(let minutes): String(localized: "MD \(minutes)")
        case .inserted: String(localized: "Eingelegte MD")
        }
    }
}

/// Ein Eintrag im Playlist-Composer: ein Titel aus einer Datei oder von einer Audio-CD, oder eine
/// Notiz als Platzhalter mit geschätzter Dauer.
struct PlaylistEntry: Codable, Identifiable, Equatable {
    enum Source: Codable, Equatable {
        /// Eine Audiodatei auf dem Mac. Das Lesezeichen findet sie wieder, wenn sie verschoben wird.
        case file(path: String, bookmark: Data?)
        /// Titel `number` der Audio-CD mit dieser Disc-ID (MusicBrainz). Gesichert liegt er
        /// verlustfrei im Ordner des Composers.
        case cd(discID: String, number: Int)
        /// Platzhalter: zählt zur Spielzeit, wird nicht übertragen.
        case note
    }

    var id = UUID()
    var source: Source
    /// Name des Titels oder Text der Notiz.
    var title: String
    var artist = ""
    var album = ""
    var albumArtist = ""
    var trackNumber: Int?
    /// Spielzeit in Sekunden; bei einer Notiz geschätzt.
    var duration: TimeInterval

    var isNote: Bool { source == .note }
    var isTrack: Bool { !isNote }

    var cdKey: CDTrackKey? {
        if case .cd(let discID, let number) = source { return CDTrackKey(discID: discID, number: number) }
        return nil
    }

    var fileURL: URL? {
        if case .file(let path, _) = source { return URL(filePath: path) }
        return nil
    }

    static func note(_ text: String, duration: TimeInterval = 240) -> PlaylistEntry {
        PlaylistEntry(source: .note, title: text, duration: duration)
    }
}

/// Ein Titel einer bestimmten Audio-CD.
struct CDTrackKey: Codable, Hashable {
    var discID: String
    var number: Int
}

/// Eine geplante Playlist: Name, Einträge in ihrer Reihenfolge, Ziel-MD und Aufnahmemodus.
struct Playlist: Codable, Identifiable, Equatable {
    var id = UUID()
    var name: String
    var entries: [PlaylistEntry] = []
    var target = PlaylistTarget.standard
    var mode = RecordingMode.sp

    var tracks: [PlaylistEntry] { entries.filter(\.isTrack) }
    /// Spielzeit der Titel, ohne Notizen.
    var trackDuration: TimeInterval { tracks.reduce(0) { $0 + $1.duration } }
    /// Geschätzte Spielzeit der Notizen.
    var noteDuration: TimeInterval { entries.filter(\.isNote).reduce(0) { $0 + $1.duration } }
    var totalDuration: TimeInterval { trackDuration + noteDuration }

    /// Nummer eines Titels in der Playlist (ab 1); Notizen haben keine.
    func trackNumber(of id: PlaylistEntry.ID) -> Int? {
        var number = 0
        for entry in entries where entry.isTrack {
            number += 1
            if entry.id == id { return number }
        }
        return nil
    }
}

/// Wie viel Platz eine Playlist auf ihrer Ziel-MD braucht und wie viel bleibt, im Modus der
/// Playlist. Die Spielzeit einer MD verdoppelt sich in LP2 und vervierfacht sich in LP4.
struct PlaylistFit: Equatable {
    /// Spielzeit der Ziel-MD in diesem Modus, Sekunden; bei der eingelegten MD die freie Zeit.
    let capacity: TimeInterval
    let tracks: TimeInterval
    let notes: TimeInterval
    let mode: RecordingMode

    init(playlist: Playlist, insertedDisc: Disc?) {
        mode = playlist.mode
        tracks = playlist.trackDuration
        notes = playlist.noteDuration
        let factor = Double(FreeTime.factor(playlist.mode))
        switch playlist.target {
        case .blank(let minutes): capacity = Double(minutes * 60) * factor
        case .inserted: capacity = (insertedDisc?.leftSeconds ?? 0) * factor
        }
    }

    var total: TimeInterval { tracks + notes }
    var remaining: TimeInterval { capacity - total }
    var fits: Bool { remaining >= 0 }
}
