import Foundation
import Synchronization
import Testing
@testable import AudioCD

/// Titel im Zwischenspeicher: erneut einreihen, ohne die CD zu lesen, mit Grenzen wie beim
/// Einlesen in einem Zug.
@Suite("Zwischenspeicher der eingelesenen Titel")
struct CDCacheTests {
    /// Eine CD mit fünf Titeln, deren Samples ihre Position verraten.
    struct Disc {
        let cd: TestCD
        let lengths = [100_000, 33_333, 70_001, 12_345, 54_321]
        let sources: [URL]

        init() throws {
            cd = try TestCD()
            var start = 0
            var sources: [URL] = []
            for (index, length) in lengths.enumerated() {
                sources.append(try cd.aiff("\(index + 1).aiff", samples: TestCD.samples(length, from: start)))
                start += length
            }
            self.sources = sources
        }

        func source(_ number: Int) -> URL { sources[number - 1] }
    }

    /// Reiht `numbers` ein. `cache`: schon eingelesene Titel (Nummer → Datei, Samples); fehlende
    /// werden in `folder` eingelesen. Liefert die Samples der Abschnitte und die gelesenen Titel.
    func run(_ disc: Disc, _ numbers: [Int], alignment: Int, folder: String,
             cache: [Int: CDImportedTrack] = [:], readable: Bool = true) async throws
        -> (sections: [[Int16]], read: [Int], raw: [Int: CDImportedTrack]) {
        let base = disc.cd.folder.appending(path: folder)
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        let jobs = numbers.map { number in
            CDImportTrack(number: number,
                          source: readable ? disc.source(number) : base.appending(path: "fehlt-\(number).aiff"),
                          cacheFile: cache[number]?.url ?? base.appending(path: "\(number).cache.wav"),
                          cachedSampleCount: cache[number]?.sampleCount,
                          destination: base.appending(path: "\(number)-\(UUID().uuidString).wav"))
        }
        let read = Mutex<[CDImportedTrack]>([])
        let sections = try await CDImporter.importTracks(jobs, alignment: alignment, trackRead: { raw in
            read.withLock { $0.append(raw) }
        })
        let raw = read.withLock { $0 }
        return (try sections.map { try TestCD.wavSamples($0.url) }, raw.map(\.number),
                Dictionary(uniqueKeysWithValues: raw.map { ($0.number, $0) }))
    }

    @Test("Aus dem Zwischenspeicher dieselben Abschnitte wie von der CD, ohne sie zu lesen, in jedem Modus",
          arguments: [512, 1024, 2048])
    func sameSections(_ alignment: Int) async throws {
        let disc = try Disc()
        defer { disc.cd.cleanUp() }
        // Einmal die ganze CD in SP einlesen.
        let first = try await run(disc, [1, 2, 3, 4, 5], alignment: 512, folder: "cache")
        #expect(first.read == [1, 2, 3, 4, 5])
        // Unverändert im Zwischenspeicher: genau die Titel der CD.
        var start = 0
        for (number, length) in zip(1...5, disc.lengths) {
            let raw = try #require(first.raw[number])
            #expect(raw.sampleCount == length)
            #expect(try TestCD.wavSamples(raw.url) == TestCD.samples(length, from: start))
            start += length
        }
        // Jede Auswahl erneut, im Modus `alignment`: Die CD ist nicht mehr lesbar, die Abschnitte
        // gleichen denen beim Einlesen in einem Zug.
        for numbers in [[1, 2, 3, 4, 5], [2, 3], [1, 3, 4], [4, 5], [3], [2, 3, 4, 5]] {
            let reference = try await run(disc, numbers, alignment: alignment, folder: "ref-\(numbers.map(String.init).joined(separator: "_"))")
            let again = try await run(disc, numbers, alignment: alignment, folder: "again-\(numbers.map(String.init).joined(separator: "_"))",
                                      cache: first.raw, readable: false)
            #expect(again.read.isEmpty)
            #expect(again.sections == reference.sections, "\(numbers)")
        }
    }

