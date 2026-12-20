// Titel von der Audio-CD in den Arbeitsordner der App einlesen.
//
// Das Laufwerk liest nur etwa fünfmal so schnell wie die Wiedergabe (ein 4:22-Titel in knapp
// einer Minute). Deshalb liest die App jeden Titel genau einmal, der Reihe nach, und arbeitet
// danach mit der Kopie: Messen, Kodieren und Übertragen greifen nicht mehr aufs Laufwerk zu,
// und die CD lässt sich gleich danach auswerfen.
//
// Zwischenspeicher: Jeder Titel landet zuerst unverändert (nur De-Emphasis) als eigene Datei im
// Zwischenspeicher der App. Daraus entsteht der Abschnitt für die Warteschlange. Wird ein Titel
// noch einmal eingereiht, in einem anderen Modus oder mit anderen Nachbarn, schneidet die App
// den Abschnitt neu aus dem Zwischenspeicher, ohne die CD noch einmal zu lesen.
//
// Lückenlos: Die MiniDisc speichert Titel in ganzen Sound Groups (SP 512 Samples, LP2 1024,
// LP4 2048); was am Ende eines Titels fehlt, füllt der Encoder mit Stille auf. Zwischen zwei
// Titeln, die auf der CD ineinander übergehen (Live-Alben, Konzeptalben), entstünde so eine
// kurze Lücke. Deshalb schneidet die App aufeinanderfolgende Titel wie einen Strom und legt jede
// Grenze auf ein Vielfaches der Sound Group: Der Rest am Ende eines Titels wandert an den Anfang
// des nächsten, die Grenze rückt also um weniger als eine Sound Group (höchstens 46 ms) nach
// vorn. Aufgefüllt wird nur am Ende des letzten Titels einer Folge. Kein Sample geht verloren.
//
// De-Emphasis läuft über die Grenzen aufeinanderfolgender Titel mit Pre-Emphasis weiter, wie in
// einem CD-Spieler. Wird ein Titel ohne seinen Vorgänger gelesen, stimmt das Ende des Vorgängers
// den Filter ein. So ist jeder Titel im Zwischenspeicher gleich, egal mit welchen anderen er
// gelesen wurde.

import Foundation
import Synchronization

/// Ein Titel, der eingereiht werden soll: aus dem Zwischenspeicher oder, falls er dort noch
/// fehlt, von der CD.
public struct CDImportTrack: Sendable, Equatable {
    public var number: Int
    /// AIFF-Datei im cddafs-Volume.
    public var source: URL
    /// Der Titel unverändert im Zwischenspeicher (WAV): wohin er beim Einlesen kommt, oder wo er
    /// schon liegt.
    public var cacheFile: URL
    /// Samples in `cacheFile`, wenn der Titel schon eingelesen ist; `nil`: von der CD lesen.
    public var cachedSampleCount: Int?
    /// Der Abschnitt für die Warteschlange (WAV, Grenzen ausgerichtet), der entsteht.
    public var destination: URL
    /// Mit Pre-Emphasis gemastert: beim Einlesen De-Emphasis anwenden.
    public var hasPreEmphasis: Bool
    /// AIFF-Datei des vorigen Titels der CD, wenn auch er Pre-Emphasis hat: Sein Ende stimmt den
    /// Filter ein, falls er nicht direkt davor gelesen wird.
    public var previousSource: URL?

    public init(number: Int, source: URL, cacheFile: URL, cachedSampleCount: Int? = nil, destination: URL,
                hasPreEmphasis: Bool = false, previousSource: URL? = nil) {
        self.number = number
        self.source = source
        self.cacheFile = cacheFile
        self.cachedSampleCount = cachedSampleCount
        self.destination = destination
        self.hasPreEmphasis = hasPreEmphasis
        self.previousSource = previousSource
    }
}

/// Ein eingelesener Titel (im Zwischenspeicher) oder ein Abschnitt daraus (für die Warteschlange).
public struct CDImportedTrack: Sendable, Equatable {
    public var number: Int
    public var url: URL
    /// Stereo-Samples in der Datei.
    public var sampleCount: Int

