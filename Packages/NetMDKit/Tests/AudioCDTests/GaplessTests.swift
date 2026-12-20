import Foundation
import Testing
@testable import AudioCD

@Suite("Lückenlos und De-Emphasis")
struct GaplessTests {
    /// Liest die Titel ein und gibt die Samples je Datei zurück.
    func run(_ cd: TestCD, _ tracks: [(number: Int, samples: [Int16], preEmphasis: Bool)], alignment: Int) async throws
        -> [[Int16]] {
        let jobs = try tracks.map { track in
            CDImportTrack(number: track.number,
                          source: try cd.aiff("\(track.number).aiff", samples: track.samples),
                          cacheFile: cd.folder.appending(path: "\(track.number).cache.wav"),
                          destination: cd.folder.appending(path: "\(track.number).wav"),
                          hasPreEmphasis: track.preEmphasis)
        }
        let result = try await CDImporter.importTracks(jobs, alignment: alignment)
        let files = try jobs.map { try TestCD.wavSamples($0.destination) }
        #expect(result.map(\.sampleCount) == files.map { $0.count / 2 })
        return files
    }

    @Test("Aufeinanderfolgende Titel: Grenzen auf Vielfachen der Sound Group, kein Sample geht verloren",
          arguments: [512, 1024, 2048])
    func boundaries(_ alignment: Int) async throws {
        let cd = try TestCD()
        defer { cd.cleanUp() }
        let lengths = [100_000, 33_333, 70_001, 12_345]
        var start = 0
        let tracks = lengths.enumerated().map { index, length in
            defer { start += length }
            return (number: index + 1, samples: TestCD.samples(length, from: start), preEmphasis: false)
        }
        let files = try await run(cd, tracks, alignment: alignment)
        // Zusammen genau der Strom der CD, in derselben Reihenfolge.
        #expect(files.flatMap { $0 } == tracks.flatMap(\.samples))
        // Jede Grenze auf einem Vielfachen, nur der letzte Titel nicht.
        for file in files.dropLast() {
            #expect((file.count / 2) % alignment == 0)
        }
        // Jede Grenze rückt um weniger als eine Sound Group nach vorn.
        var original = 0
        var aligned = 0
        for (file, length) in zip(files, lengths).dropLast() {
            original += length
            aligned += file.count / 2
            #expect(aligned <= original && original - aligned < alignment)
        }
    }

    @Test("Nicht aufeinanderfolgende Titel bleiben, wie sie sind; nur Folgen werden ausgerichtet")
    func runs() async throws {
        let cd = try TestCD()
        defer { cd.cleanUp() }
        let one = TestCD.samples(10_000)
        let two = TestCD.samples(7_777, from: 10_000)
        let four = TestCD.samples(5_000, from: 30_000)
        let files = try await run(cd, [(1, one, false), (2, two, false), (4, four, false)], alignment: 1024)
        #expect(files[0].count / 2 == 9 * 1024)
        let carried: [Int16] = Array(one.suffix(2 * (10_000 - 9 * 1024)))
        #expect(files[1] == carried + two)
        #expect(files[2] == four)
        let total = files.map(\.count).reduce(0, +)
        #expect(total == 2 * (10_000 + 7_777 + 5_000))
    }

    @Test("Ohne Ausrichtung bitgleich wie bisher")
    func noAlignment() async throws {
        let cd = try TestCD()
        defer { cd.cleanUp() }
        let one = TestCD.samples(10_000)
        let two = TestCD.samples(7_777, from: 10_000)
        let files = try await run(cd, [(1, one, false), (2, two, false)], alignment: 1)
        #expect(files == [one, two])
    }

    @Test("Frequenzgang: höchstens 0,1 dB neben dem analogen Vorbild 50/15 µs")
    func response() {
        #expect(abs(DeEmphasis.response(at: 0)) < 0.001)
        for frequency in stride(from: 20.0, through: 20_000, by: 10) {
            let difference = DeEmphasis.response(at: frequency) - DeEmphasis.analogResponse(at: frequency)
            #expect(abs(difference) < 0.1, "\(frequency) Hz: \(difference) dB")
        }
        // Eckpunkte des Vorbilds.
        #expect(abs(DeEmphasis.analogResponse(at: 1_000) - -0.37) < 0.01)
        #expect(abs(DeEmphasis.analogResponse(at: 10_000) - -7.60) < 0.01)
        #expect(abs(DeEmphasis.analogResponse(at: 20_000) - -9.49) < 0.01)
    }

