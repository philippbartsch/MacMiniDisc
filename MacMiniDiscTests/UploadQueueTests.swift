import AVFoundation
import Foundation
import NetMDKit
import Testing
@testable import MacMiniDisc

/// Die Warteschlange ohne Gerät: Freigeben mit „Übertragen“, Platz, Abbrechen und das
/// Kodieren im Voraus.
@MainActor
@Suite("Warteschlange mit „Übertragen“")
final class UploadQueueTests {
    let folder: URL
    /// Eigene Einstellungen, damit die der App unberührt bleiben.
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

    private func makeQueue() -> UploadQueue {
        UploadQueue(workFolder: folder.appendingPathComponent("Arbeit", isDirectory: true),
                    defaults: UserDefaults(suiteName: settingsName)!)
    }

    private func item(_ title: String, mode: RecordingMode = .sp, duration: TimeInterval = 60, url: URL? = nil) -> UploadItem {
        UploadItem(id: UUID(), url: url ?? folder.appendingPathComponent("\(title).wav"), title: title,
                   duration: duration, mode: mode)
    }

    private func disc(leftSeconds: Int) -> Disc {
        Disc(title: "Test Disc", fullWidthTitle: "", writable: true, writeProtected: false,
             usedFrames: 0, totalFrames: 80 * 60 * 512, leftFrames: leftSeconds * 512, trackCount: 0, groups: [])
    }

