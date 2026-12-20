import Foundation

/// Was der Mini-Player bedient und das Display zeigt.
enum PlaybackSource: Equatable {
    /// Die MiniDisc im angeschlossenen Player.
    case minidisc
    /// Die Audio-CD im Laufwerk des Mac, abgespielt über den Mac.
    case cd
}

/// Mini-Player und „Disc > Wiedergabe“ für MiniDisc und Audio-CD.
///
/// Welche Quelle sie bedienen: Eine Quelle, die spielt oder pausiert ist, behält den Mini-Player,
/// auch auf einer anderen Seite. Steht sie, folgt er der Seite: auf der CD-Seite die CD, sonst
/// die MiniDisc. Wer eine Quelle startet (Doppelklick auf einen Titel, Rechtsklick aufs Display),
/// wechselt zu ihr; die andere hält dabei an, damit nie beide zugleich spielen.
extension AppModel {
    /// Die MiniDisc spielt oder ist pausiert.
    var isMiniDiscActive: Bool { currentTrack != nil }

    /// Die gewählte Quelle spielt (Pause zählt nicht).
    var sourceIsPlaying: Bool {
        playbackSource == .cd ? cd.player.state == .playing : isPlaying
    }

    /// Die Knöpfe des Mini-Players wirken.
    var canControlSource: Bool {
        playbackSource == .cd ? cd.canPlay : canControlPlayback
    }

    /// Die Seite in der Seitenleiste oder der Zustand einer Quelle hat sich geändert: Steht die
    /// gewählte Quelle, folgt der Mini-Player der Seite. Ohne CD ist es immer die MiniDisc.
    func followPage(showsCD: Bool) {
        let wanted: PlaybackSource = showsCD && cd.isPresent ? .cd : .minidisc
        guard wanted != playbackSource else { return }
        if cd.isPresent {
            switch playbackSource {
            case .cd where cd.player.isActive: return
            case .minidisc where isMiniDiscActive: return
            default: break
            }
        }
        playbackSource = wanted
    }

    /// Von Hand gewählt (Rechtsklick aufs Display): Die andere Quelle hält an, wenn sie spielt.
    func choosePlaybackSource(_ source: PlaybackSource) {
        guard source != playbackSource, source == .minidisc || cd.isPresent else { return }
        switch source {
        case .cd: pauseMiniDisc()
        case .minidisc: cd.player.pause()
        }
        playbackSource = source
    }

    /// Diesen Titel der CD abspielen (Doppelklick oder Rechtsklick auf der CD-Seite).
    func playCD(track: Int) {
        guard cd.canPlay else { return }
        pauseMiniDisc()
        playbackSource = .cd
        cd.player.play(track: track)
    }

    /// Abspielknopf einer Titelzeile der CD-Seite: Ein anderer Titel spielt von vorn, der laufende
    /// pausiert, der pausierte spielt weiter.
    func toggleCD(track: Int) {
        guard cd.canPlay else { return }
        guard cd.player.track == track else {
            playCD(track: track)
            return
        }
        if cd.player.state == .playing {
            cd.player.pause()
        } else {
            pauseMiniDisc()
            playbackSource = .cd
            cd.player.togglePlayPause()
        }
    }

    /// Abspielknopf einer Titelzeile der MiniDisc (`index` ab 0), wie bei der CD.
    func toggleMiniDisc(track index: Int) {
        guard canControlPlayback else { return }
        if index == currentTrack {
            togglePlayback()
        } else {
            control(.playTrack(index))
        }
    }

    /// Abspielen oder Pause für die gewählte Quelle (Mini-Player, Menü).
    func transportToggle() {
        guard playbackSource == .cd else {
            togglePlayback()
            return
        }
        guard cd.canPlay else { return }
        if cd.player.state != .playing { pauseMiniDisc() }
        cd.player.togglePlayPause()
    }

    /// Stopp, nächster oder voriger Titel für die gewählte Quelle (Mini-Player, Menü).
    func transport(_ command: PlaybackCommand) {
        guard playbackSource == .cd else {
            control(command)
            return
        }
        guard cd.canPlay else { return }
        switch command {
        case .play:
            pauseMiniDisc()
            if cd.player.state != .playing { cd.player.togglePlayPause() }
        case .pause: cd.player.pause()
        case .stop: cd.player.stop()
        case .next: cd.player.next()
        case .previous: cd.player.previous()
        case .playTrack(let index): playCD(track: index + 1)
        }
    }

    /// Die MiniDisc startet: Die CD hält an, der Mini-Player zeigt die MiniDisc.
    func leaveCD() {
        cd.player.pause()
        playbackSource = .minidisc
    }

    private func pauseMiniDisc() {
        if isPlaying { control(.pause) }
    }
}
