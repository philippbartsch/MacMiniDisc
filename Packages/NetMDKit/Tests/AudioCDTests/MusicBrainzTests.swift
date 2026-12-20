import Foundation
import Synchronization
import Testing
@testable import AudioCD

@Suite("MusicBrainz")
struct MusicBrainzTests {
    @Test("Disc-ID wie libdiscid und das Beispiel von MusicBrainz")
    func discID() {
        // Aus den Tests von libdiscid (dort auch FreeDB-ID 830abf0a).
        let libdiscid = MusicBrainzDisc(firstTrack: 1, lastTrack: 10, leadout: 206_535, offsets: [
            150, 18_901, 39_738, 59_557, 79_152, 100_126, 124_833, 147_278, 166_336, 182_560,
        ])
        #expect(libdiscid.id == "Wn8eRBtfLDfM0qjYPdxrz.Zjs_U-")

        // Beispiel aus „Disc ID Calculation“ von MusicBrainz.
        let example = MusicBrainzDisc(firstTrack: 1, lastTrack: 6, leadout: 95_462,
                                      offsets: [150, 15_363, 32_314, 46_592, 63_414, 80_489])
        #expect(example.id == "49HHV7Eb8UKF3aQiNmu1GR8vKTY-")
        #expect(example.tocParameter == "1+6+95462+150+15363+32314+46592+63414+80489")
    }

    @Test("Disc-ID der CD aus der Probe")
    func probeDisc() throws {
        let toc = try CDTOC(plist: Fixture.data("pornography-TOC.plist"))
        let disc = try #require(MusicBrainzDisc(toc: toc))
        #expect(disc.firstTrack == 1)
        #expect(disc.lastTrack == 8)
        #expect(disc.leadout == 195_183)
        #expect(disc.offsets.first == 183)
        #expect(disc.id == "2C4.gQytPP0NR5xMVmfVrosOsVM-")
    }

    @Test("Enhanced CD: Der Datentrack zählt nicht, Lead-out = sein Start − 11400")
    func enhancedCD() {
        let toc = CDTOC(tracks: [
            CDTOC.Track(number: 1, start: 150),
            CDTOC.Track(number: 2, start: 20_000),
            CDTOC.Track(number: 3, session: 2, start: 60_000, isData: true),
        ], leadouts: [1: 47_000, 2: 90_000])
        let disc = MusicBrainzDisc(toc: toc)
        #expect(disc == MusicBrainzDisc(firstTrack: 1, lastTrack: 2, leadout: 48_600, offsets: [150, 20_000]))
    }

