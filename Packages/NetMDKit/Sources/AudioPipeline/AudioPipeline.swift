// Audiodateien für die Übertragung aufbereiten: für SP dekodieren, für LP2/LP4 zusätzlich mit
// atracdenc nach ATRAC3 kodieren.
//
// Web MiniDisc Pro wandelt Dateien für SP mit ffmpeg in rohes PCM um
// („-ac 2 -ar 44100 -f s16be“, ffmpeg-audio-export.ts). netmd-js überträgt diese Daten als
// Wireformat „pcm“ und füllt sie selbst auf ganze Frames zu 2048 Bytes auf (MDTrack). Hier
// übernimmt AVFoundation das Dekodieren; das Ergebnis hat dasselbe Byteformat: 44,1 kHz,
// 16 Bit mit Vorzeichen, Big Endian, Stereo, verschränkt (L, R, L, R …).

import Accelerate
import AVFoundation
import Foundation
import Synchronization

public enum AudioPipelineError: Error, Equatable, LocalizedError {
    case noAudioTrack
    case cannotRead(String)
    case cannotWrite(String)

    public var errorDescription: String? {
        switch self {
        case .noAudioTrack: return String(localized: "Die Datei enthält keine Audiospur.", bundle: .module)
        case .cannotRead(let detail): return String(localized: "Die Datei lässt sich nicht lesen: \(detail)", bundle: .module)
        case .cannotWrite(let detail):
            return String(localized: "Die dekodierten Daten lassen sich nicht speichern: \(detail)", bundle: .module)
        }
    }
}

/// Titel, Interpret und Titelnummer aus den Metadaten einer Datei.
public struct AudioMetadata: Sendable, Equatable {
    public var title: String?
    public var artist: String?
    public var album: String?
    /// Albuminterpret (MP4 „aART“, ID3 „TPE2“), bei Samplern oft „Various Artists“.
    public var albumArtist: String?
    /// Dauer laut Datei in Sekunden.
    public var duration: TimeInterval
    /// Dateiname ohne Endung, falls die Datei keinen Titel hat.
    public var fileName: String
    /// Nummer des Titels auf dem Album (ab 1).
    public var trackNumber: Int?
    /// Nummer der CD bei Alben aus mehreren CDs (ab 1).
    public var discNumber: Int?
    /// Kopiergeschützt (z. B. aus Apple Music); lässt sich nicht dekodieren.
    public var isProtected: Bool
    /// Sortiername von Titel und Interpret, bei japanischen Alben oft die Lesung in Kana oder
    /// lateinischer Umschrift.
    public var titleSort: String?
    public var artistSort: String?

    public init(
        title: String?, artist: String?, album: String?, duration: TimeInterval, fileName: String,
        trackNumber: Int? = nil, discNumber: Int? = nil, isProtected: Bool = false,
        titleSort: String? = nil, artistSort: String? = nil, albumArtist: String? = nil
    ) {
        self.title = title
        self.artist = artist
        self.album = album
        self.albumArtist = albumArtist
        self.duration = duration
        self.fileName = fileName
        self.trackNumber = trackNumber
        self.discNumber = discNumber
        self.isProtected = isProtected
        self.titleSort = titleSort
        self.artistSort = artistSort
    }

    /// Enthält der Text japanische Schrift (Kana, Kanji, vollbreite Zeichen)? Solche Titel
    /// kann eine MiniDisc nur im vollbreiten Titel vollständig speichern.
    public static func containsJapanese(_ text: String) -> Bool {
        text.unicodeScalars.contains { scalar in
            switch scalar.value {
            case 0x3000...0x30FF, 0x3400...0x4DBF, 0x4E00...0x9FFF, 0xF900...0xFAFF, 0xFF00...0xFFEF: return true
            default: return false
            }
        }
    }

    /// Titelname und vollbreiter Titelname nach der Vorlage. Ist der Name japanisch, kommt er
    /// in den vollbreiten Titel; der halbbreite entsteht dann aus den Sortiernamen, falls die
    /// Datei welche hat (meist die Lesung), sonst aus dem Namen selbst (Kana werden halbbreit).
    public func trackTitles(_ template: TrackTitleTemplate) -> (title: String, fullWidthTitle: String) {
        let name = trackTitle(template)
        guard Self.containsJapanese(name) else { return (name, "") }
        var sorted = self
        sorted.title = titleSort.flatMap { $0.isEmpty ? nil : $0 } ?? title
        sorted.artist = artistSort.flatMap { $0.isEmpty ? nil : $0 } ?? artist
        return (sorted.trackTitle(template), name)
    }

