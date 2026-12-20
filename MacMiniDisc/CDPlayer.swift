import AVFoundation
import Foundation
import Observation

/// Spielt die eingelegte Audio-CD über den Mac ab: die Titel als AIFF-Dateien des CD-Volumes
/// (cddafs), wie der Finder sie zeigt. Einfach gehalten: Abspielen, Pause, Stopp, Titel vor und
/// zurück. Der nächste Titel wartet schon in der Schlange (`AVQueuePlayer`), so geht es ohne
/// Lücke weiter. Pre-Emphasis senkt die Wiedergabe nicht ab, das tut nur das Einlesen.
///
/// Während des Einlesens und vor dem Auswerfen hält `AudioCDModel` die Wiedergabe an: Das
/// Laufwerk kann nicht zwei Stellen zugleich lesen, und offene Dateien verhindern das Auswerfen.
@MainActor
@Observable
final class CDPlayer {
    enum State: Equatable {
        case stopped, playing, paused
    }

    private(set) var state: State = .stopped
    /// Nummer des Titels (wie auf der CD, ab 1), der spielt oder pausiert ist; `nil` im Stopp.
    private(set) var track: Int?
    /// Sekunden im Titel, zweimal pro Sekunde nachgeführt.
    private(set) var elapsed: Double = 0

    /// Spielt oder ist pausiert.
    var isActive: Bool { state != .stopped }
    var hasTracks: Bool { !numbers.isEmpty }

    @ObservationIgnored private var files: [Int: URL] = [:]
    @ObservationIgnored private var numbers: [Int] = []
    @ObservationIgnored private var player: AVQueuePlayer?
    /// Titelnummer je Eintrag in der Schlange.
    @ObservationIgnored private var itemNumbers: [ObjectIdentifier: Int] = [:]
    @ObservationIgnored private var timeObserver: Any?
    @ObservationIgnored private var endObserver: (any NSObjectProtocol)?

    /// Die Titel der eingelegten CD (Nummer → Datei); leer ohne CD. Hält die Wiedergabe an.
    func load(_ files: [Int: URL]) {
        stop()
        self.files = files
        numbers = files.keys.sorted()
    }

    /// Springt zu diesem Titel und spielt ihn ab; `paused`: steht am Anfang des Titels auf Pause,
    /// wie ein CD-Spieler, der in der Pause weiterschaltet.
    func play(track number: Int, paused: Bool = false) {
        guard files[number] != nil else { return }
        let player = makePlayer()
        player.pause()
        player.removeAllItems()
        itemNumbers = [:]
        enqueue(number)
        if let next = trackAfter(number) { enqueue(next) }
        track = number
        elapsed = 0
        if paused {
            state = .paused
        } else {
            player.play()
            state = .playing
        }
        appLog.info("Audio-CD: Wiedergabe Titel \(number, privacy: .public)\(paused ? " (Pause)" : "", privacy: .public)")
    }

    /// Abspielen oder Pause; im Stopp ab dem ersten Titel.
    func togglePlayPause() {
        switch state {
        case .stopped:
            if let first = numbers.first { play(track: first) }
        case .playing:
            pause()
        case .paused:
            player?.play()
            state = .playing
        }
    }

    func pause() {
        guard state == .playing else { return }
        player?.pause()
        state = .paused
    }

    func stop() {
        player?.pause()
        player?.removeAllItems()
        itemNumbers = [:]
        track = nil
        elapsed = 0
        state = .stopped
    }

    /// Der nächste Titel; nach dem letzten passiert nichts.
    func next() {
        guard let track, let next = trackAfter(track) else { return }
        play(track: next, paused: state == .paused)
    }

    /// Nach den ersten drei Sekunden zurück an den Anfang des Titels, sonst der vorige Titel.
    func previous() {
        guard let track else { return }
        if elapsed >= 3 || track == numbers.first {
            player?.seek(to: .zero)
            elapsed = 0
        } else if let previous = numbers.last(where: { $0 < track }) {
            play(track: previous, paused: state == .paused)
        }
    }

    // MARK: - Intern

    private func trackAfter(_ number: Int) -> Int? {
        numbers.first { $0 > number }
    }

    private func enqueue(_ number: Int) {
        guard let url = files[number], let player else { return }
        let item = AVPlayerItem(url: url)
        itemNumbers[ObjectIdentifier(item)] = number
        player.insert(item, after: nil)
    }

    private func makePlayer() -> AVQueuePlayer {
        if let player { return player }
        let player = AVQueuePlayer()
        #if DEBUG
        // Testhilfe: Eine zweite Instanz neben der laufenden App spielt stumm (`-cdPlayerMuted YES`).
        player.isMuted = UserDefaults.standard.bool(forKey: "cdPlayerMuted")
        #endif
        timeObserver = player.addPeriodicTimeObserver(forInterval: CMTime(value: 1, timescale: 2), queue: .main) { [weak self] time in
            MainActor.assumeIsolated { self?.tick(time) }
        }
        endObserver = NotificationCenter.default.addObserver(
            forName: AVPlayerItem.didPlayToEndTimeNotification, object: nil, queue: .main
        ) { [weak self] notification in
            let item = notification.object as? AVPlayerItem
            MainActor.assumeIsolated { self?.ended(item) }
        }
        self.player = player
        return player
    }

    /// Ein Titel ist zu Ende: Die Schlange spielt schon den nächsten, dahinter kommt der übernächste.
    private func ended(_ item: AVPlayerItem?) {
        guard let item, let finished = itemNumbers.removeValue(forKey: ObjectIdentifier(item)) else { return }
        guard let next = trackAfter(finished) else {
            appLog.info("Audio-CD: Wiedergabe am Ende der CD")
            stop()
            return
        }
        track = next
        elapsed = 0
        if let after = trackAfter(next) { enqueue(after) }
    }

    private func tick(_ time: CMTime) {
        guard state != .stopped, let player, let item = player.currentItem else { return }
        if item.status == .failed {
            appLog.error("Audio-CD: Wiedergabe fehlgeschlagen: \(item.error?.localizedDescription ?? "", privacy: .public)")
            stop()
            return
        }
        if let number = itemNumbers[ObjectIdentifier(item)], number != track { track = number }
        if time.isNumeric { elapsed = max(0, time.seconds) }
    }
}
