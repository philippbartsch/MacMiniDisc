import Foundation
import Synchronization
import Testing
@testable import AudioCD

/// Ein Ordner mit AIFF-Dateien wie auf einem cddafs-Volume.
struct TestCD {
    let folder: URL

    init() throws {
        folder = FileManager.default.temporaryDirectory.appending(path: "AudioCDTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    func cleanUp() {
        try? FileManager.default.removeItem(at: folder)
    }

    /// Stereo-Samples, deren Werte ihre Position verraten: links +n, rechts −n (16 Bit).
    static func samples(_ count: Int, from start: Int = 0) -> [Int16] {
        (0..<count).flatMap { i -> [Int16] in
            let value = Int16(truncatingIfNeeded: (start + i) % 30000)
            return [value, -value]
        }
    }

    /// Schreibt eine AIFC-Datei mit „sowt“ wie cddafs (2352 Bytes Kopf) oder eine AIFF-Datei
    /// mit Big Endian.
    @discardableResult
    func aiff(_ name: String, samples: [Int16], littleEndian: Bool = true) throws -> URL {
        var data = Data()
        func text(_ value: String) { data.append(contentsOf: Array(value.utf8)) }
        func u32(_ value: UInt32) { withUnsafeBytes(of: value.bigEndian) { data.append(contentsOf: $0) } }
        func u16(_ value: UInt16) { withUnsafeBytes(of: value.bigEndian) { data.append(contentsOf: $0) } }
        let frames = samples.count / 2
        let bytes = samples.count * 2
        let padding = littleEndian ? 2280 : 0
        text("FORM")
        u32(0) // wird nicht geprüft
        text(littleEndian ? "AIFC" : "AIFF")
        if littleEndian {
            text("FVER"); u32(4); u32(0xA280_5140)
        }
        text("COMM")
        u32(littleEndian ? 24 : 18)
        u16(2)
        u32(UInt32(frames))
        u16(16)
        data.append(contentsOf: [0x40, 0x0E, 0xAC, 0x44, 0, 0, 0, 0, 0, 0]) // 44 100 als 80-Bit-Zahl
        if littleEndian {
            text("sowt"); u16(0)
        }
        text("SSND")
        u32(UInt32(8 + padding + bytes))
        u32(UInt32(padding))
        u32(0)
        data.append(Data(count: padding))
        for sample in samples {
            withUnsafeBytes(of: littleEndian ? sample.littleEndian : sample.bigEndian) { data.append(contentsOf: $0) }
        }
        let url = folder.appending(path: name)
        try data.write(to: url)
        return url
    }

    /// Samples einer WAV-Datei (44 Bytes Kopf, Little Endian).
    static func wavSamples(_ url: URL) throws -> [Int16] {
        let data = try Data(contentsOf: url)
        #expect(String(decoding: data.prefix(4), as: UTF8.self) == "RIFF")
        let payload = data.dropFirst(44)
        let dataSize = data[40..<44].withUnsafeBytes { $0.loadUnaligned(as: UInt32.self).littleEndian }
        #expect(Int(dataSize) == payload.count)
        return payload.withUnsafeBytes { raw in
            (0..<(raw.count / 2)).map { Int16(littleEndian: raw.loadUnaligned(fromByteOffset: $0 * 2, as: Int16.self)) }
        }
    }
}

@Suite("Titel von der CD einlesen")
struct CDImporterTests {
    @Test("AIFC „sowt“ wie von cddafs: Kopf mit 2352 Bytes")
    func cddafsHeader() throws {
        let cd = try TestCD()
        defer { cd.cleanUp() }
        let samples = TestCD.samples(10_000)
        let url = try cd.aiff("1 Eins.aiff", samples: samples)
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        let file = try CDAudioFile(reading: handle)
        #expect(file.dataOffset == 2352)
        #expect(file.sampleCount == 10_000)
        #expect(file.isLittleEndian)
    }

    @Test("80-Bit-Abtastrate")
    func extended() {
        #expect(CDAudioFile.extended([0x40, 0x0E, 0xAC, 0x44, 0, 0, 0, 0, 0, 0]) == 44_100)
        #expect(CDAudioFile.extended([0x40, 0x0E, 0xBB, 0x80, 0, 0, 0, 0, 0, 0]) == 48_000)
    }

