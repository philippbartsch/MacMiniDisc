// Inhaltsverzeichnis (TOC) einer Audio-CD.
//
// macOS legt es auf jedem cddafs-Volume als `.TOC.plist` ab: „Sessions“ mit „Track Array“
// (Point, Start Block, Data, Pre-Emphasis Enabled, Session Number), „First Track“,
// „Last Track“ und „Leadout Block“, dazu die rohen Daten des Laufwerks als
// „Format 0x02 TOC Data“. Dieselben Rohdaten liefert `DKIOCCDREADTOC` mit Format 0x02
// (Full TOC, siehe IOCDTypes.h, `CDTOC`). Beide Wege führen hier zum selben Modell.
//
// Alle Adressen zählen in Sektoren (1/75 s) ab 00:00:00 auf der CD, also LBA + 150. So stehen
// sie in der Plist („Start Block“ 183 für einen Titel bei LBA 33) und so rechnet MusicBrainz.

import Foundation

/// Sektoren pro Sekunde auf einer CD.
public let cdSectorsPerSecond = 75
/// Stereo-Samples pro Sektor (2352 Bytes zu je 4 Bytes).
public let cdSamplesPerSector = 588
/// Bytes pro Sektor Audiodaten.
public let cdBytesPerSector = 2352

/// Inhaltsverzeichnis einer CD: Titel mit Startadresse und Art, Lead-out je Sitzung.
public struct CDTOC: Sendable, Equatable {
    public struct Track: Sendable, Equatable {
        /// Titelnummer auf der CD (1…99).
        public var number: Int
        /// Sitzung (1 bei reinen Audio-CDs; bei Enhanced CDs liegt der Datentrack in Sitzung 2).
        public var session: Int
        /// Startadresse in Sektoren ab 00:00:00 (LBA + 150).
        public var start: Int
        /// Datentrack statt Audio.
        public var isData: Bool
        /// Mit Pre-Emphasis aufgenommen (50/15 µs); beim Abspielen gehört ein De-Emphasis-Filter dazu.
        public var hasPreEmphasis: Bool

        public init(number: Int, session: Int = 1, start: Int, isData: Bool = false, hasPreEmphasis: Bool = false) {
            self.number = number
            self.session = session
            self.start = start
            self.isData = isData
            self.hasPreEmphasis = hasPreEmphasis
        }
    }

    /// Alle Titel nach Nummer, auch Datentracks.
    public var tracks: [Track]
    /// Lead-out je Sitzung in Sektoren ab 00:00:00 (LBA + 150).
    public var leadouts: [Int: Int]

    public init(tracks: [Track], leadouts: [Int: Int]) {
        self.tracks = tracks.sorted { $0.number < $1.number }
        self.leadouts = leadouts
    }

    /// Die Audiotitel in ihrer Reihenfolge.
    public var audioTracks: [Track] { tracks.filter { !$0.isData } }

    /// Länge eines Titels in Sektoren: bis zum nächsten Titel derselben Sitzung oder bis zu
    /// deren Lead-out. Pausen zwischen zwei Titeln zählen zum vorigen, wie in den Dateien des
    /// cddafs-Volumes.
    public func sectors(of track: Track) -> Int {
        let end = tracks.first { $0.number > track.number && $0.session == track.session }?.start
            ?? leadouts[track.session]
            ?? track.start
        return max(0, end - track.start)
    }

    /// Spielzeit eines Titels in Sekunden.
    public func duration(of track: Track) -> TimeInterval {
        Double(sectors(of: track)) / Double(cdSectorsPerSecond)
    }

    /// Spielzeit aller Audiotitel in Sekunden.
    public var audioDuration: TimeInterval {
        audioTracks.reduce(0) { $0 + duration(of: $1) }
    }

    public func track(_ number: Int) -> Track? {
        tracks.first { $0.number == number }
    }
}

public enum CDTOCError: Error, Equatable, LocalizedError {
    case unreadable(String)
    case noAudioTracks
    /// macOS lässt die App nicht auf Wechselmedien zugreifen (Datenschutz, „Dateien und Ordner“).
    case accessDenied

    public var errorDescription: String? {
        switch self {
        case .unreadable(let detail):
            return String(localized: "Das Inhaltsverzeichnis der CD lässt sich nicht lesen: \(detail)", bundle: .module)
        case .noAudioTracks:
            return String(localized: "Auf der CD sind keine Audiotitel.", bundle: .module)
        case .accessDenied:
            return String(localized: "macOS erlaubt keinen Zugriff auf die CD.", bundle: .module)
        }
    }