    @Test("Adressen der Abfragen, mit „+“ zwischen den Werten")
    func urls() {
        let disc = MusicBrainzDisc(firstTrack: 1, lastTrack: 2, leadout: 30_000, offsets: [150, 15_000])
        #expect(MusicBrainzClient.url(for: disc, withTOC: false).absoluteString
            == "https://musicbrainz.org/ws/2/discid/\(disc.id)?inc=artist-credits+recordings&fmt=json")
        #expect(MusicBrainzClient.url(for: disc, withTOC: true).absoluteString
            == "https://musicbrainz.org/ws/2/discid/\(disc.id)?inc=artist-credits+recordings&fmt=json&cdstubs=no&toc=1+2+30000+150+15000")
        let request = MusicBrainzClient.request(MusicBrainzClient.url(for: disc, withTOC: false))
        #expect(request.value(forHTTPHeaderField: "User-Agent") == "MacMiniDisc")
        let other = MusicBrainzClient.request(MusicBrainzClient.url(for: disc, withTOC: false), contact: "ich@example.org")
        #expect(other.value(forHTTPHeaderField: "User-Agent") == "MacMiniDisc ( ich@example.org )")
    }

    @Test("User-Agent: Adresse aus den Einstellungen, ohne Leerzeichen, Klammern und Zeilenumbrüche")
    func userAgent() {
        #expect(MusicBrainzClient.userAgent(contact: "name@example.org") == "MacMiniDisc ( name@example.org )")
        #expect(MusicBrainzClient.userAgent(contact: "  ich@example.org\n") == "MacMiniDisc ( ich@example.org )")
        #expect(MusicBrainzClient.userAgent(contact: "a (b) @c\r\nX-Test: 1") == "MacMiniDisc ( ab@cX-Test:1 )")
        #expect(MusicBrainzClient.userAgent(contact: "") == "MacMiniDisc")
        #expect(MusicBrainzClient.userAgent(contact: " () ") == "MacMiniDisc")
    }

    @Test("Antwort für die CD der Probe: sechs Ausgaben von „Pornography“")
    func probeResponse() throws {
        let toc = try CDTOC(plist: Fixture.data("pornography-TOC.plist"))
        let disc = try #require(MusicBrainzDisc(toc: toc))
        let releases = try MusicBrainzResponse.releases(from: Fixture.data("musicbrainz-pornography.json"), disc: disc)
        #expect(releases.count == 6)
        let first = try #require(releases.first)
        #expect(first.title == "Pornography")
        #expect(first.artist == "The Cure")
        #expect(first.year == "1986")
        #expect(first.country == "XE")
        #expect(first.names.source == .musicBrainz)
        #expect(first.names.album == "Pornography")
        #expect(first.names.artist == "The Cure")
        #expect(first.names.tracks.count == 8)
        #expect(first.names.tracks[1] == CDNames.Track(title: "One Hundred Years"))
        #expect(first.names.tracks[8]?.title == "Pornography")
        // Fünf Ausgaben haben ein Cover im Archiv, die letzte nicht.
        #expect(releases.map(\.hasFrontCover) == [true, true, true, true, true, false])
    }

    @Test("Mehrere Medien: das mit der Disc-ID; Gäste beim Titel bleiben stehen")
    func mediumAndGuests() throws {
        let disc = MusicBrainzDisc(firstTrack: 1, lastTrack: 2, leadout: 30_000, offsets: [150, 15_000])
        let json = """
        {"releases": [{"id": "r1", "title": "Doppelalbum", "date": "1999-03", "country": "DE",
          "artist-credit": [{"name": "Anna", "joinphrase": " & "}, {"name": "Bert", "joinphrase": ""}],
          "media": [
            {"position": 1, "format": "CD", "track-count": 2, "discs": [{"id": "andere"}],
             "tracks": [{"position": 1, "title": "Falsch 1"}, {"position": 2, "title": "Falsch 2"}]},
            {"position": 2, "format": "CD", "track-count": 2, "discs": [{"id": "\(disc.id)"}],
             "tracks": [
               {"position": 1, "title": "Eins", "artist-credit": [{"name": "Anna", "joinphrase": " & "}, {"name": "Bert"}]},
               {"position": 2, "title": "Zwei", "artist-credit": [{"name": "Anna", "joinphrase": " feat. "}, {"name": "Clara"}]}
             ]}
          ]},
          {"id": "r2", "title": "Ohne passendes Medium", "media": [{"position": 1, "track-count": 5, "tracks": []}, {"position": 2, "track-count": 7}]}
        ]}
        """
        let releases = try MusicBrainzResponse.releases(from: Data(json.utf8), disc: disc)
        #expect(releases.map(\.id) == ["r1"])
        let release = try #require(releases.first)
        #expect(release.artist == "Anna & Bert")
        #expect(release.medium == 2)
        #expect(release.mediumCount == 2)
        #expect(release.year == "1999")
        #expect(release.names.tracks[1] == CDNames.Track(title: "Eins"))
        #expect(release.names.tracks[2] == CDNames.Track(title: "Zwei", artist: "Anna feat. Clara"))

        #expect(throws: MusicBrainzError.unreadable) {
            try MusicBrainzResponse.releases(from: Data("<html>".utf8), disc: disc)
        }
    }
}

/// Antwortet statt musicbrainz.org; merkt sich die Anfragen.
final class MusicBrainzStub: URLProtocol, @unchecked Sendable {
    struct Request: Sendable {
        var url: URL
        var userAgent: String?
        var time: ContinuousClock.Instant
    }

    static let state = Mutex<(requests: [Request], responses: [(Int, Data)])>(([], []))

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let (status, data) = Self.state.withLock { state in
            state.requests.append(Request(url: request.url!, userAgent: request.value(forHTTPHeaderField: "User-Agent"),
                                          time: ContinuousClock().now))
            return state.responses.isEmpty ? (500, Data()) : state.responses.removeFirst()
        }
        let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: "HTTP/1.1", headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: data)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

