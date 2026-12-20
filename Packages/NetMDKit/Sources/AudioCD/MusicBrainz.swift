// Namen einer Audio-CD von MusicBrainz (musicbrainz.org), gefunden über die Disc-ID.
//
// Disc-ID: SHA-1 über den Text aus erstem und letztem Titel (je 2 Hex-Ziffern), Lead-out und 99
// Startadressen (je 8 Hex-Ziffern, Großbuchstaben, unbenutzte 0), alle in Sektoren ab 00:00:00
// (LBA + 150). Das Ergebnis in Base64, mit „.“, „_“ und „-“ statt „+“, „/“ und „=“.
// Datentracks am Ende (Enhanced CD, zweite Sitzung) zählen nicht; als Lead-out gilt dann der Start
// des Datentracks minus 11400 Sektoren (Lead-out und Lead-in zwischen den Sitzungen).
//
// Abfrage: GET /ws/2/discid/<ID>?inc=artist-credits+recordings&fmt=json; kennt MusicBrainz die
// ID nicht, noch einmal mit `toc=` (erster, letzter Titel, Lead-out, Startadressen), dann sucht
// MusicBrainz Ausgaben mit passenden Titellängen. Höchstens eine Anfrage pro Sekunde, mit eigenem
// User-Agent samt Kontaktadresse aus den Einstellungen, wie MusicBrainz es verlangt (ohne Adresse nur
// „MacMiniDisc“). Gesendet wird nur die Disc-ID bzw.
// das Inhaltsverzeichnis. Ob eine Ausgabe ein Cover hat, steht in derselben Antwort
// („cover-art-archive“), das Bild selbst holt `CoverArtClient`.

import CryptoKit
import Foundation

/// Disc-ID und Inhaltsverzeichnis für MusicBrainz.
public struct MusicBrainzDisc: Sendable, Equatable {
    public var firstTrack: Int
    public var lastTrack: Int
    /// Lead-out in Sektoren ab 00:00:00.
    public var leadout: Int
    /// Startadressen der Titel `firstTrack…lastTrack` in Sektoren ab 00:00:00.
    public var offsets: [Int]

    public init(firstTrack: Int, lastTrack: Int, leadout: Int, offsets: [Int]) {
        self.firstTrack = firstTrack
        self.lastTrack = lastTrack
        self.leadout = leadout
        self.offsets = offsets
    }

    /// Aus dem Inhaltsverzeichnis; `nil` ohne Audiotitel.
    public init?(toc: CDTOC) {
        guard let first = toc.tracks.first, let lastAudio = toc.audioTracks.last else { return nil }
        let included = toc.tracks.filter { $0.number <= lastAudio.number }
        let leadout: Int
        if let data = toc.tracks.first(where: { $0.number > lastAudio.number && $0.isData }) {
            leadout = data.start - 11_400
        } else if let end = toc.leadouts[lastAudio.session] {
            leadout = end
        } else {
            return nil
        }
        self.init(firstTrack: first.number, lastTrack: lastAudio.number, leadout: leadout,
                  offsets: included.map(\.start))
    }

    /// Die Disc-ID, 28 Zeichen.
    public var id: String {
        var text = String(format: "%02X%02X%08X", firstTrack, lastTrack, leadout)
        for index in 0..<99 {
            text += String(format: "%08X", index < offsets.count ? offsets[index] : 0)
        }
        let digest = Insecure.SHA1.hash(data: Data(text.utf8))
        return Data(digest).base64EncodedString()
            .replacingOccurrences(of: "+", with: ".")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "-")
    }

    /// Für den Parameter `toc`: „1+8+195183+183+30203+…“.
    public var tocParameter: String {
        ([firstTrack, lastTrack, leadout] + offsets).map(String.init).joined(separator: "+")
    }
}

/// Eine Ausgabe (Release) bei MusicBrainz mit den Namen für die CD.
public struct MusicBrainzRelease: Sendable, Equatable, Identifiable {
    public var id: String
    public var title: String
    public var artist: String
    /// Erscheinungsdatum, wie MusicBrainz es kennt („1982“, „1982-05-04“); leer, wenn unbekannt.
    public var date: String
    /// Land als ISO-Code („GB“, „XE“); leer, wenn unbekannt.
    public var country: String
    /// Medium der CD, falls die Ausgabe mehrere hat (z. B. „CD 2 von 2“).
    public var medium: Int
    public var mediumCount: Int
    public var names: CDNames
    /// Das Cover Art Archive hat ein Bild der Vorderseite.
    public var hasFrontCover: Bool

