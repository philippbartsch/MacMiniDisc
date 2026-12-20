// Eine eingelegte Audio-CD, wie macOS sie als cddafs-Volume einbindet: je Titel eine
// AIFF-Datei („1 Titelname.aiff“), dazu `.TOC.plist` mit dem Inhaltsverzeichnis.

import Foundation

/// Ein cddafs-Volume im CD-Laufwerk.
public struct CDVolume: Sendable, Equatable, Hashable {
    /// BSD-Name der ganzen CD, z. B. „disk4“; `/dev/rdisk4` liefert TOC und CD-Text.
    public var bsdName: String
    /// Wo das Volume eingebunden ist, z. B. `/Volumes/Audio CD`.
    public var url: URL
    /// Name des Volumes (meist der Albumname, sonst „Audio CD“).
    public var name: String
    /// Hersteller und Modell des Laufwerks, z. B. „Apple SuperDrive“; `nil`, wenn unbekannt.
    public var drive: String?

    public init(bsdName: String, url: URL, name: String, drive: String? = nil) {
        self.bsdName = bsdName
        self.url = url
        self.name = name
        self.drive = drive
    }

    /// `url` ist der oberste Ordner einer eingebundenen Audio-CD (Volume vom Typ „cddafs“), etwa
    /// `/Volumes/Audio CD`. So öffnet macOS eine App, die beim Einlegen einer Musik-CD starten soll.
    public static func isAudioCDRoot(_ url: URL) -> Bool {
        guard url.isFileURL,
              let values = try? url.resourceValues(forKeys: [.isVolumeKey, .volumeTypeNameKey]) else { return false }
        return values.isVolume == true && values.volumeTypeName == "cddafs"
    }
}

/// Namen von Album, Interpret und Titeln, mit ihrer Herkunft.
public struct CDNames: Sendable, Equatable, Codable {
    public enum Source: String, Sendable, Codable, CaseIterable {
        /// Auf der CD gespeichert (CD-Text).
        case cdText
        /// Von MusicBrainz anhand der Disc-ID.
        case musicBrainz
        /// Aus den Dateinamen des cddafs-Volumes; macOS übernimmt sie aus der Musik-App.
        case volume
        /// Von Hand eingegeben.
        case manual

        /// Vorrang beim Zusammenführen: CD-Text vor MusicBrainz vor den Dateinamen; was von Hand
        /// geändert ist, ersetzt keine Quelle.
        public var rank: Int {
            switch self {
            case .volume: 0
            case .musicBrainz: 1
            case .cdText: 2
            case .manual: 3
            }
        }
    }

    public struct Track: Sendable, Equatable, Codable {
        public var title: String
        /// Interpret des Titels, falls er vom Albuminterpreten abweicht (Sampler); sonst leer.
        public var artist: String

        public init(title: String, artist: String = "") {
            self.title = title
            self.artist = artist
        }
    }

    public var album: String
    public var artist: String
    /// Titel nach Nummer auf der CD.
    public var tracks: [Int: Track]
    public var source: Source

    public init(album: String = "", artist: String = "", tracks: [Int: Track] = [:], source: Source) {
        self.album = album
        self.artist = artist
        self.tracks = tracks
        self.source = source
    }

    /// Ergänzt fehlende Namen aus einer schwächeren Quelle; die Herkunft bleibt.
    public func filled(from fallback: CDNames) -> CDNames {
        var result = self
        if result.album.isEmpty { result.album = fallback.album }
        if result.artist.isEmpty { result.artist = fallback.artist }
        for (number, track) in fallback.tracks {
            var merged = result.tracks[number] ?? Track(title: "")
            if merged.title.isEmpty { merged.title = track.title }
            if merged.artist.isEmpty, result.tracks[number] == nil { merged.artist = track.artist }
            result.tracks[number] = merged
        }
        return result
    }

    /// Hat die Quelle überhaupt Namen geliefert?
    public var isEmpty: Bool {
        album.isEmpty && artist.isEmpty && tracks.values.allSatisfy { $0.title.isEmpty }
    }
}