    /// Ein Lesefehler von Foundation, als `accessDenied`, wenn macOS den Zugriff verweigert hat.
    static func reading(_ error: Error) -> CDTOCError {
        let error = error as NSError
        let underlying = error.userInfo[NSUnderlyingErrorKey] as? NSError
        let denied = (error.domain == NSCocoaErrorDomain && error.code == NSFileReadNoPermissionError)
            || [error, underlying].contains { $0?.domain == NSPOSIXErrorDomain && [Int(EPERM), Int(EACCES)].contains($0?.code) }
        return denied ? .accessDenied : .unreadable(error.localizedDescription)
    }
}

extension CDTOC {
    /// Liest `.TOC.plist` eines cddafs-Volumes.
    public init(plist data: Data) throws {
        let object: Any
        do {
            object = try PropertyListSerialization.propertyList(from: data, format: nil)
        } catch {
            throw CDTOCError.unreadable(error.localizedDescription)
        }
        guard let root = object as? [String: Any] else { throw CDTOCError.unreadable("kein Dictionary") }
        // Die Rohdaten sind am genauesten; die Plist-Einträge sind daraus abgeleitet.
        if let raw = root["Format 0x02 TOC Data"] as? Data, let toc = try? CDTOC(fullTOC: raw), !toc.tracks.isEmpty {
            self = toc
            return
        }
        guard let sessions = root["Sessions"] as? [[String: Any]], !sessions.isEmpty else {
            throw CDTOCError.unreadable("„Sessions“ fehlt")
        }
        var tracks: [Track] = []
        var leadouts: [Int: Int] = [:]
        for session in sessions {
            let number = (session["Session Number"] as? Int) ?? 1
            if let leadout = session["Leadout Block"] as? Int { leadouts[number] = leadout }
            for entry in session["Track Array"] as? [[String: Any]] ?? [] {
                guard let point = entry["Point"] as? Int, (1...99).contains(point),
                      let start = entry["Start Block"] as? Int else { continue }
                tracks.append(Track(
                    number: point,
                    session: (entry["Session Number"] as? Int) ?? number,
                    start: start,
                    isData: (entry["Data"] as? Bool) ?? false,
                    hasPreEmphasis: (entry["Pre-Emphasis Enabled"] as? Bool) ?? false
                ))
            }
        }
        guard !tracks.isEmpty else { throw CDTOCError.unreadable("keine Titel") }
        self.init(tracks: tracks, leadouts: leadouts)
    }

    /// Liest die Rohdaten von `DKIOCCDREADTOC` mit Format 0x02 (Full TOC): zwei Bytes Länge,
    /// erste und letzte Sitzung, dann Deskriptoren zu 11 Bytes (Sitzung, ADR/Control, TNO, Point,
    /// Min, Sec, Frame, Zero, PMin, PSec, PFrame). Point 1…99 sind Titel, A2 das Lead-out der
    /// Sitzung. Control-Bit 2 kennzeichnet Daten, Bit 0 Pre-Emphasis.
    public init(fullTOC data: Data) throws {
        let bytes = [UInt8](data)
        guard bytes.count >= 4 else { throw CDTOCError.unreadable("zu kurz") }
        let length = Int(bytes[0]) << 8 | Int(bytes[1])
        let end = min(bytes.count, length + 2)
        var tracks: [Track] = []
        var leadouts: [Int: Int] = [:]
        var offset = 4
        while offset + 11 <= end {
            let session = Int(bytes[offset])
            let adr = bytes[offset + 1] >> 4
            let control = bytes[offset + 1] & 0x0F
            let point = bytes[offset + 3]
            let address = Self.sectors(minutes: bytes[offset + 8], seconds: bytes[offset + 9], frames: bytes[offset + 10])
            offset += 11
            guard adr == 1 else { continue }
            switch point {
            case 0x01...0x63:
                tracks.append(Track(number: Int(point), session: session, start: address,
                                    isData: control & 0x04 != 0, hasPreEmphasis: control & 0x01 != 0))
            case 0xA2:
                leadouts[session] = address
            default:
                break
            }
        }
        guard !tracks.isEmpty else { throw CDTOCError.unreadable("keine Titel") }
        self.init(tracks: tracks, leadouts: leadouts)
    }

    /// Minuten, Sekunden und Frames einer Adresse (binär, nicht BCD) als Sektoren ab 00:00:00.
    static func sectors(minutes: UInt8, seconds: UInt8, frames: UInt8) -> Int {
        (Int(minutes) * 60 + Int(seconds)) * cdSectorsPerSecond + Int(frames)
    }
}