    /// Sinuston, Stereo, 44,1 kHz.
    private func sine(_ name: String, seconds: Double) throws -> URL {
        let url = folder.appendingPathComponent(name)
        let format = AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 2)!
        let file = try AVAudioFile(forWriting: url, settings: format.settings)
        let count = AVAudioFrameCount(seconds * 44_100)
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: count)!
        buffer.frameLength = count
        for channel in 0..<2 {
            let samples = buffer.floatChannelData![channel]
            for i in 0..<Int(count) { samples[i] = Float(0.4 * sin(2 * .pi * 440 * Double(i) / 44_100)) }
        }
        try file.write(from: buffer)
        return url
    }

    /// Wartet, bis das Kodieren im Voraus durch ist.
    private func settle(_ queue: UploadQueue) async {
        while let task = queue.preparingAhead { await task.value }
    }

    @Test("Neue Titel warten auf „Übertragen“, danach kommen sie in ihrer Reihenfolge")
    func heldUntilReleased() {
        let queue = makeQueue()
        queue.append([item("A"), item("B")], release: false)
        #expect(queue.nextJob()?.id == nil)
        #expect(queue.heldItems.map(\.title) == ["A", "B"])
        #expect(!queue.hasReleasedWaitingItems)

        queue.releaseWaiting()
        #expect(queue.heldItems.isEmpty)
        #expect(queue.nextJob()?.title == "A")
        #expect(queue.nextJob()?.title == "B")
        #expect(queue.nextJob()?.id == nil)
    }

    @Test("„Übertragung sofort starten“: gleich freigegeben")
    func releasedImmediately() {
        let queue = makeQueue()
        queue.append([item("A")], release: true)
        #expect(queue.hasReleasedWaitingItems)
        #expect(queue.nextJob()?.title == "A")
    }

    @Test("Während einer Übertragung hinzugefügt: wartet bis zum nächsten Klick")
    func addedDuringTransferWaits() {
        let queue = makeQueue()
        queue.append([item("A")], release: true)
        #expect(queue.nextJob()?.title == "A")
        queue.append([item("B")], release: false)
        #expect(queue.nextJob()?.id == nil)
        #expect(queue.remainingCount == 1)
        queue.releaseWaiting()
        #expect(queue.remainingCount == 2)
        #expect(queue.nextJob()?.title == "B")
    }

    @Test("Der Knopf zeigt Anzahl und Dauer; reicht der Platz nicht, geht er nicht")
    func startState() {
        let queue = makeQueue()
        #expect(queue.startState(disc: disc(leftSeconds: 600)) == .nothingWaiting)

        queue.append([item("A", duration: 60), item("B", duration: 90)], release: false)
        #expect(queue.startState(disc: disc(leftSeconds: 600)) == .ready(count: 2, duration: 150))
        guard case .doesNotFit(let count, let duration, let message) = queue.startState(disc: disc(leftSeconds: 100)) else {
            Issue.record("Hätte nicht passen dürfen")
            return
        }
        #expect(count == 2)
        #expect(duration == 150)
        #expect(message.hasPrefix("Auf der Disc fehlen"))
    }

    @Test("Platz: LP-Titel zählen nach ihrem Modus, laufende Titel zählen mit")
    func startStateCountsModesAndRunningTitles() {
        let queue = makeQueue()
        queue.append([item("LP4", mode: .lp4, duration: 200)], release: false)
        // 200 s LP4 brauchen gut 50 s SP-Zeit.
        #expect(queue.startState(disc: disc(leftSeconds: 60)) == .ready(count: 1, duration: 200))

        queue.releaseWaiting()
        _ = queue.nextJob()
        queue.append([item("SP", duration: 30)], release: false)
        guard case .doesNotFit = queue.startState(disc: disc(leftSeconds: 60)) else {
            Issue.record("Der laufende LP4-Titel hätte mitzählen müssen")
            return
        }
        #expect(queue.startState(disc: disc(leftSeconds: 120)) == .ready(count: 1, duration: 30))
    }

    @Test("Abbrechen trifft nur freigegebene Titel")
    func cancelKeepsHeldTitles() {
        let queue = makeQueue()
        queue.append([item("A")], release: true)
        queue.append([item("B")], release: false)
        queue.cancel()
        #expect(queue.items.map(\.state) == [.cancelled, .waiting])
        #expect(queue.heldItems.map(\.title) == ["B"])
    }

    @Test("Abbrechen während der Übertragung: ein schon aufbereiteter Titel wird nicht mehr übertragen")
    func cancelDuringTransferDropsPreparedTitle() async throws {
        let queue = makeQueue()
        let a = item("A", duration: 1, url: try sine("a.wav", seconds: 1))
        let b = item("B", duration: 1, url: try sine("b.wav", seconds: 1))
        let c = item("C", duration: 1, url: try sine("c.wav", seconds: 1))
        queue.append([a, b, c], release: true)
        queue.beginRunForTests()

        // A wird übertragen, B ist währenddessen schon fertig aufbereitet.
        let jobA = try #require(queue.nextJob())
        _ = try await queue.prepare(jobA)
        #expect(queue.beginTransfer(jobA.id))
        let jobB = try #require(queue.nextJob())
        _ = try await queue.prepare(jobB)
        let fileB = queue.workFolder.appendingPathComponent(b.id.uuidString)
        #expect(FileManager.default.fileExists(atPath: fileB.path))

        queue.cancel()
        #expect(queue.isCancelling)
        #expect(queue.isTransferringTrack)
        // A läuft zu Ende; B und C sind sofort abgebrochen, wie wartende Titel bisher.
        #expect(queue.items.map(\.state) == [.transferring(0), .cancelled, .cancelled])
        #expect(!FileManager.default.fileExists(atPath: fileB.path))
        #expect(!queue.beginTransfer(jobB.id))
        #expect(queue.nextJob()?.id == nil)
    }

    @Test("Abbrechen, solange nur aufbereitet wird, endet sofort")
    func cancelWhilePreparingEndsAtOnce() async throws {
        let queue = makeQueue()
        let a = item("A", duration: 1, url: try sine("a.wav", seconds: 1))
        queue.append([a], release: true)
        queue.beginRunForTests()
        let job = try #require(queue.nextJob())
        queue.cancel()
        #expect(!queue.isTransferringTrack)
        #expect(queue.items.map(\.state) == [.cancelled])
        #expect(!queue.beginTransfer(job.id))
    }

    @Test("Umsortieren und Umbenennen vor dem Übertragen")
    func reorderAndRename() {
        let queue = makeQueue()
        let a = item("A"), b = item("B"), c = item("C")
        queue.append([a, b, c], release: false)
        queue.move(c.id, before: a.id)
        #expect(queue.items.map(\.title) == ["C", "A", "B"])
        queue.move(c.id, before: nil)
        #expect(queue.items.map(\.title) == ["A", "B", "C"])

        queue.rename(b.id, title: "Neu", fullWidthTitle: "ノイ")
        #expect(queue.items[1].title == "Neu")
        #expect(queue.items[1].fullWidthTitle == "ノイ")
        queue.releaseWaiting()
        #expect(queue.nextJob()?.title == "A")
        #expect(queue.nextJob()?.fullWidthTitle == "ノイ")
    }

    @Test("LP-Titel werden im Voraus kodiert und dann ohne Wartezeit übertragen")
    func lpIsPreparedAhead() async throws {
        let queue = makeQueue()
        let lp = item("LP2", mode: .lp2, duration: 2, url: try sine("lp.wav", seconds: 2))
        let sp = item("SP", duration: 1, url: try sine("sp.wav", seconds: 1))
        queue.append([lp, sp], release: false)
        await settle(queue)

        #expect(queue.items[0].preparedFraction == 1)
        #expect(queue.items[1].preparedFraction == nil)
        let file = queue.workFolder.appendingPathComponent(lp.id.uuidString)
        #expect(FileManager.default.fileExists(atPath: file.path))

        queue.releaseWaiting()
        let job = try #require(queue.nextJob())
        #expect(job.format == .lp2)
        let start = Date()
        let data = try await queue.prepare(job)
        #expect(Date().timeIntervalSince(start) < 0.5)
        #expect(data.count % 384 == 0)
        #expect(data.count / 384 == 87)

        let spJob = try #require(queue.nextJob())
        let pcm = try await queue.prepare(spJob)
        #expect(pcm.count == 44_100 * 4)
    }

    @Test("Ein entfernter Titel verliert seine kodierten Daten")
    func removeDeletesPreparedData() async throws {
        let queue = makeQueue()
        let lp = item("LP4", mode: .lp4, duration: 1, url: try sine("lp4.wav", seconds: 1))
        queue.append([lp], release: false)
        await settle(queue)
        let file = queue.workFolder.appendingPathComponent(lp.id.uuidString)
        #expect(FileManager.default.fileExists(atPath: file.path))
        queue.remove(lp.id)
        #expect(!FileManager.default.fileExists(atPath: file.path))
        #expect(queue.items.isEmpty)
    }

    @Test("Lässt sich ein LP-Titel nicht kodieren, steht der Fehler gleich dran")
    func preparationFailureShowsUp() async throws {
        let queue = makeQueue()
        let broken = folder.appendingPathComponent("kaputt.wav")
        try Data("kein Audio".utf8).write(to: broken)
        queue.append([item("Kaputt", mode: .lp2, url: broken)], release: false)
        await settle(queue)
        guard case .failed = queue.items[0].state else {
            Issue.record("Erwartet: fehlgeschlagen, ist \(queue.items[0].state)")
            return
        }
        #expect(queue.heldItems.isEmpty)
    }

    @Test("Fortschritt und offene Titel zählen nur die Übertragung, nicht wartende Titel")
    func progressIgnoresHeldTitles() {
        let queue = makeQueue()
        queue.append([item("A", duration: 60)], release: true)
        queue.append([item("B", duration: 600)], release: false)
        #expect(queue.remainingCount == 1)
        #expect(queue.runCounts.total == 1)
    }
}
