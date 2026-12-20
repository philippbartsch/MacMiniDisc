import AudioCD
import AudioPipeline
import Foundation
import Testing
@testable import MacMiniDisc

/// Eingelesene Titel bleiben, solange die CD im Laufwerk liegt: erneut einreihen ohne Laufwerk,
/// auch in einem anderen Modus; „eingelesen“ nur, solange die Datei da ist; aufräumen beim
/// Auswerfen und beim Wechsel der CD.
@MainActor
@Suite("Zwischenspeicher der Audio-CD")
final class CDTrackCacheTests {
    let folder: URL
    let lengths = [44_100 * 3 + 123, 44_100 * 2 + 4_567, 44_100 + 999]

    init() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("MacMiniDiscTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    deinit {
        try? FileManager.default.removeItem(at: folder)
    }

    /// Eine CD mit drei Titeln als AIFF-Dateien (Big Endian) wie im cddafs-Volume. Die Samples
    /// verraten ihre Position: links +n, rechts −n.
    private func makeCD(_ name: String) throws -> (volume: CDVolume, content: CDVolumeContent) {
        let volumeFolder = folder.appending(path: name, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: volumeFolder, withIntermediateDirectories: true)
        var files: [Int: URL] = [:]
        var tocTracks: [CDTOC.Track] = []
        var sector = 150
        var position = 0
        for (index, length) in lengths.enumerated() {
            let url = volumeFolder.appending(path: "\(index + 1) Titel.aiff")
            try Self.aiff(url, count: length, from: position)
            files[index + 1] = url
            tocTracks.append(CDTOC.Track(number: index + 1, start: sector))
            sector += length / cdSamplesPerSector + 1
            position += length
        }
        let toc = CDTOC(tracks: tocTracks, leadouts: [1: sector])
        return (CDVolume(bsdName: "disk9", url: volumeFolder, name: name),
                CDVolumeContent(toc: toc, files: files, names: CDNames(source: .volume)))
    }

    static func aiff(_ url: URL, count: Int, from start: Int) throws {
        var data = Data()
        func text(_ value: String) { data.append(contentsOf: Array(value.utf8)) }
        func u32(_ value: UInt32) { withUnsafeBytes(of: value.bigEndian) { data.append(contentsOf: $0) } }
        func u16(_ value: UInt16) { withUnsafeBytes(of: value.bigEndian) { data.append(contentsOf: $0) } }
        text("FORM"); u32(0); text("AIFF")
        text("COMM"); u32(18); u16(2); u32(UInt32(count)); u16(16)
        data.append(contentsOf: [0x40, 0x0E, 0xAC, 0x44, 0, 0, 0, 0, 0, 0])
        text("SSND"); u32(UInt32(8 + count * 4)); u32(0); u32(0)
        for i in 0..<count {
            let value = Int16(truncatingIfNeeded: (start + i) % 30_000)
            withUnsafeBytes(of: value.bigEndian) { data.append(contentsOf: $0) }
            withUnsafeBytes(of: (-value).bigEndian) { data.append(contentsOf: $0) }
        }
        try data.write(to: url)
    }

    /// Stereo-Samples einer WAV-Datei (44 Bytes Kopf).
    static func samples(_ url: URL) throws -> Int {
        (try Data(contentsOf: url).count - 44) / 4
    }

    private func exists(_ url: URL) -> Bool {
        FileManager.default.fileExists(atPath: url.path(percentEncoded: false))
    }

    /// Reiht die gewählten Titel ein und wartet, bis alles da ist.
    private func importSelected(_ cd: AudioCDModel, alignment: Int) async -> (sections: [CDImportedTrack], error: Error?) {
        var sections: [CDImportedTrack] = []
        let error: Error? = await withCheckedContinuation { continuation in
            cd.importSelected(alignment: alignment) { _, section in
                sections.append(section)
            } completion: { error in
                continuation.resume(returning: error)
            }
        }
        for _ in 0..<20 { await Task.yield() }
        return (sections, error)
    }