    /// Sinus als 16-Bit-Stereo, links und rechts gleich.
    static func sine(_ frequency: Double, amplitude: Double, count: Int) -> Data {
        var samples = [Int16]()
        samples.reserveCapacity(count * 2)
        for n in 0..<count {
            let value = Int16((amplitude * sin(2 * .pi * frequency * Double(n) / 44_100)).rounded())
            samples += [value, value]
        }
        return samples.withUnsafeBytes { Data($0) }
    }

    static func rms(_ data: Data, channel: Int, skipping: Int) -> Double {
        data.withUnsafeBytes { raw in
            let samples = raw.bindMemory(to: Int16.self)
            var sum = 0.0
            var count = 0
            for frame in skipping..<(samples.count / 2) {
                let value = Double(samples[frame * 2 + channel])
                sum += value * value
                count += 1
            }
            return (sum / Double(count)).squareRoot()
        }
    }

    @Test("Gefilterte Sinustöne: Pegel wie berechnet, beide Kanäle gleich", arguments: [100.0, 1_000, 3_183, 10_000, 16_000])
    func sines(_ frequency: Double) {
        let input = Self.sine(frequency, amplitude: 20_000, count: 44_100)
        var output = input
        var filter = DeEmphasis()
        filter.process(&output)
        // Das erste Zehntel lassen wir aus, bis der Filter eingeschwungen ist.
        let skip = 4_410
        for channel in 0..<2 {
            let gain = 20 * log10(Self.rms(output, channel: channel, skipping: skip) / Self.rms(input, channel: channel, skipping: skip))
            #expect(abs(gain - DeEmphasis.response(at: frequency)) < 0.05, "\(frequency) Hz: \(gain) dB")
        }
    }

    @Test("Stückweise gefiltert gleich wie am Stück")
    func chunked() {
        let input = Self.sine(5_000, amplitude: 25_000, count: 10_000) + Self.sine(12_000, amplitude: 8_000, count: 3_001)
        var whole = input
        var once = DeEmphasis()
        once.process(&whole)
        var pieces = Data()
        var filter = DeEmphasis()
        var offset = 0
        for size in [4, 4_000, 1_236, 7_761] {
            var piece = Data(input[offset..<(offset + size * 4)])
            filter.process(&piece)
            pieces += piece
            offset += size * 4
        }
        #expect(pieces == whole)
    }

    @Test("Titel mit Pre-Emphasis: gefiltert, über die Grenze ohne Sprung; andere bleiben bitgleich")
    func preEmphasisTracks() async throws {
        let cd = try TestCD()
        defer { cd.cleanUp() }
        func samples(_ data: Data) -> [Int16] {
            data.withUnsafeBytes { Array($0.bindMemory(to: Int16.self)) }
        }
        let one = samples(Self.sine(8_000, amplitude: 15_000, count: 20_000))
        let two = samples(Self.sine(8_000, amplitude: 15_000, count: 9_000))
        let three = TestCD.samples(4_000)
        let files = try await run(cd, [(1, one, true), (2, two, true), (3, three, false)], alignment: 512)
        // Der dritte hat keine Pre-Emphasis; er beginnt mit dem (gefilterten) Rest des zweiten.
        let carried = files[2].count - three.count
        #expect(carried >= 0 && carried / 2 < 512)
        #expect(Array(files[2].suffix(three.count)) == three)
        // Die ersten beiden wie ein Strom gefiltert.
        var expected = (one + two).withUnsafeBytes { Data($0) }
        var filter = DeEmphasis()
        filter.process(&expected)
        let joined: [Int16] = files[0] + files[1] + Array(files[2].prefix(carried))
        #expect(joined == samples(expected))
        #expect(files[0] != Array(one.prefix(files[0].count)))
    }
}