    @Test("Teils im Zwischenspeicher, teils von der CD: nur die fehlenden Titel werden gelesen")
    func mixed() async throws {
        let disc = try Disc()
        defer { disc.cd.cleanUp() }
        let some = try await run(disc, [2, 4], alignment: 2048, folder: "cache")
        #expect(some.read == [2, 4])
        let reference = try await run(disc, [1, 2, 3, 4], alignment: 1024, folder: "ref")
        let mixed = try await run(disc, [1, 2, 3, 4], alignment: 1024, folder: "mixed", cache: some.raw)
        #expect(mixed.read == [1, 3])
        #expect(mixed.sections == reference.sections)
        // Zusammen genau die Titel 1 bis 4, nur das Ende ist nicht ausgerichtet.
        let all = mixed.sections.flatMap { $0 }
        #expect(all == TestCD.samples(disc.lengths.prefix(4).reduce(0, +)))
        for section in mixed.sections.dropLast() { #expect((section.count / 2) % 1024 == 0) }
    }

    @Test("Ohne Ausrichtung ist der Abschnitt eine Kopie des Titels im Zwischenspeicher")
    func plainCopy() async throws {
        let disc = try Disc()
        defer { disc.cd.cleanUp() }
        let first = try await run(disc, [3], alignment: 2048, folder: "cache")
        let again = try await run(disc, [3], alignment: 2048, folder: "again", cache: first.raw, readable: false)
        #expect(again.sections == [try TestCD.wavSamples(try #require(first.raw[3]).url)])
    }

    @Test("Pre-Emphasis: ein Titel allein gelesen gleicht dem im Strom gelesenen")
    func emphasisAlone() async throws {
        let cd = try TestCD()
        defer { cd.cleanUp() }
        // Ein durchgehender Ton über drei Titel: An jeder Grenze steckt Signal im Filter.
        func samples(_ data: Data) -> [Int16] { data.withUnsafeBytes { Array($0.bindMemory(to: Int16.self)) } }
        let tone = samples(GaplessTests.sine(6_000, amplitude: 16_000, count: 60_000))
        let lengths = [25_000, 20_000, 15_000]
        var sources: [URL] = []
        var offset = 0
        for (index, length) in lengths.enumerated() {
            sources.append(try cd.aiff("\(index + 1).aiff", samples: Array(tone[(2 * offset)..<(2 * (offset + length))])))
            offset += length
        }
        func job(_ number: Int, _ folder: String, primed: Bool = true) -> CDImportTrack {
            CDImportTrack(number: number, source: sources[number - 1],
                          cacheFile: cd.folder.appending(path: "\(folder)-\(number).cache.wav"),
                          destination: cd.folder.appending(path: "\(folder)-\(number).wav"), hasPreEmphasis: true,
                          previousSource: primed && number > 1 ? sources[number - 2] : nil)
        }
        let stream = try await CDImporter.importTracks([job(1, "strom"), job(2, "strom"), job(3, "strom")])
        let streamed = try stream.map { try TestCD.wavSamples($0.url) }
        // Wie ein durchgehender Filter.
        var expected = tone.withUnsafeBytes { Data($0) }
        var filter = DeEmphasis()
        filter.process(&expected)
        #expect(streamed.flatMap { $0 } == samples(expected))

        // Titel 3 allein, dann Titel 2 allein: gleich wie im Strom.
        let three = try await CDImporter.importTracks([job(3, "allein")])
        #expect(try TestCD.wavSamples(three[0].url) == streamed[2])
        let two = try await CDImporter.importTracks([job(2, "allein")])
        #expect(try TestCD.wavSamples(two[0].url) == streamed[1])
        // Ohne das Ende des Vorgängers stimmte der Anfang nicht.
        let fresh = try await CDImporter.importTracks([job(2, "frisch", primed: false)])
        #expect(try TestCD.wavSamples(fresh[0].url) != streamed[1])
    }
}