/// Was sich vom cddafs-Volume lesen lässt: Inhaltsverzeichnis, Dateien je Titel und die Namen,
/// die macOS den Dateien gegeben hat.
public struct CDVolumeContent: Sendable, Equatable {
    public var toc: CDTOC
    /// AIFF-Datei je Titelnummer.
    public var files: [Int: URL]
    /// Namen aus Volume- und Dateinamen; leer, wenn macOS keine kennt („Audio CD“, „1 Audio Track“).
    public var names: CDNames

    public init(toc: CDTOC, files: [Int: URL], names: CDNames) {
        self.toc = toc
        self.files = files
        self.names = names
    }

    /// Liest `.TOC.plist` und die Dateiliste des Volumes. Blockiert kurz (Dateizugriff auf die CD).
    public static func read(_ volume: CDVolume) throws -> CDVolumeContent {
        let tocURL = volume.url.appending(path: ".TOC.plist")
        let data: Data
        do {
            data = try Data(contentsOf: tocURL)
        } catch {
            throw CDTOCError.reading(error)
        }
        let toc = try CDTOC(plist: data)
        guard !toc.audioTracks.isEmpty else { throw CDTOCError.noAudioTracks }
        let names = (try? FileManager.default.contentsOfDirectory(atPath: volume.url.path(percentEncoded: false))) ?? []
        let files = trackFiles(names, in: volume.url)
        return CDVolumeContent(toc: toc, files: files, names: volumeNames(volume: volume.name, files: files))
    }

    /// Ordnet die AIFF-Dateien nach der Zahl vor dem Namen den Titeln zu.
    static func trackFiles(_ names: [String], in folder: URL) -> [Int: URL] {
        var files: [Int: URL] = [:]
        for name in names where name.lowercased().hasSuffix(".aiff") || name.lowercased().hasSuffix(".aif") {
            guard let number = leadingNumber(name) else { continue }
            files[number] = folder.appending(path: name)
        }
        return files
    }

    static func leadingNumber(_ name: String) -> Int? {
        Int(name.prefix { $0.isASCII && $0.isNumber })
    }

    /// Titelnummer einer AIFF-Datei im cddafs-Volume („3 The Hanging Garden.aiff“ → 3).
    public static func trackNumber(ofFile name: String) -> Int? {
        let lower = name.lowercased()
        guard lower.hasSuffix(".aiff") || lower.hasSuffix(".aif") else { return nil }
        return leadingNumber(name)
    }

    /// Titelname aus einem Dateinamen wie „3 The Hanging Garden.aiff“; `nil` für die
    /// Platzhalter, die macOS ohne bekannte Namen vergibt („3 Audio Track.aiff“).
    static func trackName(fromFile name: String) -> String? {
        var title = (name as NSString).deletingPathExtension
        title = String(title.drop { $0.isASCII && $0.isNumber }).trimmingCharacters(in: .whitespaces)
        guard !title.isEmpty, !genericTrackNames.contains(title.lowercased()) else { return nil }
        return title
    }

    /// Platzhalter von macOS für unbekannte Titel und CDs, in den Sprachen, die vorkommen.
    static let genericTrackNames: Set<String> = [
        "audio track", "audiotrack", "audiotitel", "audio-titel", "track", "titel", "piste", "piste audio",
        "pista", "pista de audio", "traccia", "traccia audio",
    ]
    static let genericVolumeNames: Set<String> = [
        "audio cd", "audio-cd", "cd audio", "audio", "untitled cd", "cd",
    ]

    static func volumeNames(volume: String, files: [Int: URL]) -> CDNames {
        var tracks: [Int: CDNames.Track] = [:]
        for (number, url) in files {
            if let title = trackName(fromFile: url.lastPathComponent) {
                tracks[number] = CDNames.Track(title: title)
            }
        }
        let album = genericVolumeNames.contains(volume.lowercased()) ? "" : volume
        return CDNames(album: album, artist: "", tracks: tracks, source: .volume)
    }
}