    public init(id: String, title: String, artist: String, date: String = "", country: String = "",
                medium: Int = 1, mediumCount: Int = 1, names: CDNames, hasFrontCover: Bool = false) {
        self.id = id
        self.title = title
        self.artist = artist
        self.date = date
        self.country = country
        self.medium = medium
        self.mediumCount = mediumCount
        self.names = names
        self.hasFrontCover = hasFrontCover
    }

    /// Jahr aus dem Datum.
    public var year: String { String(date.prefix(4)) }
}

public enum MusicBrainzError: Error, Equatable, LocalizedError {
    case http(Int)
    case unreadable

    public var errorDescription: String? {
        switch self {
        case .http(503):
            return String(localized: "MusicBrainz ist gerade überlastet. Später noch einmal versuchen.", bundle: .module)
        case .http(let status):
            return String(localized: "MusicBrainz antwortet mit Fehler \(status).", bundle: .module)
        case .unreadable:
            return String(localized: "Die Antwort von MusicBrainz lässt sich nicht lesen.", bundle: .module)
        }
    }
}

// MARK: - Antwort

/// Liest die JSON-Antwort einer `discid`-Abfrage (mit oder ohne `toc`).
public enum MusicBrainzResponse {
    struct Root: Decodable {
        var releases: [Release]?
    }

    struct Release: Decodable {
        var id: String
        var title: String
        var date: String?
        var country: String?
        var artistCredit: [Credit]?
        var media: [Medium]?
        var coverArtArchive: CoverArt?

        enum CodingKeys: String, CodingKey {
            case id, title, date, country, media
            case artistCredit = "artist-credit"
            case coverArtArchive = "cover-art-archive"
        }
    }

    struct CoverArt: Decodable {
        var front: Bool?
    }

    struct Credit: Decodable {
        var name: String
        var joinphrase: String?
    }

    struct Medium: Decodable {
        var position: Int?
        var format: String?
        var trackCount: Int?
        var discs: [Disc]?
        var tracks: [Track]?

        enum CodingKeys: String, CodingKey {
            case position, format, discs, tracks
            case trackCount = "track-count"
        }
    }

    struct Disc: Decodable {
        var id: String
    }

    struct Track: Decodable {
        var position: Int?
        var title: String
        var artistCredit: [Credit]?

        enum CodingKeys: String, CodingKey {
            case position, title
            case artistCredit = "artist-credit"
        }
    }

    static func name(_ credits: [Credit]?) -> String {
        (credits ?? []).map { $0.name + ($0.joinphrase ?? "") }.joined().trimmingCharacters(in: .whitespaces)
    }

    /// Die Ausgaben mit den Namen für die CD. `disc` wählt bei mehreren Medien das passende: das
    /// mit dieser Disc-ID, sonst das erste CD-Medium mit gleich vielen Titeln.
    public static func releases(from data: Data, disc: MusicBrainzDisc) throws -> [MusicBrainzRelease] {
        let root: Root
        do {
            root = try JSONDecoder().decode(Root.self, from: data)
        } catch {
            throw MusicBrainzError.unreadable
        }
        let id = disc.id
        let trackCount = disc.lastTrack - disc.firstTrack + 1
        return (root.releases ?? []).compactMap { release in
            let media = release.media ?? []
            guard let medium = media.first(where: { $0.discs?.contains { $0.id == id } == true })
                ?? media.first(where: { ($0.format ?? "").contains("CD") && ($0.trackCount ?? $0.tracks?.count) == trackCount })
                ?? media.first(where: { ($0.trackCount ?? $0.tracks?.count) == trackCount })
                ?? (media.count == 1 ? media.first : nil)
            else { return nil }
            let artist = name(release.artistCredit)
            var tracks: [Int: CDNames.Track] = [:]
            for (index, track) in (medium.tracks ?? []).enumerated() {
                let number = disc.firstTrack + (track.position ?? index + 1) - 1
                let trackArtist = name(track.artistCredit)
                tracks[number] = CDNames.Track(title: track.title, artist: trackArtist == artist ? "" : trackArtist)
            }
            let names = CDNames(album: release.title, artist: artist, tracks: tracks, source: .musicBrainz)
            return MusicBrainzRelease(id: release.id, title: release.title, artist: artist,
                                      date: release.date ?? "", country: release.country ?? "",
                                      medium: medium.position ?? 1, mediumCount: max(media.count, 1), names: names,
                                      hasFrontCover: release.coverArtArchive?.front == true)
        }
    }
}

// MARK: - Abfrage

