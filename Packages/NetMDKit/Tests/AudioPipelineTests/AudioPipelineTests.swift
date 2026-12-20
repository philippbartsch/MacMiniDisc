import AVFoundation
import Foundation
import Testing
@testable import AudioPipeline

/// Erzeugt Testdateien in einem eigenen temporären Ordner.
struct TestAudio {
    let folder: URL

    init() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("AudioPipelineTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    func cleanUp() { try? FileManager.default.removeItem(at: folder) }

    /// WAV, 44,1 kHz, 16 Bit, Stereo, in jedem Sample links `left`, rechts `right`.
    func constantWAV(left: Int16, right: Int16, samples: Int) throws -> URL {
        let url = folder.appendingPathComponent("konstant.wav")
        let format = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 44_100, channels: 2, interleaved: true)!
        let file = try AVAudioFile(forWriting: url, settings: format.settings, commonFormat: .pcmFormatInt16, interleaved: true)
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(samples))!
        buffer.frameLength = AVAudioFrameCount(samples)
        let data = buffer.int16ChannelData![0]
        for i in 0..<samples {
            data[2 * i] = left
            data[2 * i + 1] = right
        }
        try file.write(from: buffer)
        return url
    }

    /// Sinuston, Mono, Float, in beliebiger Abtastrate und Dateiart.
    func sine(seconds: Double, sampleRate: Double = 48_000, frequency: Double = 440,
              name: String = "sinus.caf", settings extra: [String: Any] = [:]) throws -> URL {
        let url = folder.appendingPathComponent(name)
        let format = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 1)!
        var settings = format.settings
        for (key, value) in extra { settings[key] = value }
        let file = try AVAudioFile(forWriting: url, settings: settings)
        let count = AVAudioFrameCount(seconds * sampleRate)
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: count)!
        buffer.frameLength = count
        let samples = buffer.floatChannelData![0]
        for i in 0..<Int(count) {
            samples[i] = Float(0.5 * sin(2 * .pi * frequency * Double(i) / sampleRate))
        }
        try file.write(from: buffer)
        return url
    }

    /// AAC in M4A mit Titel und Interpret in den Metadaten.
    func taggedM4A(title: String, artist: String, track: Int? = nil, disc: Int? = nil, titleSort: String? = nil,
                   album: String? = nil, albumArtist: String? = nil) async throws -> URL {
        let plain = try sine(seconds: 1, sampleRate: 44_100, name: "ohne-tags.m4a", settings: [
            AVFormatIDKey: kAudioFormatMPEG4AAC, AVEncoderBitRateKey: 128_000,
        ])
        let url = folder.appendingPathComponent("mit-tags.m4a")
        let export = AVAssetExportSession(asset: AVURLAsset(url: plain), presetName: AVAssetExportPresetPassthrough)!
        func item(_ identifier: AVMetadataIdentifier, _ value: String) -> AVMetadataItem {
            let item = AVMutableMetadataItem()
            item.identifier = identifier
            item.value = value as NSString
            return item
        }
        func number(_ identifier: AVMetadataIdentifier, _ value: Int) -> AVMetadataItem {
            let item = AVMutableMetadataItem()
            item.identifier = identifier
            item.value = Data([0, 0, 0, UInt8(value), 0, 12, 0, 0]) as NSData
            item.dataType = kCMMetadataBaseDataType_RawData as String
            return item
        }
        export.metadata = [item(.commonIdentifierTitle, title), item(.commonIdentifierArtist, artist)]
            + (titleSort.map { [item(AVMetadataItem.identifier(forKey: "sonm" as NSString, keySpace: .iTunes)!, $0)] } ?? [])
            + (track.map { [number(.iTunesMetadataTrackNumber, $0)] } ?? [])
            + (disc.map { [number(.iTunesMetadataDiscNumber, $0)] } ?? [])
            + (album.map { [item(.commonIdentifierAlbumName, $0)] } ?? [])
            + (albumArtist.map { [item(.iTunesMetadataAlbumArtist, $0)] } ?? [])
        try await export.export(to: url, as: .m4a)
        return url
    }
}