@Suite("MusicBrainz-Abfrage ohne Netz", .serialized)
struct MusicBrainzClientTests {
    @Test("Unbekannte ID: zweite Anfrage mit toc, Abstand mindestens das Intervall, danach aus dem Zwischenspeicher")
    func lookupWithFallbackAndCache() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "MusicBrainzTests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [MusicBrainzStub.self]
        let session = URLSession(configuration: configuration)
        let toc = try CDTOC(plist: Fixture.data("pornography-TOC.plist"))
        let disc = try #require(MusicBrainzDisc(toc: toc))
        let fixture = try Fixture.data("musicbrainz-pornography.json")
        MusicBrainzStub.state.withLock { $0 = ([], [(404, Data(#"{"error": "Not Found"}"#.utf8)), (200, fixture)]) }

        let client = MusicBrainzClient(session: session, cacheFolder: folder, minimumInterval: .milliseconds(300))
        let releases = try await client.releases(for: disc)
        #expect(releases.count == 6)

        let requests = MusicBrainzStub.state.withLock { $0.requests }
        #expect(requests.count == 2)
        #expect(requests.allSatisfy { $0.userAgent == "MacMiniDisc" })
        #expect(requests.first?.url.query()?.contains("toc=") == false)
        #expect(requests.last?.url.query()?.contains("toc=1+8+195183+183+30203") == true)
        if requests.count == 2 {
            #expect(requests[1].time - requests[0].time >= .milliseconds(290))
        }
        #expect(FileManager.default.fileExists(atPath: folder.appending(path: "\(disc.id).json").path(percentEncoded: false)))

        // Beim nächsten Mal ohne Netz.
        let again = try await MusicBrainzClient(session: session, cacheFolder: folder).releases(for: disc)
        #expect(again == releases)
        #expect(MusicBrainzStub.state.withLock { $0.requests.count } == 2)
    }

    @Test("Überlastet (503): ein zweiter Versuch, danach der Fehler")
    func busy() async throws {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [MusicBrainzStub.self]
        let session = URLSession(configuration: configuration)
        let disc = MusicBrainzDisc(firstTrack: 1, lastTrack: 2, leadout: 30_000, offsets: [150, 15_000])
        let busy = Data(#"{"error": "busy"}"#.utf8)
        MusicBrainzStub.state.withLock { $0 = ([], [(503, busy), (503, busy)]) }
        let client = MusicBrainzClient(session: session, cacheFolder: nil, minimumInterval: .milliseconds(10))
        await #expect(throws: MusicBrainzError.http(503)) {
            try await client.releases(for: disc)
        }
        #expect(MusicBrainzStub.state.withLock { $0.requests.count } == 2)
    }

    @Test("Cover: 404 heißt keins, ein Bild kommt in den Zwischenspeicher, keine MBID fragt nichts")
    func cover() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "CoverArtTests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [MusicBrainzStub.self]
        let session = URLSession(configuration: configuration)
        // Ein Pixel als PNG.
        let image = try #require(Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg=="))
        MusicBrainzStub.state.withLock {
            $0 = ([], [(404, Data("Not Found".utf8)), (200, image), (200, Data("<html>".utf8))])
        }
        let client = CoverArtClient(session: session, cacheFolder: folder)
        let none = "25766317-c3ab-4ce1-ac69-3c291be5fac5"
        let some = "79f7a02d-e3e0-3f93-a2e5-8eb128171040"

        #expect(try await client.frontCover(release: none) == nil)
        #expect(try await client.frontCover(release: some.uppercased(), contact: "ich@example.org") == image)
        #expect(try await client.frontCover(release: "demo-1") == nil)
        let requests = MusicBrainzStub.state.withLock { $0.requests }
        #expect(requests.map(\.url.absoluteString) == [
            "https://coverartarchive.org/release/\(none)/front-500",
            "https://coverartarchive.org/release/\(some)/front-500",
        ])
        #expect(requests.map(\.userAgent) == ["MacMiniDisc", "MacMiniDisc ( ich@example.org )"])
        #expect(FileManager.default.fileExists(atPath: folder.appending(path: "\(some)-front-500.jpg").path(percentEncoded: false)))

        // Beim nächsten Mal ohne Netz, auch mit einem neuen Client.
        #expect(try await CoverArtClient(session: session, cacheFolder: folder).frontCover(release: some) == image)
        #expect(MusicBrainzStub.state.withLock { $0.requests.count } == 2)

        // Eine Fehlerseite statt eines Bildes gilt nicht und kommt nicht in den Zwischenspeicher.
        let other = "6f45842b-cc3e-4d97-b386-1118495a4c48"
        await #expect(throws: MusicBrainzError.unreadable) {
            try await client.frontCover(release: other)
        }
        #expect(!FileManager.default.fileExists(atPath: folder.appending(path: "\(other)-front-500.jpg").path(percentEncoded: false)))
    }

    @Test("Cover groß: eigene Anfrage und eigene Datei, das kleine bleibt")
    func largeCover() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "CoverArtTests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [MusicBrainzStub.self]
        let session = URLSession(configuration: configuration)
        let small = try #require(Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg=="))
        // Zwei Pixel breit, damit sich die Bilder unterscheiden.
        let large = try #require(Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAIAAAABCAYAAAD0In+KAAAADklEQVR4nGP4z8DwH4QBEfcD/ePF9e8AAAAASUVORK5CYII="))
        #expect(CoverArtClient.isImage(large))
        MusicBrainzStub.state.withLock { $0 = ([], [(200, small), (200, large)]) }
        let client = CoverArtClient(session: session, cacheFolder: folder)
        let some = "79f7a02d-e3e0-3f93-a2e5-8eb128171040"

        #expect(try await client.frontCover(release: some) == small)
        #expect(try await client.frontCover(release: some, size: .large) == large)
        #expect(try await client.frontCover(release: some) == small)
        #expect(try await client.frontCover(release: some, size: .large) == large)
        #expect(MusicBrainzStub.state.withLock { $0.requests.map(\.url.absoluteString) } == [
            "https://coverartarchive.org/release/\(some)/front-500",
            "https://coverartarchive.org/release/\(some)/front-1200",
        ])
        #expect(FileManager.default.fileExists(atPath: folder.appending(path: "\(some)-front-1200.jpg").path(percentEncoded: false)))
    }
}
