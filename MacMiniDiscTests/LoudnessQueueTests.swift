import AudioPipeline
import AVFoundation
import Foundation
import Testing
@testable import MacMiniDisc

@Suite("Lautstärke angleichen: Planung und Anzeige")
struct LoudnessPlannerTests {
    /// Messung eines Sinus mit `level` dBFS (= LUFS), `seconds` lang.
    private func measurement(level: Double, seconds: Double = 5) -> LoudnessMeasurement {
        let amplitude = Float(pow(10, level / 20))
        var samples = [Float](repeating: 0, count: Int(2 * seconds * 44_100))
        for i in 0..<(samples.count / 2) {
            let value = amplitude * Float(sin(2 * .pi * 1000 * Double(i) / 44_100))
            samples[2 * i] = value
            samples[2 * i + 1] = value
        }
        let meter = LoudnessMeter()
        meter.process(samples)
        return meter.finish()
    }

    private func item(_ title: String, album: String? = nil, loudness: LoudnessState) -> UploadItem {
        var item = UploadItem(id: UUID(), url: URL(fileURLWithPath: "/tmp/\(title).wav"), title: title, duration: 5)
        item.albumKey = album
        item.loudness = loudness
        return item
    }

    @Test("Album-Schlüssel aus Album und Albuminterpret")
    func albumKey() {
        #expect(LoudnessPlanner.albumKey(album: "Blau", albumArtist: "Band") != LoudnessPlanner.albumKey(album: "Blau", albumArtist: "Andere"))
        #expect(LoudnessPlanner.albumKey(album: "Blau", albumArtist: nil) == "Blau")
        #expect(LoudnessPlanner.albumKey(album: " Blau ", albumArtist: " ") == "Blau")
        #expect(LoudnessPlanner.albumKey(album: nil, albumArtist: "Band") == nil)
        #expect(LoudnessPlanner.albumKey(album: "  ", albumArtist: "Band") == nil)
    }

    @Test("Pro Titel: wartet auf die Messung, dann Ziel minus Lautheit")
    func perTrack() throws {
        let quiet = item("leise", loudness: .measured(measurement(level: -30)))
        let pending = item("offen", loudness: .measuring)
        let broken = item("kaputt", loudness: .failed("defekt"))
        let items = [quiet, pending, broken]
        #expect(LoudnessPlanner.status(for: quiet, in: items, mode: .off, target: -16) == .off)
        #expect(LoudnessPlanner.status(for: pending, in: items, mode: .track, target: -16) == .waiting)
        #expect(LoudnessPlanner.status(for: broken, in: items, mode: .track, target: -16) == .unmeasurable)
        guard case .ready(let adjustment) = LoudnessPlanner.status(for: quiet, in: items, mode: .track, target: -16) else {
            Issue.record("keine Anpassung")
            return
        }
        #expect(abs(adjustment.gain - 14) < 0.1)
        #expect(adjustment.ceiling == nil)
        // Anderes Ziel, andere Anpassung.
        let louder = LoudnessPlanner.status(for: quiet, in: items, mode: .track, target: -12).adjustment
        #expect(abs((louder?.gain ?? 0) - 18) < 0.1)
    }

    @Test("Pro Album: gemeinsame Anpassung, erst wenn alle Titel gemessen sind")
    func perAlbum() throws {
        let a = item("A", album: "Blau", loudness: .measured(measurement(level: -30)))
        let b = item("B", album: "Blau", loudness: .measured(measurement(level: -20)))
        let single = item("C", loudness: .measured(measurement(level: -20)))
        let items = [a, b, single]
        let gainA = try #require(LoudnessPlanner.status(for: a, in: items, mode: .album, target: -16).adjustment?.gain)
        let gainB = try #require(LoudnessPlanner.status(for: b, in: items, mode: .album, target: -16).adjustment?.gain)
        #expect(gainA == gainB)
        // Album bei etwa −22,6 LUFS.
        #expect(abs(gainA - 6.6) < 0.15, "\(gainA)")
        // Ohne Album pro Titel.
        let gainC = try #require(LoudnessPlanner.status(for: single, in: items, mode: .album, target: -16).adjustment?.gain)
        #expect(abs(gainC - 4) < 0.1)
        // Fehlt eine Messung des Albums, wartet es.
        let waiting = item("D", album: "Blau", loudness: .pending)
        #expect(LoudnessPlanner.status(for: a, in: items + [waiting], mode: .album, target: -16) == .waiting)
        #expect(Set(LoudnessPlanner.dependencies(of: a, in: items + [waiting], mode: .album)) == [a.id, b.id, waiting.id])
        #expect(LoudnessPlanner.dependencies(of: a, in: items, mode: .track) == [a.id])
        #expect(LoudnessPlanner.dependencies(of: a, in: items, mode: .off).isEmpty)
    }