/// Fragt MusicBrainz nach den Ausgaben einer CD, höchstens einmal pro Sekunde, und merkt sich
/// gefundene Antworten je Disc-ID im Ordner `cacheFolder`.
public actor MusicBrainzClient {
    public static let server = URL(string: "https://musicbrainz.org/ws/2/")!

    private let session: URLSession
    private let cacheFolder: URL?
    private let minimumInterval: Duration
    private var lastRequest: ContinuousClock.Instant?

    public init(session: URLSession = .shared, cacheFolder: URL?, minimumInterval: Duration = .seconds(1)) {
        self.session = session
        self.cacheFolder = cacheFolder
        self.minimumInterval = minimumInterval
    }

    /// „MacMiniDisc ( name@example.org )“: ohne Versionsnummer, mit der Adresse aus
    /// den Einstellungen als Kontakt für MusicBrainz. Von der Adresse bleiben nur druckbare ASCII-Zeichen ohne Leerzeichen
    /// und Klammern; bleibt nichts, heißt es nur „MacMiniDisc“.
    public static func userAgent(contact: String) -> String {
        let address = String(String.UnicodeScalarView(contact.unicodeScalars.filter {
            (0x21...0x7E).contains($0.value) && $0 != "(" && $0 != ")"
        }))
        return address.isEmpty ? "MacMiniDisc" : "MacMiniDisc ( \(address) )"
    }

    /// Die Ausgaben zur CD; leer, wenn MusicBrainz sie nicht kennt. `contact`: Adresse für den
    /// User-Agent, leer für keine.
    public func releases(for disc: MusicBrainzDisc, contact: String = "") async throws -> [MusicBrainzRelease] {
        let id = disc.id
        if let cached = cachedResponse(id), let releases = try? MusicBrainzResponse.releases(from: cached, disc: disc),
           !releases.isEmpty {
            cdLog.info("MusicBrainz \(id, privacy: .public): aus dem Zwischenspeicher, \(releases.count, privacy: .public) Ausgaben")
            return releases
        }
        for withTOC in [false, true] {
            guard let data = try await fetch(Self.url(for: disc, withTOC: withTOC), contact: contact) else { continue }
            let releases = try MusicBrainzResponse.releases(from: data, disc: disc)
            cdLog.info("MusicBrainz \(id, privacy: .public)\(withTOC ? " mit toc" : "", privacy: .public): \(releases.count, privacy: .public) Ausgaben")
            if !releases.isEmpty {
                store(data, for: id)
                return releases
            }
        }
        return []
    }

    static func url(for disc: MusicBrainzDisc, withTOC: Bool) -> URL {
        var components = URLComponents(url: server.appending(path: "discid/\(disc.id)"), resolvingAgainstBaseURL: false)!
        // „+“ trennt bei MusicBrainz die Werte und bleibt deshalb unkodiert.
        var query = "inc=artist-credits+recordings&fmt=json"
        if withTOC { query += "&cdstubs=no&toc=\(disc.tocParameter)" }
        components.percentEncodedQuery = query
        return components.url!
    }

    static func request(_ url: URL, contact: String = "") -> URLRequest {
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
        request.setValue(userAgent(contact: contact), forHTTPHeaderField: "User-Agent")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        return request
    }

    /// Antwort oder `nil` bei 404 (nicht gefunden). Bei 503 (überlastet oder zu viele Anfragen)
    /// noch ein Versuch nach einer Pause.
    private func fetch(_ url: URL, contact: String) async throws -> Data? {
        for attempt in 0..<2 {
            let clock = ContinuousClock()
            if let lastRequest {
                let pause = attempt == 0 ? minimumInterval : minimumInterval * 3
                let next = lastRequest.advanced(by: pause)
                if next > clock.now { try await Task.sleep(until: next, clock: clock) }
            }
            lastRequest = clock.now
            let (data, response) = try await session.data(for: Self.request(url, contact: contact))
            // Der Abstand zählt ab der Antwort: So kommen auch bei langsamer Leitung nie zwei
            // Anfragen schneller als im Intervall bei MusicBrainz an.
            lastRequest = clock.now
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            switch status {
            case 200: return data
            case 404: return nil
            case 503 where attempt == 0:
                cdLog.info("MusicBrainz überlastet, noch ein Versuch")
                continue
            default: throw MusicBrainzError.http(status)
            }
        }
        return nil
    }

    private func cacheURL(_ id: String) -> URL? {
        cacheFolder?.appending(path: "\(id).json")
    }

    private func cachedResponse(_ id: String) -> Data? {
        cacheURL(id).flatMap { try? Data(contentsOf: $0) }
    }

    private func store(_ data: Data, for id: String) {
        guard let folder = cacheFolder, let url = cacheURL(id) else { return }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? data.write(to: url, options: .atomic)
    }
}
