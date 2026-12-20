// Cover einer Ausgabe aus dem Cover Art Archive (coverartarchive.org), dem Bildarchiv von
// MusicBrainz beim Internet Archive.
//
// Abfrage: GET /release/<MBID>/front-500 leitet zum Bild beim Internet Archive weiter (JPEG, 500
// Pixel breit; `front-1200` für die vergrößerte Ansicht); 404, wenn die Ausgabe kein Bild der
// Vorderseite hat. Ob sie eines hat, steht schon
// in der Antwort von MusicBrainz (`MusicBrainzRelease.hasFrontCover`). Das Archiv begrenzt die
// Anfragen nicht; der User-Agent ist trotzdem derselbe wie bei MusicBrainz, mit der Kontaktadresse,
// falls eine eingetragen ist.

import Foundation
import ImageIO

/// Größe des Covers: die Seitenlänge in Pixeln, wie das Archiv sie vorrechnet.
public enum CoverSize: Int, Sendable {
    /// Für den Kopf der CD-Seite.
    case medium = 500
    /// Für die vergrößerte Ansicht.
    case large = 1200
}

/// Holt das Cover einer Ausgabe und merkt es sich je Ausgabe und Größe im Ordner `cacheFolder`.
public actor CoverArtClient {
    public static let server = URL(string: "https://coverartarchive.org/")!

    private let session: URLSession
    private let cacheFolder: URL?

    public init(session: URLSession = .shared, cacheFolder: URL?) {
        self.session = session
        self.cacheFolder = cacheFolder
    }

    /// Das Bild der Vorderseite der Ausgabe `release` (MBID), 500 oder 1200 Pixel; `nil`, wenn das
    /// Archiv keines hat oder `release` keine MBID ist. `contact`: Adresse für den User-Agent, leer
    /// für keine.
    public func frontCover(release: String, size: CoverSize = .medium, contact: String = "") async throws -> Data? {
        // Die MBID landet im Dateinamen: nur eine echte UUID, klein geschrieben wie bei MusicBrainz.
        guard let uuid = UUID(uuidString: release) else { return nil }
        let id = uuid.uuidString.lowercased()
        if let url = cacheURL(id, size: size), let cached = try? Data(contentsOf: url), Self.isImage(cached) {
            cdLog.info("Cover \(id, privacy: .public) (\(size.rawValue, privacy: .public)): aus dem Zwischenspeicher")
            return cached
        }
        let (data, response) = try await session.data(for: Self.request(release: id, size: size, contact: contact))
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        switch status {
        case 200:
            guard Self.isImage(data) else { throw MusicBrainzError.unreadable }
            cdLog.info("Cover \(id, privacy: .public) (\(size.rawValue, privacy: .public)): \(data.count, privacy: .public) Bytes")
            store(data, for: id, size: size)
            return data
        case 404:
            cdLog.info("Cover \(id, privacy: .public): keins im Archiv")
            return nil
        default:
            throw MusicBrainzError.http(status)
        }
    }

    static func url(release: String, size: CoverSize = .medium) -> URL {
        server.appending(path: "release/\(release)/front-\(size.rawValue)")
    }

    static func request(release: String, size: CoverSize = .medium, contact: String) -> URLRequest {
        var request = URLRequest(url: url(release: release, size: size), cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 30)
        request.setValue(MusicBrainzClient.userAgent(contact: contact), forHTTPHeaderField: "User-Agent")
        return request
    }

    /// Ein Bild, das macOS lesen kann (keine Fehlerseite).
    static func isImage(_ data: Data) -> Bool {
        guard !data.isEmpty, let source = CGImageSourceCreateWithData(data as CFData, nil) else { return false }
        return CGImageSourceGetCount(source) > 0
    }

    private func cacheURL(_ id: String, size: CoverSize) -> URL? {
        cacheFolder?.appending(path: "\(id)-front-\(size.rawValue).jpg")
    }

    private func store(_ data: Data, for id: String, size: CoverSize) {
        guard let folder = cacheFolder, let url = cacheURL(id, size: size) else { return }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? data.write(to: url, options: .atomic)
    }
}