    @Test("Anzeige in der Warteschlange")
    func labels() {
        let german = Locale(identifier: "de_DE")
        #expect(LoudnessLabel.gainText(LoudnessAdjustment(gain: -6.84), locale: german) == "−6,8 dB")
        #expect(LoudnessLabel.gainText(LoudnessAdjustment(gain: 3.1), locale: german) == "+3,1 dB")
        #expect(LoudnessLabel.gainText(LoudnessAdjustment(gain: 4, ceiling: -1, limiting: 2), locale: german) == "+4,0 dB (begrenzt)")
        #expect(LoudnessLabel.gainText(LoudnessAdjustment(gain: 0), locale: german) == "0,0 dB")
        #expect(LoudnessLabel.number(-16, locale: german) == "−16,0")
        #expect(LoudnessLabel.number(-6.84, locale: Locale(identifier: "en_US")) == "−6.8")

        #expect(LoudnessLabel.make(state: .measuring, status: .waiting, applied: nil, mode: .track)?.text == "misst …")
        #expect(LoudnessLabel.make(state: .measuring, status: .off, applied: nil, mode: .off) == nil)
        let measured = measurement(level: -10)
        let label = LoudnessLabel.make(state: .measured(measured), status: .ready(LoudnessAdjustment(gain: -6)),
                                       applied: nil, mode: .track, locale: german)
        #expect(label?.text == "−10,0 LUFS · −6,0 dB")
        #expect(label?.isLimited == false)
        let applied = LoudnessLabel.make(state: .measured(measured), status: .off,
                                         applied: LoudnessAdjustment(gain: 4, ceiling: -1, limiting: 4, isReduced: true), mode: .off,
                                         locale: german)
        #expect(applied?.text == "+4,0 dB (begrenzt)")
        #expect(applied?.isLimited == true)
    }
}

@MainActor
@Suite("Lautstärke angleichen in der Warteschlange")
final class LoudnessQueueTests {
    let folder: URL
    let settingsName = "local.macminidisc.tests.\(UUID().uuidString)"

    init() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("MacMiniDiscTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    deinit {
        try? FileManager.default.removeItem(at: folder)
        UserDefaults.standard.removePersistentDomain(forName: settingsName)
        let file = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Preferences/\(settingsName).plist")
        try? FileManager.default.removeItem(at: file)
    }

