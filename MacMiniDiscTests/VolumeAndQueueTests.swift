import AudioCD
import Foundation
import NetMDKit
import Testing
@testable import MacMiniDisc

/// Lautstärke der Audio-CD im Mini-Player: Standard, Grenzen, Kurve und dass die App sie sich
/// merkt. Gespielt wird nichts Hörbares, die Dateien gibt es nicht.
@MainActor
@Suite("Lautstärke der Audio-CD")
final class CDVolumeTests {
    let settingsName = "local.macminidisc.tests.\(UUID().uuidString)"

    deinit {
        UserDefaults.standard.removePersistentDomain(forName: settingsName)
        let file = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Preferences/\(settingsName).plist")
        try? FileManager.default.removeItem(at: file)
    }

    private var settings: UserDefaults { UserDefaults(suiteName: settingsName)! }

    @Test("Ohne gemerkten Wert ganz laut; der Wert bleibt über einen Neustart")
    func remembered() {
        let player = CDPlayer(defaults: settings)
        #expect(player.volume == 1)
        player.volume = 0.4
        #expect(CDPlayer(defaults: settings).volume == 0.4)
    }

    @Test("Gemerkte Werte außerhalb von 0…1 werden begrenzt")
    func clamped() {
        settings.set(3.5, forKey: SettingsKey.cdVolume)
        #expect(CDPlayer(defaults: settings).volume == 1)
        settings.set(-1.0, forKey: SettingsKey.cdVolume)
        #expect(CDPlayer(defaults: settings).volume == 0)
        #expect(CDPlayer.clamped(.nan) == 1)
    }

    @Test("Kurve: stumm, Mitte etwa 12 dB leiser, ganz laut")
    func gain() {
        #expect(CDPlayer.gain(for: 0) == 0)
        #expect(CDPlayer.gain(for: 1) == 1)
        #expect(CDPlayer.gain(for: 0.5) == 0.25)
        #expect(CDPlayer.gain(for: 2) == 1)
        let decibels = 20 * log10(CDPlayer.gain(for: 0.5))
        #expect(abs(decibels + 12) < 0.1)
    }

    @Test("Der Mac spielt mit der eingestellten Lautstärke, auch wenn sie sich während der Wiedergabe ändert")
    func appliedWhilePlaying() {
        let player = CDPlayer(defaults: settings)
        player.volume = 0.5
        #expect(player.appliedGain == nil)
        let folder = URL(filePath: "/Volumes/Nachtfahrt-gibt-es-nicht", directoryHint: .isDirectory)
        player.load([1: folder.appending(path: "1 Titel.aiff"), 2: folder.appending(path: "2 Titel.aiff")])
        player.play(track: 1)
        #expect(player.appliedGain == 0.25)
        player.volume = 0.2
        #expect(abs((player.appliedGain ?? 0) - 0.04) < 0.0001)
        player.stop()
    }
}

/// Die Warteschlange ohne Player oder Disc: Titel kommen hinein, nur „Übertragen“ wartet.
@MainActor
@Suite("Warteschlange ohne Player")
struct QueueWithoutPlayerTests {
    private func item(_ title: String) -> UploadItem {
        UploadItem(id: UUID(), url: URL(filePath: "/tmp/gibt-es-nicht-\(title).wav"), title: title, duration: 60)
    }

    @Test("Titel hinzufügen geht ohne Player; Übertragen nicht, und die App sagt, woran es liegt")
    func addWithoutPlayer() {
        let model = AppModel()
        #expect(model.selectedDevice == nil)
        #expect(!model.canUpload)

        model.requestImport()
        #expect(model.isImporting, "„Titel hinzufügen …“ öffnet den Dialog auch ohne Player")
        model.isImporting = false

        model.uploads.loadDemo([item("A"), item("B")], running: false)
        #expect(model.transferState == .ready(count: 2, duration: 120))
        #expect(!model.canStartTransfer)
        model.startTransfer()
        #expect(!model.uploads.isRunning)
        #expect(model.uploads.heldItems.count == 2, "Die Titel warten weiter")

        #expect(model.transferBlockedReason == "Kein MD-Gerät angeschlossen")
        #expect(model.transferBlockedHelp?.hasPrefix("Kein MD-Gerät angeschlossen.") == true)
        model.showQueuedNotice()
        #expect(model.notice?.text == "2 Titel warten in der Warteschlange · Kein MD-Gerät angeschlossen")
    }

    @Test("Ohne Titel kein Hinweis")
    func noNoticeWhenEmpty() {
        let model = AppModel()
        model.showQueuedNotice()
        #expect(model.notice == nil)
    }

    @Test("Titel der Audio-CD lassen sich ohne MiniDisc einreihen, aber nicht gleich übertragen")
    func cdWithoutMiniDisc() {
        let model = AppModel()
        let folder = URL(filePath: "/Volumes/Nachtfahrt-gibt-es-nicht", directoryHint: .isDirectory)
        var tocTracks: [CDTOC.Track] = []
        var files: [Int: URL] = [:]
        for number in 1...3 {
            tocTracks.append(CDTOC.Track(number: number, start: 150 + (number - 1) * 75 * 200))
            files[number] = folder.appending(path: "\(number) Titel.aiff")
        }
        let content = CDVolumeContent(toc: CDTOC(tracks: tocTracks, leadouts: [1: 150 + 3 * 75 * 200]),
                                      files: files, names: CDNames(album: "Nachtfahrt", source: .volume))
        model.cd.insertForTests(CDVolume(bsdName: "disk9", url: folder, name: "Nachtfahrt"), content: content)
        #expect(model.cd.phase == .ready)
        #expect(!model.cd.selectedTracks.isEmpty)
        #expect(model.disc == nil)
        #expect(model.canImportCD)
        #expect(!model.canImportAndTransferCD)
    }
}