@Suite("Audio dekodieren für SP")
struct AudioPipelineTests {
    /// Byte-Reihenfolge und Verschränkung genau prüfen: links 0x1234, rechts -2.
    @Test func bigEndianInterleaved() async throws {
        let audio = try TestAudio()
        defer { audio.cleanUp() }
        let source = try audio.constantWAV(left: 0x1234, right: -2, samples: 1000)

        let decoded = try await AudioPipeline.decodeForSP(source, to: audio.folder.appendingPathComponent("out.raw"))
        let bytes = [UInt8](try Data(contentsOf: decoded.url))
        #expect(decoded.byteCount == 4000)
        #expect(decoded.sampleCount == 1000)
        #expect(bytes.count == 4000)
        for i in stride(from: 0, to: bytes.count, by: 4) where Array(bytes[i..<(i + 4)]) != [0x12, 0x34, 0xff, 0xfe] {
            Issue.record("Sample \(i / 4): \(bytes[i..<(i + 4)].map { String(format: "%02x", $0) })")
            break
        }
    }

    /// Mono mit 48 kHz wird zu Stereo mit 44,1 kHz, beide Kanäle gleich.
    @Test func monoIsResampledAndDoubled() async throws {
        let audio = try TestAudio()
        defer { audio.cleanUp() }
        let source = try audio.sine(seconds: 1)

        var fractions: [Double] = []
        let collected = Collected()
        let decoded = try await AudioPipeline.decodeForSP(source, to: audio.folder.appendingPathComponent("out.raw")) {
            collected.add($0)
        }
        fractions = collected.values
        #expect(abs(decoded.sampleCount - 44_100) <= 441)
        #expect(abs(decoded.duration - 1) < 0.01)
        #expect(fractions.last == 1)

        let bytes = [UInt8](try Data(contentsOf: decoded.url))
        var maximum: Int16 = 0
        for i in stride(from: 0, to: bytes.count, by: 4) {
            let left = Int16(bitPattern: UInt16(bytes[i]) << 8 | UInt16(bytes[i + 1]))
            let right = Int16(bitPattern: UInt16(bytes[i + 2]) << 8 | UInt16(bytes[i + 3]))
            #expect(left == right)
            if left != right { break }
            maximum = max(maximum, left)
        }
        // Amplitude 0,5 → etwa 16 383 (Big Endian richtig gelesen, sonst Unsinn).
        #expect(abs(Int(maximum) - 16_383) < 400)
    }

    @Test func metadataFromTags() async throws {
        let audio = try TestAudio()
        defer { audio.cleanUp() }
        let url = try await audio.taggedM4A(title: "Sinus", artist: "MacMiniDisc")
        let metadata = try await AudioPipeline.metadata(of: url)
        #expect(metadata.title == "Sinus")
        #expect(metadata.artist == "MacMiniDisc")
        #expect(metadata.suggestedTrackTitle == "MacMiniDisc - Sinus")
        #expect(abs(metadata.duration - 1) < 0.1)

        let decoded = try await AudioPipeline.decodeForSP(url, to: audio.folder.appendingPathComponent("aac.raw"))
        #expect(abs(decoded.duration - 1) < 0.1)
    }

    @Test("Album und Albuminterpret aus den Tags")
    func albumFromTags() async throws {
        let audio = try TestAudio()
        defer { audio.cleanUp() }
        let url = try await audio.taggedM4A(title: "Sinus", artist: "Gast", album: "Testalbum", albumArtist: "MacMiniDisc")
        let metadata = try await AudioPipeline.metadata(of: url)
        #expect(metadata.album == "Testalbum")
        #expect(metadata.albumArtist == "MacMiniDisc")
        let other = try TestAudio()
        defer { other.cleanUp() }
        let plain = try await AudioPipeline.metadata(of: try await other.taggedM4A(title: "Sinus", artist: "Gast"))
        #expect(plain.album == nil && plain.albumArtist == nil)
    }

    @Test func fileNameWithoutTags() async throws {
        let audio = try TestAudio()
        defer { audio.cleanUp() }
        let url = try audio.sine(seconds: 0.5, name: "Mein Titel.caf")
        let metadata = try await AudioPipeline.metadata(of: url)
        #expect(metadata.title == nil)
        #expect(metadata.suggestedTrackTitle == "Mein Titel")
    }