    @Test("Erneut einreihen nimmt die eingelesenen Titel, ohne die CD zu lesen, auch in einem anderen Modus")
    func reuse() async throws {
        let cd = AudioCDModel(workFolder: folder.appending(path: "Arbeit"))
        let disc = try makeCD("Nachtfahrt")
        cd.insertForTests(disc.volume, content: disc.content)
        #expect(cd.tracks.map(\.progress) == [.idle, .idle, .idle])

        let first = await importSelected(cd, alignment: RecordingMode.sp.samplesPerSoundGroup)
        #expect(first.error == nil)
        #expect(first.sections.map(\.number) == [1, 2, 3])
        #expect(cd.cachedNumbers.sorted() == [1, 2, 3])
        #expect(cd.tracks.map(\.progress) == [.done, .done, .done])

        // Die CD lässt sich nicht mehr lesen: Alles muss aus dem Zwischenspeicher kommen.
        for url in disc.content.files.values { try FileManager.default.removeItem(at: url) }
        let lp4 = RecordingMode.lp4.samplesPerSoundGroup
        let again = await importSelected(cd, alignment: lp4)
        #expect(again.error == nil)
        #expect(again.sections.map(\.number) == [1, 2, 3])
        #expect(cd.tracks.map(\.progress) == [.done, .done, .done])
        // Neue Grenzen für LP4, zusammen alle Samples der CD.
        let counts = try again.sections.map { try Self.samples($0.url) }
        #expect(counts.reduce(0, +) == lengths.reduce(0, +))
        for count in counts.dropLast() { #expect(count % lp4 == 0) }
        #expect(counts != (try first.sections.map { try Self.samples($0.url) }))

        // Nur einen Titel: Er kommt unverändert, wie er auf der CD steht.
        cd.selectAll(false)
        cd.setSelected(2, true)
        let single = await importSelected(cd, alignment: lp4)
        #expect(single.error == nil)
        #expect(try single.sections.map { try Self.samples($0.url) } == [lengths[1]])
    }

    @Test("Entfernen aus der Warteschlange löscht nur den Abschnitt, der eingelesene Titel bleibt")
    func removingFromQueueKeepsCache() async throws {
        let cd = AudioCDModel(workFolder: folder.appending(path: "Arbeit"))
        let disc = try makeCD("Nachtfahrt")
        cd.insertForTests(disc.volume, content: disc.content)
        let result = await importSelected(cd, alignment: 512)
        let queue = UploadQueue(workFolder: folder.appending(path: "Warteschlange"),
                                defaults: UserDefaults(suiteName: "local.macminidisc.tests.\(UUID().uuidString)")!)
        let items = result.sections.map { section in
            queue.makeItem(url: section.url,
                           metadata: AudioMetadata(title: "Titel \(section.number)", artist: nil, album: nil,
                                                   duration: section.duration, fileName: "\(section.number)"),
                           mode: .sp, template: .title, isTemporaryCopy: true)
        }
        queue.append(items, release: false)
        for item in items { queue.remove(item.id) }
        for section in result.sections { #expect(!exists(section.url)) }
        #expect(cd.cachedNumbers.sorted() == [1, 2, 3])
        #expect(cd.tracks.map(\.progress) == [.done, .done, .done])
    }

    @Test("Auswerfen und eine andere CD leeren den Zwischenspeicher")
    func clearedOnEjectAndChange() async throws {
        let cd = AudioCDModel(workFolder: folder.appending(path: "Arbeit"))
        let disc = try makeCD("Nachtfahrt")
        cd.insertForTests(disc.volume, content: disc.content)
        _ = await importSelected(cd, alignment: 512)
        let firstFolder = cd.cache.folder
        #expect(exists(firstFolder))

        // Ausgeworfen: Ordner weg, nichts mehr eingelesen.
        cd.insertForTests(nil, content: nil)
        #expect(!exists(firstFolder))
        #expect(cd.cachedNumbers.isEmpty)

        // Dieselbe CD wieder eingelegt: Sie wird neu gelesen.
        cd.insertForTests(disc.volume, content: disc.content)
        #expect(cd.tracks.map(\.progress) == [.idle, .idle, .idle])
        cd.selectAll(false)
        cd.setSelected(1, true)
        _ = await importSelected(cd, alignment: 512)
        #expect(cd.cachedNumbers == [1])
        let secondFolder = cd.cache.folder
        #expect(secondFolder != firstFolder)

        // Eine andere CD erscheint: Der Zwischenspeicher der ersten ist weg.
        let other = try makeCD("Andere")
        cd.insertForTests(other.volume, content: other.content)
        #expect(!exists(secondFolder))
        #expect(cd.cachedNumbers.isEmpty)
        #expect(cd.tracks.map(\.progress) == [.idle, .idle, .idle])
    }

    @Test("Zwischenspeicher leeren: eingelesene Titel weg, wartende Titel behalten ihre Abschnitte")
    func cleanupKeepsWaitingItems() async throws {
        let work = folder.appending(path: "Arbeit")
        let cd = AudioCDModel(workFolder: work)
        let disc = try makeCD("Nachtfahrt")
        cd.insertForTests(disc.volume, content: disc.content)
        // Titel 2 und 3 warten in der Warteschlange, Titel 1 ist schon übertragen (sein Abschnitt
        // ist gelöscht).
        let result = await importSelected(cd, alignment: 512)
        try FileManager.default.removeItem(at: result.sections[0].url)
        let queue = UploadQueue(workFolder: folder.appending(path: "Warteschlange"),
                                defaults: UserDefaults(suiteName: "local.macminidisc.tests.\(UUID().uuidString)")!)
        let items = result.sections.dropFirst().map { section in
            queue.makeItem(url: section.url,
                           metadata: AudioMetadata(title: "Titel \(section.number)", artist: nil, album: nil,
                                                   duration: section.duration, fileName: "\(section.number)"),
                           mode: .sp, template: .title, isTemporaryCopy: true)
        }
        queue.append(items, release: false)
        // Ein übrig gebliebener Abschnitt, etwa von einem abgebrochenen Titel.
        let leftover = work.appending(path: "\(UUID().uuidString).wav")
        try Data(count: 1_000).write(to: leftover)
        let cached = (1...3).map { cd.cache.file(for: $0) }
        let cacheBytes = cached.reduce(Int64(0)) { $0 + CacheCleanup.size(of: $1) }
        let sectionBytes = result.sections.dropFirst().reduce(Int64(0)) { $0 + CacheCleanup.size(of: $1.url) }

        let plan = CacheCleanup.plan(cd: cd, uploads: queue, drops: nil)
        #expect(plan.cdTracks == 3)
        #expect(plan.keptItems == 2)
        #expect(plan.bytes == cacheBytes + 1_000)
        #expect(plan.keptBytes == sectionBytes)
        #expect(plan.run(cd: cd) == plan.bytes)

        // „eingelesen“ stimmt wieder: nichts im Zwischenspeicher.
        #expect(cd.cachedNumbers.isEmpty)
        #expect(cd.tracks.map(\.progress) == [.idle, .idle, .idle])
        for file in cached + [leftover] { #expect(!exists(file)) }
        // Die Warteschlange ist heil.
        for item in queue.pendingItems { #expect(exists(item.url)) }
        #expect(queue.pendingItems.count == 2)

        // Erneut eingereiht, wird Titel 2 wieder von der CD gelesen.
        cd.selectAll(false)
        cd.setSelected(2, true)
        let again = await importSelected(cd, alignment: 512)
        #expect(again.error == nil)
        #expect(try again.sections.map { try Self.samples($0.url) } == [lengths[1]])
        #expect(cd.cachedNumbers == [2])
        #expect(cd.tracks.map(\.progress) == [.idle, .done, .idle])
    }

    @Test("Während des Einlesens bleibt der Zwischenspeicher")
    func noCleanupWhileImporting() async throws {
        let cd = AudioCDModel(workFolder: folder.appending(path: "Arbeit"))
        let disc = try makeCD("Nachtfahrt")
        cd.insertForTests(disc.volume, content: disc.content)
        _ = await importSelected(cd, alignment: 512)
        cd.selectAll(false)
        cd.setSelected(1, true)
        var finished = false
        cd.importSelected(alignment: 1024) { _, _ in } completion: { _ in finished = true }
        #expect(cd.isImporting)
        cd.clearCache()
        while !finished { await Task.yield() }
        #expect(cd.cachedNumbers.sorted() == [1, 2, 3])
        #expect(cd.tracks.map(\.progress) == [.done, .done, .done])
    }

    @Test("„eingelesen“ nur, solange die Datei da ist; fehlt sie, wird der Titel neu gelesen")
    func missingFileIsReadAgain() async throws {
        let cd = AudioCDModel(workFolder: folder.appending(path: "Arbeit"))
        let disc = try makeCD("Nachtfahrt")
        cd.insertForTests(disc.volume, content: disc.content)
        _ = await importSelected(cd, alignment: 512)
        let file = cd.cache.file(for: 2)
        try FileManager.default.removeItem(at: file)
        #expect(cd.cachedNumbers.sorted() == [1, 3])

        cd.selectAll(false)
        cd.setSelected(3, true)
        _ = await importSelected(cd, alignment: 512)
        // Titel 2 ist nicht gewählt und zeigt nicht mehr „eingelesen“.
        #expect(cd.tracks.map(\.progress) == [.done, .idle, .done])

        cd.setSelected(2, true)
        let again = await importSelected(cd, alignment: 512)
        #expect(again.error == nil)
        #expect(exists(file))
        #expect(cd.cachedNumbers.sorted() == [1, 2, 3])
        #expect(cd.tracks.map(\.progress) == [.done, .done, .done])
    }
}