    /// Die Zahl am Anfang eines Textes wie „3/12“ oder „03“, falls größer als 0.
    static func leadingNumber(_ text: String) -> Int? {
        let digits = text.trimmingCharacters(in: .whitespaces).prefix { $0.isASCII && $0.isNumber }
        guard let number = Int(digits), number > 0 else { return nil }
        return number
    }

    /// Titel- oder CD-Nummer aus einem iTunes-Atom („trkn“, „disk“): 2 Bytes frei, dann die
    /// Nummer und die Anzahl als 16-Bit-Zahlen, Big Endian.
    static func iTunesNumber(_ data: Data) -> Int? {
        guard data.count >= 4 else { return nil }
        let bytes = [UInt8](data.prefix(4))
        let number = Int(bytes[2]) << 8 | Int(bytes[3])
        return number > 0 ? number : nil
    }

    /// Vorschlag für den Titelnamen auf der Disc: „Interpret - Titel“, sonst der Titel, sonst
    /// der Dateiname.
    public var suggestedTrackTitle: String {
        trackTitle(.artistTitle)
    }

    /// Titelname auf der Disc nach der Vorlage. Fehlt der Titel in der Datei, nimmt jede
    /// Vorlage den Dateinamen.
    public func trackTitle(_ template: TrackTitleTemplate) -> String {
        let title = self.title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let artist = self.artist?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        switch template {
        case .fileName:
            return fileName
        case .title:
            return title.isEmpty ? fileName : title
        case .artistTitle:
            switch (artist.isEmpty, title.isEmpty) {
            case (false, false): return "\(artist) - \(title)"
            case (true, false): return title
            default: return fileName
            }
        }
    }
}

/// Woraus der Titelname auf der Disc entsteht.
public enum TrackTitleTemplate: String, Sendable, CaseIterable {
    /// „Interpret - Titel“, ohne Interpret nur der Titel.
    case artistTitle
    /// Nur der Titel.
    case title
    /// Der Dateiname ohne Endung.
    case fileName
}

/// Dekodierte Audiodaten im Byteformat für SP.
public struct DecodedAudio: Sendable, Equatable {
    /// Datei mit den rohen PCM-Daten.
    public var url: URL
    /// Anzahl Bytes (4 pro Stereo-Sample).
    public var byteCount: Int
    /// Was eine Lautheitsanpassung bewirkt hat; `nil` ohne Anpassung.
    public var report: AdjustmentReport?

    public var sampleCount: Int { byteCount / AudioPipeline.bytesPerSample }
    public var duration: TimeInterval { Double(sampleCount) / AudioPipeline.sampleRate }
}

/// Nach ATRAC3 kodierte Audiodaten für LP2/LP4.
public struct EncodedAudio: Sendable, Equatable {
    /// Datei mit den aneinandergereihten ATRAC3-Frames.
    public var url: URL
    public var mode: LPMode
    /// Anzahl ATRAC3-Frames zu je 1024 Samples.
    public var frameCount: Int
    /// Dekodierte Stereo-Samples vor dem Auffüllen auf ganze Frames.
    public var sampleCount: Int
    /// Was eine Lautheitsanpassung bewirkt hat; `nil` ohne Anpassung.
    public var report: AdjustmentReport?

    public var byteCount: Int { frameCount * mode.frameSize }
    /// Spielzeit der Frames in Sekunden.
    public var duration: TimeInterval { Double(frameCount * ATRAC3Encoder.samplesPerFrame) / AudioPipeline.sampleRate }
}

public enum AudioPipeline {
    public static let sampleRate: Double = 44_100
    public static let channels = 2
    /// Bytes pro Stereo-Sample: 2 Kanäle × 16 Bit.
    public static let bytesPerSample = 4