    @Test("Bitgenaue Kopie als WAV, Little und Big Endian, mit Fortschritt")
    func copies() async throws {
        let cd = try TestCD()
        defer { cd.cleanUp() }
        let one = TestCD.samples(100_000)
        let two = TestCD.samples(33_333, from: 100_000)
        let tracks = [
            CDImportTrack(number: 1, source: try cd.aiff("1 Eins.aiff", samples: one),
                          cacheFile: cd.folder.appending(path: "1.cache.wav"), destination: cd.folder.appending(path: "1.wav")),
            CDImportTrack(number: 2, source: try cd.aiff("2 Zwei.aiff", samples: two, littleEndian: false),
                          cacheFile: cd.folder.appending(path: "2.cache.wav"), destination: cd.folder.appending(path: "2.wav")),
        ]
        let reports = Mutex<[Int: [Double]]>([:])
        let finished = Mutex<[Int]>([])
        let read = Mutex<[Int]>([])
        let result = try await CDImporter.importTracks(tracks) { number, fraction in
            reports.withLock { $0[number, default: []].append(fraction) }
        } trackRead: { track in
            read.withLock { $0.append(track.number) }
        } trackDone: { track in
            finished.withLock { $0.append(track.number) }
        }
        #expect(result.map(\.sampleCount) == [100_000, 33_333])
        #expect(read.withLock { $0 } == [1, 2])
        #expect(finished.withLock { $0 } == [1, 2])
        #expect(try TestCD.wavSamples(tracks[0].cacheFile) == one)
        #expect(try TestCD.wavSamples(tracks[1].cacheFile) == two)
        #expect(try TestCD.wavSamples(tracks[0].destination) == one)
        #expect(try TestCD.wavSamples(tracks[1].destination) == two)
        let progress = reports.withLock { $0 }
        #expect(progress[1]?.first == 0)
        #expect(progress[1]?.last == 1)
        #expect(progress[2]?.last == 1)
        let first = try #require(progress[1])
        #expect(first == first.sorted())
    }

    @Test("Abbrechen löscht die halbe Datei, fertig gelesene Titel bleiben im Zwischenspeicher")
    func cancel() async throws {
        let cd = try TestCD()
        defer { cd.cleanUp() }
        let tracks = (1...3).map { number in
            CDImportTrack(number: number, source: cd.folder.appending(path: "\(number).aiff"),
                          cacheFile: cd.folder.appending(path: "\(number).cache.wav"),
                          destination: cd.folder.appending(path: "\(number).wav"))
        }
        for track in tracks {
            try cd.aiff(track.source.lastPathComponent, samples: TestCD.samples(2_000_000))
        }
        // Titel 2 hält nach dem ersten Stück an, bis der Abbruch gesendet ist.
        let reachedTrack2 = DispatchSemaphore(value: 0)
        let cancelSent = DispatchSemaphore(value: 0)
        let held = Mutex(false)
        let task = Task {
            try await CDImporter.importTracks(tracks) { number, fraction in
                guard number == 2, fraction > 0, !held.withLock({ let was = $0; $0 = true; return was }) else { return }
                reachedTrack2.signal()
                cancelSent.wait()
            }
        }
        await withCheckedContinuation { continuation in
            DispatchQueue.global().async {
                reachedTrack2.wait()
                continuation.resume()
            }
        }
        task.cancel()
        cancelSent.signal()
        await #expect(throws: CancellationError.self) { try await task.value }
        func exists(_ url: URL) -> Bool { FileManager.default.fileExists(atPath: url.path(percentEncoded: false)) }
        #expect(exists(tracks[0].cacheFile))
        #expect(exists(tracks[0].destination))
        #expect(!exists(tracks[1].cacheFile))
        #expect(!exists(tracks[1].destination))
        #expect(!exists(tracks[2].cacheFile))
        #expect(!exists(tracks[2].destination))
    }

    @Test("Keine 16-Bit-Stereo-Datei: verständlicher Fehler")
    func unsupported() async throws {
        let cd = try TestCD()
        defer { cd.cleanUp() }
        let url = cd.folder.appending(path: "x.aiff")
        try Data("RIFF0000WAVE".utf8).write(to: url)
        await #expect(throws: CDAudioFileError.self) {
            try await CDImporter.importTracks([CDImportTrack(number: 1, source: url, cacheFile: cd.folder.appending(path: "x.cache.wav"),
                                                             destination: cd.folder.appending(path: "x.wav"))])
        }
    }
}