    public init(number: Int, url: URL, sampleCount: Int) {
        self.number = number
        self.url = url
        self.sampleCount = sampleCount
    }

    public var duration: TimeInterval { Double(sampleCount) / 44_100 }
}

public enum CDImporter {
    /// Bytes, die auf einmal gelesen werden (zwei Sekunden Audio).
    static let chunkSize = 2 * 44_100 * CDAudioFile.bytesPerSample
    /// So viele Samples vom Ende des vorigen Titels stimmen den De-Emphasis-Filter ein. Sein
    /// Gedächtnis klingt mit 0,63 je Sample ab; nach 4096 Samples ist nichts mehr davon übrig.
    static let primingSamples = 4096

    /// Reiht die Titel der Reihe nach ein: Was noch nicht im Zwischenspeicher liegt, wird von der
    /// CD gelesen (`trackRead`), dann entsteht der Abschnitt für die Warteschlange (`trackDone`),
    /// noch während die nächsten Titel gelesen werden.
    /// - Parameters:
    ///   - alignment: Samples, auf deren Vielfaches jede Grenze zwischen zwei auf der CD
    ///     aufeinanderfolgenden Titeln fällt (die Sound Group des Aufnahmemodus); 1 lässt die
    ///     Grenzen, wo sie sind.
    ///   - progress: Titelnummer und Anteil 0…1 des Titels, der gerade von der CD gelesen wird.
    ///   - trackRead: Ein Titel ist von der CD gelesen und liegt im Zwischenspeicher.
    ///   - trackDone: Der Abschnitt eines Titels für die Warteschlange ist fertig.
    /// - Throws: `CancellationError`, wenn die aufrufende Task abgebrochen wird; die halbe
    ///   Datei des laufenden Titels ist dann gelöscht, fertig gelesene Titel bleiben im
    ///   Zwischenspeicher. Sonst den Fehler des ersten Titels, der sich nicht lesen ließ; die
    ///   Titel davor sind fertig.
    @discardableResult
    public static func importTracks(
        _ tracks: [CDImportTrack],
        alignment: Int = 1,
        progress: @escaping @Sendable (_ number: Int, _ fraction: Double) -> Void = { _, _ in },
        trackRead: @escaping @Sendable (CDImportedTrack) -> Void = { _ in },
        trackDone: @escaping @Sendable (CDImportedTrack) -> Void = { _ in }
    ) async throws -> [CDImportedTrack] {
        try await runBlocking { isCancelled in
            var done: [CDImportedTrack] = []
            // Samples vom Ende des vorigen Abschnitts, die an den Anfang dieses Titels wandern.
            var carry = Data()
            // De-Emphasis nach dem zuletzt von der CD gelesenen Titel (`lastRead`).
            var filter: DeEmphasis?
            var lastRead: Int?
            for (index, track) in tracks.enumerated() {
                let followsPrevious = index > 0 && tracks[index - 1].number == track.number - 1
                let continues = index + 1 < tracks.count && tracks[index + 1].number == track.number + 1
                if !followsPrevious { carry = Data() }

                let raw: CDImportedTrack
                if let count = track.cachedSampleCount {
                    raw = CDImportedTrack(number: track.number, url: track.cacheFile, sampleCount: count)
                } else {
                    // Der Filter läuft weiter, wenn der vorige Titel eben gefiltert gelesen wurde.
                    if !track.hasPreEmphasis {
                        filter = nil
                    } else if filter == nil || lastRead != track.number - 1 {
                        filter = DeEmphasis()
                        if let previous = track.previousSource { prime(&filter, from: previous) }
                    }
                    raw = try copy(.cd(track.source), number: track.number, to: track.cacheFile, filter: &filter,
                                   progress: { progress(track.number, $0) }, isCancelled: isCancelled).track
                    lastRead = track.number
                    trackRead(raw)
                }

                let (section, rest) = try cut(raw, to: track.destination, leading: carry,
                                              alignment: continues ? alignment : 1, isCancelled: isCancelled)
                carry = rest
                done.append(section)
                trackDone(section)
            }
            return done
        }
    }