    /// Liest Titel, Interpret, Album und Dauer.
    public static func metadata(of url: URL) async throws -> AudioMetadata {
        let asset = AVURLAsset(url: url)
        let items: [AVMetadataItem]
        let allItems: [AVMetadataItem]
        let duration: CMTime
        let isProtected: Bool
        do {
            (items, allItems, duration, isProtected) = try await asset.load(
                .commonMetadata, .metadata, .duration, .hasProtectedContent
            )
        } catch {
            // Geschützte Dateien aus dem iTunes Store lassen sich teils gar nicht öffnen.
            if url.pathExtension.lowercased() == "m4p" {
                return AudioMetadata(title: nil, artist: nil, album: nil, duration: 0,
                                     fileName: url.deletingPathExtension().lastPathComponent, isProtected: true)
            }
            throw AudioPipelineError.cannotRead(error.localizedDescription)
        }
        func string(_ identifier: AVMetadataIdentifier) async -> String? {
            guard let item = AVMetadataItem.metadataItems(from: items, filteredByIdentifier: identifier).first else {
                return nil
            }
            let value = try? await item.load(.stringValue)
            return value?.isEmpty == false ? value : nil
        }
        /// Titel- oder CD-Nummer: in ID3 als Text („3/12“), in MP4 als iTunes-Atom.
        func number(_ identifiers: [AVMetadataIdentifier]) async -> Int? {
            for identifier in identifiers {
                for item in AVMetadataItem.metadataItems(from: allItems, filteredByIdentifier: identifier) {
                    if let text = try? await item.load(.stringValue), let number = AudioMetadata.leadingNumber(text) {
                        return number
                    }
                    if let data = try? await item.load(.dataValue), let number = AudioMetadata.iTunesNumber(data) {
                        return number
                    }
                    if let value = try? await item.load(.numberValue), value.intValue > 0 {
                        return value.intValue
                    }
                }
            }
            return nil
        }
        /// Für die Sortiernamen in MP4 hat AVFoundation keine Konstanten.
        func iTunesIdentifier(_ key: String) -> AVMetadataIdentifier? {
            AVMetadataItem.identifier(forKey: key as NSString, keySpace: .iTunes)
        }
        func sortName(_ identifiers: [AVMetadataIdentifier?]) async -> String? {
            for case let identifier? in identifiers {
                for item in AVMetadataItem.metadataItems(from: allItems, filteredByIdentifier: identifier) {
                    if let text = try? await item.load(.stringValue)?.trimmingCharacters(in: .whitespaces), !text.isEmpty {
                        return text
                    }
                }
            }
            return nil
        }
        return AudioMetadata(
            title: await string(.commonIdentifierTitle),
            artist: await string(.commonIdentifierArtist),
            album: await string(.commonIdentifierAlbumName),
            duration: duration.isNumeric ? duration.seconds : 0,
            fileName: url.deletingPathExtension().lastPathComponent,
            trackNumber: await number([.iTunesMetadataTrackNumber, .id3MetadataTrackNumber]),
            discNumber: await number([.iTunesMetadataDiscNumber, .id3MetadataPartOfASet]),
            isProtected: isProtected || url.pathExtension.lowercased() == "m4p",
            titleSort: await sortName([iTunesIdentifier("sonm"), .id3MetadataTitleSortOrder]),
            artistSort: await sortName([iTunesIdentifier("soar"), .id3MetadataPerformerSortOrder]),
            albumArtist: await sortName([.iTunesMetadataAlbumArtist, .id3MetadataBand])
        )
    }