    /// Sinus 1 kHz, Stereo, 44,1 kHz, 16 Bit, Spitzenpegel `level` dBFS.
    private func sine(_ name: String, level: Double, seconds: Double) throws -> URL {
        let url = folder.appendingPathComponent(name)
        let format = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 44_100, channels: 2, interleaved: true)!
        let file = try AVAudioFile(forWriting: url, settings: format.settings, commonFormat: .pcmFormatInt16, interleaved: true)
        let frames = Int(seconds * 44_100)
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(frames))!
        buffer.frameLength = AVAudioFrameCount(frames)
        let data = buffer.int16ChannelData![0]
        let amplitude = pow(10, level / 20) * 32_767
        for i in 0..<frames {
            let value = Int16((amplitude * sin(2 * .pi * 1000 * Double(i) / 44_100)).rounded())
            data[2 * i] = value
            data[2 * i + 1] = value
        }
        try file.write(from: buffer)
        return url
    }

    private func waitForMeasurements(_ queue: UploadQueue) async throws {
        for _ in 0..<500 where queue.measuringCount > 0 {
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(queue.measuringCount == 0)
    }

    @Test("Gemessen beim Einreihen, übertragen mit Anpassung, Ergebnis bei −16 LUFS")
    func measuresAndAdjusts() async throws {
        let queue = UploadQueue(workFolder: folder.appendingPathComponent("Arbeit", isDirectory: true),
                                defaults: UserDefaults(suiteName: settingsName)!)
        #expect(queue.loudnessMode == .off)
        queue.loudnessMode = .track
        queue.mode = .sp
        let quiet = UploadItem(id: UUID(), url: try sine("leise.wav", level: -30, seconds: 3), title: "leise", duration: 3)
        let loud = UploadItem(id: UUID(), url: try sine("laut.wav", level: -6, seconds: 3), title: "laut", duration: 3)
        queue.append([quiet, loud], release: false)
        try await waitForMeasurements(queue)

        #expect(abs((queue.adjustmentStatus(for: queue.items[0]).adjustment?.gain ?? 0) - 14) < 0.1)
        #expect(abs((queue.adjustmentStatus(for: queue.items[1]).adjustment?.gain ?? 0) - -10) < 0.1)

        queue.releaseWaiting()
        let job = try #require(queue.nextJob())
        let pcm = try await queue.prepare(job)
        #expect(pcm.count == 3 * 44_100 * 4)
        let samples = pcm.withUnsafeBytes { raw in
            raw.bindMemory(to: UInt16.self).map { Float(Int16(bitPattern: $0.byteSwapped)) / 32_768 }
        }
        let meter = LoudnessMeter()
        meter.process(samples)
        let result = try #require(meter.finish().integratedLoudness)
        #expect(abs(result - -16) < 0.1, "\(result)")
        #expect(abs((queue.items[0].appliedAdjustment?.gain ?? 0) - 14) < 0.1)
    }

    @Test("Pro Album: Ein Album, das noch von der CD kommt, wird erst danach im Voraus kodiert")
    func arrivingAlbumIsPreparedAfterwards() async throws {
        let queue = UploadQueue(workFolder: folder.appendingPathComponent("Arbeit", isDirectory: true),
                                defaults: UserDefaults(suiteName: settingsName)!)
        queue.mode = .lp2
        queue.loudnessMode = .album
        let key = LoudnessPlanner.albumKey(album: "Nachtfahrt", albumArtist: "Die Lichter")
        queue.albumArriving(key)
        let metadata = AudioMetadata(title: "Eins", artist: "Die Lichter", album: "Nachtfahrt", duration: 2,
                                     fileName: "1 Eins", trackNumber: 1, albumArtist: "Die Lichter")
        let first = queue.makeItem(url: try sine("eins.wav", level: -20, seconds: 2), metadata: metadata,
                                   mode: .lp2, template: .title, isTemporaryCopy: false)
        #expect(first.albumKey == key)
        queue.append([first], release: false)
        try await waitForMeasurements(queue)
        // Gemessen ist der erste Titel, kodiert noch nicht: Die Anpassung des Albums steht erst fest,
        // wenn alle Titel eingelesen sind.
        #expect(queue.preparingAhead == nil)
        let file = queue.workFolder.appendingPathComponent(first.id.uuidString)
        #expect(!FileManager.default.fileExists(atPath: file.path))

        queue.albumArrived(key)
        #expect(queue.preparingAhead != nil)
        while let task = queue.preparingAhead { await task.value }
        #expect(FileManager.default.fileExists(atPath: file.path))
    }

    @Test("Aus: Titel bleiben bitgleich; Umschalten verwirft im Voraus kodierte LP-Daten")
    func offAndSwitching() async throws {
        let queue = UploadQueue(workFolder: folder.appendingPathComponent("Arbeit", isDirectory: true),
                                defaults: UserDefaults(suiteName: settingsName)!)
        queue.mode = .lp2
        let lp = UploadItem(id: UUID(), url: try sine("lp.wav", level: -20, seconds: 2), title: "lp", duration: 2, mode: .lp2)
        queue.append([lp], release: false)
        while let task = queue.preparingAhead { await task.value }
        try await waitForMeasurements(queue)
        while let task = queue.preparingAhead { await task.value }
        let file = queue.workFolder.appendingPathComponent(lp.id.uuidString)
        let plain = try Data(contentsOf: file)

        queue.loudnessMode = .track
        while let task = queue.preparingAhead { await task.value }
        let adjusted = try Data(contentsOf: file)
        #expect(adjusted.count == plain.count)
        #expect(adjusted != plain)

        queue.loudnessMode = .off
        while let task = queue.preparingAhead { await task.value }
        #expect(try Data(contentsOf: file) == plain)
    }
}