    /// Der Abschnitt eines eingelesenen Titels für die Warteschlange: vorneweg `leading` (Rest des
    /// vorigen Abschnitts), bei `alignment` > 1 ohne den Rest am Ende, der als `rest` zurückkommt.
    /// Ändert sich nichts, ist der Abschnitt ein Klon der Datei (auf APFS ohne zusätzlichen Platz).
    static func cut(_ raw: CDImportedTrack, to destination: URL, leading: Data = Data(), alignment: Int = 1,
                    isCancelled: () -> Bool) throws -> (track: CDImportedTrack, rest: Data) {
        if isCancelled() { throw CancellationError() }
        if leading.isEmpty && (alignment <= 1 || raw.sampleCount % alignment == 0) {
            do {
                try FileManager.default.copyItem(at: raw.url, to: destination)
            } catch {
                throw CDAudioFileError.cannotWrite(error.localizedDescription)
            }
            return (CDImportedTrack(number: raw.number, url: destination, sampleCount: raw.sampleCount), Data())
        }
        var noFilter: DeEmphasis?
        return try copy(.cache(raw.url, sampleCount: raw.sampleCount), number: raw.number, to: destination,
                        leading: leading, alignment: alignment, filter: &noFilter, progress: { _ in },
                        isCancelled: isCancelled)
    }

    /// Woher `copy` liest.
    enum Input {
        /// AIFF-Datei im cddafs-Volume.
        case cd(URL)
        /// Titel im Zwischenspeicher, wie `WAVWriter` ihn schreibt.
        case cache(URL, sampleCount: Int)
    }

    /// Kopiert einen Titel als WAV, vorneweg `leading` (schon aufbereitete Samples des vorigen
    /// Titels). Bei `alignment` > 1 bleiben so viele Samples vom Ende zurück, dass die Datei ein
    /// Vielfaches davon lang ist; sie kommen als `rest` zurück. Blockiert.
    static func copy(
        _ source: Input, number: Int, to destination: URL, leading: Data = Data(), alignment: Int = 1,
        filter: inout DeEmphasis?, progress: (Double) -> Void, isCancelled: () -> Bool
    ) throws -> (track: CDImportedTrack, rest: Data) {
        let url: URL
        switch source {
        case .cd(let file), .cache(let file, _): url = file
        }
        let input: FileHandle
        do {
            input = try FileHandle(forReadingFrom: url)
        } catch {
            throw CDAudioFileError.unreadable(error.localizedDescription)
        }
        defer { try? input.close() }
        let dataOffset: UInt64
        let sampleCount: Int
        let isLittleEndian: Bool
        switch source {
        case .cd:
            let file = try CDAudioFile(reading: input)
            (dataOffset, sampleCount, isLittleEndian) = (file.dataOffset, file.sampleCount, file.isLittleEndian)
        case .cache(_, let count):
            (dataOffset, sampleCount, isLittleEndian) = (UInt64(WAVWriter.headerSize), count, true)
        }
        let writer = try WAVWriter(url: destination)
        var finished = false
        defer {
            if !finished {
                writer.abandon()
                try? FileManager.default.removeItem(at: destination)
            }
        }
        do {
            try input.seek(toOffset: dataOffset)
        } catch {
            throw CDAudioFileError.unreadable(error.localizedDescription)
        }
        let bytesPerSample = CDAudioFile.bytesPerSample
        let samples = leading.count / bytesPerSample + sampleCount
        let kept = alignment > 1 ? samples % alignment : 0
        let toWrite = (samples - kept) * bytesPerSample
        var written = 0
        var rest = Data()
        /// Schreibt bis `toWrite`, den Rest behält es.
        func emit(_ bytes: Data) throws {
            let room = max(0, toWrite - written)
            if bytes.count <= room {
                try writer.write(bytes)
                written += bytes.count
            } else {
                if room > 0 {
                    try writer.write(bytes.prefix(room))
                    written += room
                }
                rest.append(bytes.dropFirst(room))
            }
        }
        try emit(leading)

        let total = sampleCount * bytesPerSample
        var read = 0
        var partial = Data()
        var lastReported = -1.0
        progress(0)
        while read < total {
            if isCancelled() { throw CancellationError() }
            let count = min(chunkSize, total - read)
            let data: Data
            do {
                guard let chunk = try input.read(upToCount: count), !chunk.isEmpty else {
                    throw CDAudioFileError.unreadable("Datei endet vorzeitig")
                }
                data = chunk
            } catch let error as CDAudioFileError {
                throw error
            } catch {
                throw CDAudioFileError.unreadable(error.localizedDescription)
            }
            read += data.count
            // Nur ganze Samples aufbereiten; ein angebrochenes wartet auf das nächste Stück.
            var chunk = partial + data
            let whole = chunk.count - chunk.count % bytesPerSample
            partial = Data(chunk[whole...])
            chunk = Data(chunk[..<whole])
            if !isLittleEndian { chunk = swapped(chunk) }
            filter?.process(&chunk)
            try emit(chunk)
            let fraction = Double(read) / Double(max(total, 1))
            if fraction - lastReported >= 0.01 {
                lastReported = fraction
                progress(fraction)
            }
        }
        if isCancelled() { throw CancellationError() }
        try writer.finish()
        finished = true
        progress(1)
        return (CDImportedTrack(number: number, url: destination, sampleCount: writer.sampleCount), rest)
    }