    /// Dekodiert die erste Audiospur nach 44,1 kHz / 16 Bit / Stereo / Big Endian und schreibt
    /// die rohen Daten nach `destination`. Mono wird auf beide Kanäle gelegt, mehr Kanäle
    /// werden auf Stereo heruntergemischt.
    /// - Parameters:
    ///   - adjustment: Lautheitsanpassung; ohne (oder neutral) bleiben die Daten bitgleich.
    ///   - progress: Anteil 0…1, gemessen an der Dauer laut Datei.
    /// - Throws: `CancellationError`, wenn die aufrufende Task abgebrochen wird.
    public static func decodeForSP(
        _ url: URL,
        to destination: URL,
        adjustment: LoudnessAdjustment? = nil,
        progress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> DecodedAudio {
        let source = try await AudioSource(url)
        return try await runBlocking { isCancelled in
            let handle = try createFile(at: destination)
            defer { try? handle.close() }
            guard let adjustment, !adjustment.isNeutral else {
                let written = try readPCM16(source, progress: progress, isCancelled: isCancelled) { bytes in
                    swapToBigEndian(&bytes)
                    try write(bytes, to: handle)
                }
                return DecodedAudio(url: destination, byteCount: written)
            }
            let processor = AdjustmentProcessor(adjustment)
            var samples: [Float] = []
            var written = 0
            func emit(_ output: [Float]) throws {
                var bytes = AdjustmentProcessor.pcm16(output)
                swapToBigEndian(&bytes)
                try write(bytes, to: handle)
                written += bytes.count
            }
            _ = try readPCM16(source, progress: progress, isCancelled: isCancelled) { bytes in
                convertToFloat(bytes, into: &samples)
                try emit(processor.process(samples))
            }
            try emit(processor.finish())
            return DecodedAudio(url: destination, byteCount: written, report: processor.report)
        }
    }

    /// Dekodiert wie `decodeForSP` und kodiert das Ergebnis mit atracdenc nach ATRAC3 für LP2
    /// oder LP4. `destination` enthält danach nur die aneinandergereihten Frames, so wie Web
    /// MiniDisc Pro sie überträgt.
    ///
    /// Wie dort bekommt der Encoder 16-Bit-PCM (ffmpeg „-ac 2 -ar 44100 -f wav“), von
    /// libsndfile als Float durch 32 768 geteilt; Dekodieren und Kodieren laufen hier nur
    /// gleichzeitig statt nacheinander.
    /// - Parameter progress: Anteil 0…1, gemessen an der Dauer laut Datei.
    /// - Throws: `CancellationError`, wenn die aufrufende Task abgebrochen wird.
    public static func encodeForLP(
        _ url: URL,
        mode: LPMode,
        to destination: URL,
        adjustment: LoudnessAdjustment? = nil,
        progress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> EncodedAudio {
        let source = try await AudioSource(url)
        return try await runBlocking { isCancelled in
            let encoder = try ATRAC3Encoder(mode: mode)
            let handle = try createFile(at: destination)
            defer { try? handle.close() }
            // Die Anpassung wirkt auf die Samples vor dem Encoder; ohne sie bleibt alles wie bisher.
            let processor = adjustment.flatMap { $0.isNeutral ? nil : AdjustmentProcessor($0) }
            var samples: [Float] = []
            let read = try readPCM16(source, progress: progress, isCancelled: isCancelled) { bytes in
                convertToFloat(bytes, into: &samples)
                try write(encoder.encode(processor?.process(samples) ?? samples), to: handle)
            }
            if let processor {
                try write(encoder.encode(processor.finish()), to: handle)
            }
            try write(encoder.finish(), to: handle)
            return EncodedAudio(
                url: destination, mode: mode, frameCount: encoder.frameCount, sampleCount: read / bytesPerSample,
                report: processor?.report
            )
        }
    }

    /// Die erste Audiospur einer Datei und ihre Dauer.
    struct AudioSource: @unchecked Sendable {
        // AVAsset und AVAssetTrack sind unveränderlich und dürfen zwischen Threads wandern.
        let asset: AVURLAsset
        let track: AVAssetTrack
        /// Dauer laut Datei in Sekunden, 0 wenn unbekannt.
        let seconds: Double

        init(_ url: URL) async throws {
            let asset = AVURLAsset(url: url)
            let tracks: [AVAssetTrack]
            let duration: CMTime
            do {
                (tracks, duration) = try await (asset.loadTracks(withMediaType: .audio), asset.load(.duration))
            } catch {
                throw AudioPipelineError.cannotRead(error.localizedDescription)
            }
            guard let track = tracks.first else { throw AudioPipelineError.noAudioTrack }
            self.asset = asset
            self.track = track
            seconds = duration.isNumeric && duration.seconds > 0 ? duration.seconds : 0
        }
    }

    /// Führt `body` auf einem eigenen Thread aus statt im Thread-Pool von Swift Concurrency.
    /// `copyNextSampleBuffer` blockiert; laufen mehr solche Aufrufe gleichzeitig, als der Pool
    /// Threads hat, wartet AVFoundation sonst auf einen freien Thread und alles steht.
    /// `isCancelled` meldet, ob die aufrufende Task abgebrochen wurde.
    static func runBlocking<T: Sendable>(
        _ body: @escaping @Sendable (_ isCancelled: @escaping @Sendable () -> Bool) throws -> T
    ) async throws -> T {
        let cancelled = CancelFlag()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                DispatchQueue.global(qos: .userInitiated).async {
                    continuation.resume(with: Result { try body { cancelled.isSet } })
                }
            }
        } onCancel: {
            cancelled.set()
        }
    }

    private final class CancelFlag: Sendable {
        private let value = Atomic<Bool>(false)
        var isSet: Bool { value.load(ordering: .relaxed) }
        func set() { value.store(true, ordering: .relaxed) }
    }

