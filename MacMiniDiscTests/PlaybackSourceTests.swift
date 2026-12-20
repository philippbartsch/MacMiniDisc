import AudioCD
import Foundation
import Testing
@testable import MacMiniDisc

/// Mini-Player für MiniDisc und Audio-CD: welche Quelle er bedient, wann er der Seite folgt und
/// dass nie beide zugleich spielen. Die Titel der CD gibt es nicht als Dateien, so bleibt es still;
/// der Zustand des Players stimmt trotzdem sofort.
@MainActor
@Suite("Wiedergabe von MiniDisc und Audio-CD")
struct PlaybackSourceTests {
    private func modelWithCD() -> AppModel {
        let model = AppModel()
        let folder = URL(filePath: "/Volumes/Nachtfahrt-gibt-es-nicht", directoryHint: .isDirectory)
        var tocTracks: [CDTOC.Track] = []
        var files: [Int: URL] = [:]
        for number in 1...4 {
            tocTracks.append(CDTOC.Track(number: number, start: 150 + (number - 1) * 75 * 200))
            files[number] = folder.appending(path: "\(number) Titel.aiff")
        }
        let content = CDVolumeContent(toc: CDTOC(tracks: tocTracks, leadouts: [1: 150 + 4 * 75 * 200]),
                                      files: files, names: CDNames(album: "Nachtfahrt", source: .volume))
        model.cd.insertForTests(CDVolume(bsdName: "disk9", url: folder, name: "Nachtfahrt"), content: content)
        return model
    }

    @Test("Ohne CD immer die MiniDisc; mit CD folgt der Mini-Player der Seite")
    func followsPage() {
        let model = AppModel()
        model.followPage(showsCD: true)
        #expect(model.playbackSource == .minidisc)

        let withCD = modelWithCD()
        #expect(withCD.cd.canPlay)
        withCD.followPage(showsCD: true)
        #expect(withCD.playbackSource == .cd)
        withCD.followPage(showsCD: false)
        #expect(withCD.playbackSource == .minidisc)
    }

    @Test("Spielt oder pausiert die CD, behält sie den Mini-Player; im Stopp folgt er wieder der Seite")
    func activeSourceHolds() {
        let model = modelWithCD()
        model.playCD(track: 2)
        #expect(model.playbackSource == .cd)
        #expect(model.cd.player.state == .playing)
        #expect(model.cd.player.track == 2)
        #expect(model.sourceIsPlaying)

        model.followPage(showsCD: false)
        #expect(model.playbackSource == .cd)
        model.transportToggle()
        #expect(model.cd.player.state == .paused)
        model.followPage(showsCD: false)
        #expect(model.playbackSource == .cd)

        model.transport(.next)
        #expect(model.cd.player.track == 3)
        #expect(model.cd.player.state == .paused, "In der Pause schaltet „Weiter“ nur den Titel weiter")
        model.transport(.previous)
        #expect(model.cd.player.track == 2)

        model.transport(.stop)
        #expect(model.cd.player.state == .stopped)
        #expect(model.cd.player.track == nil)
        model.followPage(showsCD: false)
        #expect(model.playbackSource == .minidisc)
    }

    @Test("Von Hand gewählt: Die CD hält an, wenn die MiniDisc dran ist; ohne CD gibt es nur die MiniDisc")
    func chooseByHand() {
        let model = modelWithCD()
        model.choosePlaybackSource(.cd)
        #expect(model.playbackSource == .cd)
        model.transportToggle()
        #expect(model.cd.player.state == .playing)
        #expect(model.cd.player.track == 1)

        model.choosePlaybackSource(.minidisc)
        #expect(model.playbackSource == .minidisc)
        #expect(model.cd.player.state == .paused)

        model.cd.insertForTests(nil, content: nil)
        #expect(model.cd.player.state == .stopped)
        #expect(!model.cd.canPlay)
        model.choosePlaybackSource(.cd)
        #expect(model.playbackSource == .minidisc)
        model.followPage(showsCD: true)
        #expect(model.playbackSource == .minidisc)
    }

    @Test("Die MiniDisc startet: Die CD hält an, der Mini-Player zeigt die MiniDisc")
    func miniDiscTakesOver() {
        let model = modelWithCD()
        model.playCD(track: 4)
        model.leaveCD()
        #expect(model.playbackSource == .minidisc)
        #expect(model.cd.player.state == .paused)
        #expect(model.cd.player.track == 4)
    }

    @Test("Abspielknopf einer Titelzeile der CD: anderer Titel von vorn, der laufende pausiert und spielt weiter")
    func rowButton() {
        let model = modelWithCD()
        model.toggleCD(track: 3)
        #expect(model.playbackSource == .cd)
        #expect(model.cd.player.track == 3)
        #expect(model.cd.player.state == .playing)
        model.toggleCD(track: 3)
        #expect(model.cd.player.state == .paused)
        model.leaveCD()
        #expect(model.playbackSource == .minidisc)
        model.toggleCD(track: 3)
        #expect(model.playbackSource == .cd)
        #expect(model.cd.player.state == .playing)
        #expect(model.cd.player.track == 3)
        model.toggleCD(track: 1)
        #expect(model.cd.player.track == 1)
        #expect(model.cd.player.state == .playing)
    }

    @Test("Text im Mini-Player, wenn das Display aus ist")
    func nowPlaying() {
        typealias CD = MatrixDisplayContent.Input.CDPlayback
        let stopped = NowPlaying.cd(CD(album: "Nachtfahrt", trackCount: 10, totalSeconds: 2785))
        #expect(stopped.title == "Nachtfahrt")
        #expect(stopped.detail == "Audio-CD · 10 Titel · 46:25")
        #expect(stopped.progress == nil)

        let paused = NowPlaying.cd(CD(album: "Nachtfahrt", trackCount: 10, totalSeconds: 2785, state: .paused,
                                      track: 3, title: "", duration: 200, elapsed: 50))
        #expect(paused.title == "Titel 3")
        #expect(paused.detail == "Audio-CD · Titel 3 · 0:50 / 3:20 · Pause")
        #expect(paused.progress == 0.25)
    }
}