    /// Schickt das Ende des vorigen Titels durch den Filter, ohne etwas zu schreiben: Danach
    /// filtert er, als liefe er seit dem vorigen Titel. Lässt sich der vorige Titel nicht lesen,
    /// bleibt der Filter frisch. Blockiert.
    static func prime(_ filter: inout DeEmphasis?, from source: URL) {
        guard filter != nil, let input = try? FileHandle(forReadingFrom: source) else { return }
        defer { try? input.close() }
        guard let file = try? CDAudioFile(reading: input) else { return }
        let count = min(primingSamples, file.sampleCount)
        let offset = file.dataOffset + UInt64((file.sampleCount - count) * CDAudioFile.bytesPerSample)
        guard count > 0, (try? input.seek(toOffset: offset)) != nil,
              var data = try? input.read(upToCount: count * CDAudioFile.bytesPerSample) else { return }
        data = Data(data.prefix(data.count - data.count % CDAudioFile.bytesPerSample))
        if !file.isLittleEndian { data = swapped(data) }
        filter?.process(&data)
    }

    /// 16-Bit-Samples mit getauschten Bytes (Big ↔ Little Endian).
    static func swapped(_ data: Data) -> Data {
        var copy = data
        copy.withUnsafeMutableBytes { raw in
            guard let base = raw.baseAddress else { return }
            let samples = base.assumingMemoryBound(to: UInt16.self)
            for i in 0..<(raw.count / 2) { samples[i] = samples[i].byteSwapped }
        }
        return copy
    }

    /// Führt `body` auf einem eigenen Thread aus: Dateizugriffe aufs Laufwerk blockieren lange.
    static func runBlocking<T: Sendable>(
        _ body: @escaping @Sendable (_ isCancelled: @escaping @Sendable () -> Bool) throws -> T
    ) async throws -> T {
        let flag = Flag()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                DispatchQueue.global(qos: .userInitiated).async {
                    continuation.resume(with: Result { try body { flag.isSet } })
                }
            }
        } onCancel: {
            flag.set()
        }
    }

    private final class Flag: Sendable {
        private let value = Atomic<Bool>(false)
        var isSet: Bool { value.load(ordering: .relaxed) }
        func set() { value.store(true, ordering: .relaxed) }
    }
}