    /// Liest die Audiospur als 44,1 kHz, 16 Bit mit Vorzeichen, Stereo, verschränkt, Little
    /// Endian, und gibt die Bytes stückweise an `consume`. Gibt die Anzahl Bytes zurück. Blockiert.
    static func readPCM16(
        _ source: AudioSource,
        progress: (@Sendable (Double) -> Void)?,
        isCancelled: () -> Bool,
        consume: (inout Data) throws -> Void
    ) throws -> Int {
        let reader: AVAssetReader
        do {
            reader = try AVAssetReader(asset: source.asset)
        } catch {
            throw AudioPipelineError.cannotRead(error.localizedDescription)
        }
        var stereo = AudioChannelLayout()
        stereo.mChannelLayoutTag = kAudioChannelLayoutTag_Stereo
        let output = AVAssetReaderTrackOutput(track: source.track, outputSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: sampleRate,
            AVNumberOfChannelsKey: channels,
            AVChannelLayoutKey: Data(bytes: &stereo, count: MemoryLayout<AudioChannelLayout>.size),
            AVLinearPCMBitDepthKey: 16,
            AVLinearPCMIsFloatKey: false,
            // Im Speicher Little Endian; für SP werden die Bytes beim Schreiben getauscht. So
            // hängt das Ergebnis nicht davon ab, ob der Reader Big Endian liefern kann.
            AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false,
        ])
        output.alwaysCopiesSampleData = false
        guard reader.canAdd(output) else {
            throw AudioPipelineError.cannotRead(String(localized: "Ausgabeformat nicht möglich", bundle: .module))
        }
        reader.add(output)

        if isCancelled() { throw CancellationError() }
        guard reader.startReading() else {
            throw AudioPipelineError.cannotRead(
                reader.error?.localizedDescription ?? String(localized: "unbekannter Fehler", bundle: .module)
            )
        }
        defer { if reader.status == .reading { reader.cancelReading() } }
        var read = 0
        var lastReported = -1.0

        while let buffer = output.copyNextSampleBuffer() {
            if isCancelled() { throw CancellationError() }
            guard let block = CMSampleBufferGetDataBuffer(buffer) else { continue }
            let length = CMBlockBufferGetDataLength(block)
            guard length > 0 else { continue }
            var bytes = Data(count: length)
            let status = bytes.withUnsafeMutableBytes { raw in
                CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: length, destination: raw.baseAddress!)
            }
            guard status == kCMBlockBufferNoErr else {
                throw AudioPipelineError.cannotRead(String(localized: "Puffer \(status)", bundle: .module))
            }
            try consume(&bytes)
            read += length

            if let progress, source.seconds > 0 {
                let fraction = min(1, Double(read / bytesPerSample) / sampleRate / source.seconds)
                if fraction - lastReported >= 0.01 {
                    lastReported = fraction
                    progress(fraction)
                }
            }
        }
        if reader.status == .failed {
            throw AudioPipelineError.cannotRead(
                reader.error?.localizedDescription ?? String(localized: "unbekannter Fehler", bundle: .module)
            )
        }
        if isCancelled() { throw CancellationError() }
        progress?(1)
        return read
    }

    private static func createFile(at destination: URL) throws -> FileHandle {
        guard FileManager.default.createFile(atPath: destination.path, contents: nil) else {
            throw AudioPipelineError.cannotWrite(destination.path)
        }
        do {
            return try FileHandle(forWritingTo: destination)
        } catch {
            throw AudioPipelineError.cannotWrite(error.localizedDescription)
        }
    }

    private static func write(_ bytes: Data, to handle: FileHandle) throws {
        guard !bytes.isEmpty else { return }
        do {
            try handle.write(contentsOf: bytes)
        } catch {
            throw AudioPipelineError.cannotWrite(error.localizedDescription)
        }
    }

    /// 16-Bit-Samples (Little Endian) als Float im Bereich −1 … 1, wie libsndfile sie liest.
    static func convertToFloat(_ bytes: Data, into samples: inout [Float]) {
        let count = bytes.count / 2
        if samples.count != count {
            samples = [Float](repeating: 0, count: count)
        }
        bytes.withUnsafeBytes { raw in
            let source = raw.bindMemory(to: Int16.self)
            samples.withUnsafeMutableBufferPointer { target in
                vDSP.convertElements(of: source, to: &target)
                vDSP.multiply(1 / 32_768, target, result: &target)
            }
        }
    }

    /// Tauscht in 16-Bit-Samples die Bytes (Little → Big Endian).
    static func swapToBigEndian(_ data: inout Data) {
        data.withUnsafeMutableBytes { raw in
            guard let base = raw.baseAddress else { return }
            let samples = base.assumingMemoryBound(to: UInt16.self)
            for i in 0..<(raw.count / 2) {
                samples[i] = samples[i].byteSwapped
            }
        }
    }
}