    @Test func suggestedTitle() {
        func meta(_ title: String?, _ artist: String?) -> AudioMetadata {
            AudioMetadata(title: title, artist: artist, album: nil, duration: 0, fileName: "datei")
        }
        #expect(meta("Song", "Band").suggestedTrackTitle == "Band - Song")
        #expect(meta("Song", nil).suggestedTrackTitle == "Song")
        #expect(meta(nil, "Band").suggestedTrackTitle == "datei")
        #expect(meta("  ", " ").suggestedTrackTitle == "datei")
    }

    @Test("Japanische Titel kommen in den vollbreiten Titel")
    func fullWidthTitles() {
        let japanese = AudioMetadata(title: "夜に駆ける", artist: "YOASOBI", album: nil, duration: 0, fileName: "01")
        #expect(japanese.trackTitles(.artistTitle) == ("YOASOBI - 夜に駆ける", "YOASOBI - 夜に駆ける"))
        #expect(japanese.trackTitles(.title) == ("夜に駆ける", "夜に駆ける"))

        var withReading = japanese
        withReading.titleSort = "ヨルニカケル"
        #expect(withReading.trackTitles(.artistTitle) == ("YOASOBI - ヨルニカケル", "YOASOBI - 夜に駆ける"))
        #expect(withReading.trackTitles(.fileName) == ("01", ""))

        let latin = AudioMetadata(title: "Über den Wolken", artist: "Reinhard Mey", album: nil, duration: 0, fileName: "x")
        #expect(latin.trackTitles(.artistTitle) == ("Reinhard Mey - Über den Wolken", ""))
        #expect(AudioMetadata.containsJapanese("ｶﾀｶﾅ"))
        #expect(!AudioMetadata.containsJapanese("Ça va – 3 €"))
    }

    @Test("Titelname nach Vorlage")
    func titleTemplates() {
        func meta(_ title: String?, _ artist: String?) -> AudioMetadata {
            AudioMetadata(title: title, artist: artist, album: nil, duration: 0, fileName: "01 datei")
        }
        #expect(meta("Song", "Band").trackTitle(.artistTitle) == "Band - Song")
        #expect(meta("Song", "Band").trackTitle(.title) == "Song")
        #expect(meta("Song", "Band").trackTitle(.fileName) == "01 datei")
        #expect(meta(" Song ", nil).trackTitle(.title) == "Song")
        #expect(meta(nil, "Band").trackTitle(.title) == "01 datei")
        #expect(meta(nil, "Band").trackTitle(.artistTitle) == "01 datei")
    }

    @Test func notAudio() async throws {
        let audio = try TestAudio()
        defer { audio.cleanUp() }
        let url = audio.folder.appendingPathComponent("text.wav")
        try Data("kein Audio".utf8).write(to: url)
        await #expect(throws: AudioPipelineError.self) {
            _ = try await AudioPipeline.decodeForSP(url, to: audio.folder.appendingPathComponent("x.raw"))
        }
    }

    @Test func cancellation() async throws {
        let audio = try TestAudio()
        defer { audio.cleanUp() }
        let source = try audio.sine(seconds: 30)
        let task = Task {
            try await AudioPipeline.decodeForSP(source, to: audio.folder.appendingPathComponent("out.raw"))
        }
        task.cancel()
        await #expect(throws: CancellationError.self) { _ = try await task.value }
    }

    @Test func byteSwap() {
        var data = Data([0x34, 0x12, 0xfe, 0xff])
        AudioPipeline.swapToBigEndian(&data)
        #expect([UInt8](data) == [0x12, 0x34, 0xff, 0xfe])
    }
}

/// Sammelt Fortschrittswerte aus einem @Sendable-Callback.
final class Collected: @unchecked Sendable {
    private let lock = NSLock()
    private var storage: [Double] = []
    func add(_ value: Double) { lock.withLock { storage.append(value) } }
    var values: [Double] { lock.withLock { storage } }
}
