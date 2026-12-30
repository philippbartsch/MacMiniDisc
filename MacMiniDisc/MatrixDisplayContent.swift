import Foundation
import NetMDKit

/// Was das Punktmatrix-Display zeigt: zwei Zeilen Text, feste Symbole und den Positionsbalken.
/// Eine reine Funktion des Zustands von Player, Disc und Warteschlange, damit sie sich ohne
/// Gerät testen lässt. Die Wörter in den Zeilen sind die der Geräte („NO DISC“, „TOC Writing“,
/// „No Name“) und werden wie dort nicht übersetzt; VoiceOver liest den Klartext in `spoken`.
struct MatrixDisplayContent: Equatable {
    /// Ein gedrucktes Symbol des Displays: aus, an oder blinkend.
    enum Lamp: Equatable {
        case off, on, blinking
    }

    /// Der Disc-Ring oben links, wie die drehende Disc-Anzeige tragbarer Recorder.
    enum Ring: Equatable {
        case off, still, spinning, blinking
    }

    /// Aufnahmeformat des laufenden Titels.
    enum Format: Equatable {
        case sp, lp2, lp4

        init?(_ encoding: TrackEncoding) {
            switch encoding {
            case .sp: self = .sp
            case .lp2: self = .lp2
            case .lp4: self = .lp4
            default: return nil
            }
        }
    }

    /// Was ein Klick aufs Display weiterschaltet, wie die DISPLAY-Taste am Gerät.
    enum Page: CaseIterable, Equatable {
        /// Zeit im Titel; im Stopp Titelanzahl und belegte Zeit, beim Übertragen der Fortschritt.
        case elapsed
        /// Restzeit des Titels; im Stopp die freie Zeit der Disc in SP, beim Übertragen die
        /// geschätzte Restzeit aller Titel.
        case remaining
        /// Der Disc-Titel in Zeile 2 statt des Titelnamens.
        case disc

        var next: Page {
            let all = Page.allCases
            return all[(all.firstIndex(of: self)! + 1) % all.count]
        }
    }

    /// Zeile 1, links und rechts bündig.
    var line1Left = ""
    var line1Right = ""
    /// Zeile 1 steht in der Mitte („NO DISC“).
    var line1Centered = false
    /// Die ganze Zeile 1 blinkt.
    var line1Blinks = false
    /// Nur der rechte Teil von Zeile 1 blinkt (die Zeit in Pause).
    var line1RightBlinks = false
    /// Zeile 2; ist sie länger als das Display, läuft sie durch.
    var line2 = ""
    var ring: Ring = .off
    var format: Format?
    var toc: Lamp = .off
    var rec: Lamp = .off
    /// Die Symbole „MD“ und „CD“, eins davon an; `nil` ohne Audio-CD (dann gibt es nur die MiniDisc).
    var source: PlaybackSource?
    /// Position im Titel oder Fortschritt der Übertragung, 0…1; `nil` lässt alle Segmente aus.
    var progress: Double?
    /// Klartext für VoiceOver.
    var spoken = ""

    /// Etwas blinkt oder dreht sich; Lauftext kommt je nach Breite dazu.
    var hasMotion: Bool {
        line1Blinks || line1RightBlinks || ring == .spinning || ring == .blinking || toc == .blinking || rec == .blinking
    }

    /// Alles, woraus das Display entsteht.
    struct Input: Equatable {
        enum Player: Equatable {
            case none, connecting, busy, failed, connected
        }

        enum DiscState: Equatable {
            case unknown, noDisc, failed, loaded
            case loading(done: Int, total: Int)
        }

        /// Die laufende Übertragung.
        struct Transfer: Equatable {
            /// Name des Titels, der gerade übertragen oder aufbereitet wird; leer zwischen zwei Titeln.
            var title: String
            /// Der wievielte Titel dieser Übertragung (ab 1) und wie viele es werden.
            var number: Int
            var count: Int
            /// Übertragener Anteil 0…1; `nil`, solange der Titel noch aufbereitet wird.
            var fraction: Double?
            /// Geschätzte Restzeit der ganzen Übertragung in Minuten, 0 heißt weniger als eine.
            var remainingMinutes: Int?
        }

        var player: Player = .none
        var discState: DiscState = .unknown
        var disc: Disc?
        /// Betriebszustand laut letzter Statusabfrage.
        var state: DeviceState?
        /// Titel laut Statusabfrage (ab 0).
        var track: Int?
        /// Sekunden im Titel. Das Display zählt zwischen zwei Abfragen selbst weiter.
        var elapsed: Int?
        var tocPending = false
        var transfer: Transfer?
        var page: Page = .elapsed
        /// Eine Audio-CD liegt im Laufwerk: Das Display zeigt „MD“ und „CD“, welche Quelle gilt.
        var showsSources = false
        /// Der Mini-Player bedient die Audio-CD: Das Display zeigt sie statt der MiniDisc.
        var cd: CDPlayback?

        /// Die Audio-CD, wie das Display sie zeigt.
        struct CDPlayback: Equatable {
            enum State: Equatable {
                case stopped, playing, paused
            }

            var album = ""
            var trackCount = 0
            /// Spielzeit der ganzen CD in Sekunden.
            var totalSeconds = 0
            var state: State = .stopped
            /// Titel, der spielt oder pausiert ist (wie auf der CD, ab 1).
            var track: Int?
            /// Name des Titels; leer ohne Namen.
            var title = ""
            /// Länge des Titels und Position darin in Sekunden.
            var duration = 0
            var elapsed = 0
        }

        /// Die Wiedergabe läuft seit der Statusabfrage `seconds` Sekunden weiter, damit keine Sekunde
        /// springt. Höchstens `limit` Sekunden, falls die Abfragen einmal ausbleiben.
        func advanced(by seconds: TimeInterval, limit: TimeInterval = 3) -> Input {
            guard state == .playing, let elapsed, seconds > 0 else { return self }
            var copy = self
            copy.elapsed = elapsed + Int(min(seconds, limit).rounded(.down))
            return copy
        }
    }

    static func make(_ input: Input) -> MatrixDisplayContent {
        if let cd = input.cd {
            var content = make(cd, page: input.page)
            content.source = .cd
            return content
        }
        var content = makeMiniDisc(input)
        if input.showsSources { content.source = .minidisc }
        return content
    }

    /// Die Audio-CD: Zeile 1 beginnt mit „CD“, das Symbol „CD“ leuchtet, die Symbole der MiniDisc
    /// (SP/LP2/LP4, TOC, REC) bleiben aus.
    static func make(_ cd: Input.CDPlayback, page: Page) -> MatrixDisplayContent {
        var content = MatrixDisplayContent()
        let album = cd.album.isEmpty ? "Audio CD" : DotMatrixFont.displayable(cd.album)
        let albumSpoken = cd.album.isEmpty ? String(localized: "Audio-CD") : cd.album
        guard let track = cd.track, cd.state != .stopped else {
            content.line1Left = "CD \(cd.trackCount) TR"
            content.line1Right = clock(cd.totalSeconds)
            content.line2 = album
            content.ring = .still
            content.spoken = [String(localized: "Audio-CD"), String(localized: "Gestoppt"), albumSpoken,
                              String(localized: "\(cd.trackCount) Titel"), clock(cd.totalSeconds)]
                .removingDuplicateNeighbours()
                .joined(separator: ", ")
            return content
        }
        let paused = cd.state == .paused
        let elapsed = min(max(cd.elapsed, 0), max(cd.duration, 0))
        content.line1Left = "CD \(paused ? DotMatrixFont.pause : DotMatrixFont.play) \(String(format: "%02d", track))"
        content.line1Right = page == .remaining ? "-" + clock(cd.duration - elapsed) : clock(elapsed)
        content.line1RightBlinks = paused
        content.line2 = page == .disc ? album : (cd.title.isEmpty ? "Track \(track)" : DotMatrixFont.displayable(cd.title))
        content.ring = paused ? .blinking : .spinning
        content.progress = cd.duration > 0 ? Double(elapsed) / Double(cd.duration) : nil
        let name = cd.title.isEmpty ? String(localized: "Titel \(track)") : cd.title
        content.spoken = [String(localized: "Audio-CD"), paused ? DeviceState.paused.label : DeviceState.playing.label,
                          String(localized: "Titel \(track)"), name, "\(clock(elapsed)) / \(clock(cd.duration))"]
            .removingDuplicateNeighbours()
            .joined(separator: ", ")
        return content
    }

    /// Die MiniDisc im Player.
    private static func makeMiniDisc(_ input: Input) -> MatrixDisplayContent {
        var content = MatrixDisplayContent()
        switch input.player {
        case .none:
            content.spoken = String(localized: "Kein MD-Gerät")
            return content
        case .connecting:
            content.line1Left = "CONNECTING"
            content.line1Centered = true
            content.ring = .spinning
            content.spoken = String(localized: "Verbinde …")
            return content
        case .busy:
            content.line1Left = "BUSY"
            content.line1Centered = true
            content.line1Blinks = true
            content.spoken = String(localized: "Belegt")
            return content
        case .failed:
            content.line1Left = "ERROR"
            content.line1Centered = true
            content.line1Blinks = true
            content.spoken = String(localized: "Nicht verbunden")
            return content
        case .connected:
            break
        }

        content.toc = input.tocPending ? .on : .off

        if let transfer = input.transfer {
            content.rec = .on
            content.toc = .on
            content.ring = .spinning
            let percent = transfer.fraction.map { "\(Int(($0 * 100).rounded(.down)))%" } ?? ""
            if input.page == .remaining, let minutes = transfer.remainingMinutes {
                content.line1Left = "REMAIN"
                content.line1Right = RemainingTime.displayText(minutes: minutes)
            } else {
                content.line1Left = "\(DotMatrixFont.record) \(transfer.number)/\(transfer.count)"
                content.line1Right = percent
            }
            if input.page == .disc, let disc = input.disc {
                content.line2 = discName(disc)
            } else {
                content.line2 = DotMatrixFont.displayable(transfer.title)
            }
            content.progress = transfer.fraction
            content.spoken = [String(localized: "Überträgt …"), transfer.title, percent,
                              transfer.remainingMinutes.map(RemainingTime.text(minutes:)) ?? ""]
                .filter { !$0.isEmpty }
                .joined(separator: ", ")
            return content
        }

        if input.state == .writingTOC {
            content.line1Left = "TOC Writing"
            content.line1Centered = true
            content.toc = .blinking
            content.ring = .spinning
            content.spoken = DeviceState.writingTOC.label
            return content
        }

        switch input.discState {
        case .unknown:
            content.spoken = input.state?.label ?? ""
            return content
        case .noDisc:
            content.line1Left = "NO DISC"
            content.line1Centered = true
            content.line1Blinks = true
            content.spoken = String(localized: "Keine Disc")
            return content
        case .loading(let done, let total):
            return reading(done: done, total: total, toc: content.toc)
        case .failed:
            content.line1Left = "DISC ERROR"
            content.line1Centered = true
            content.line1Blinks = true
            content.spoken = String(localized: "Disc nicht lesbar")
            return content
        case .loaded:
            break
        }
        if input.state == .readingTOC {
            return reading(done: 0, total: 0, toc: content.toc)
        }
        guard let disc = input.disc else { return content }

        if disc.trackCount == 0 {
            content.line1Left = "BLANK DISC"
            content.line1Centered = true
            content.line2 = discName(disc)
            content.ring = .still
            content.spoken = DeviceState.discBlank.label
            return content
        }

        if let state = input.state, let mark = symbol(for: state), let index = input.track,
           let track = disc.tracks.first(where: { $0.index == index }) {
            let duration = Int(track.durationSeconds.rounded(.down))
            let elapsed = min(max(input.elapsed ?? 0, 0), duration)
            content.line1Left = "\(mark) \(String(format: "%02d", index + 1))"
            content.line1Right = input.page == .remaining ? "-" + clock(duration - elapsed) : clock(elapsed)
            content.line1RightBlinks = state == .paused
            content.line2 = input.page == .disc ? discName(disc) : trackName(track)
            content.ring = state == .paused ? .blinking : .spinning
            content.format = Format(track.encoding)
            content.progress = duration > 0 ? Double(elapsed) / Double(duration) : nil
            let name = track.title.isEmpty ? String(localized: "Titel \(index + 1)") : track.title
            content.spoken = [state.label, String(localized: "Titel \(index + 1)"), name,
                              "\(clock(elapsed)) / \(clock(duration))"]
                .removingDuplicateNeighbours()
                .joined(separator: ", ")
            return content
        }

        // Gestoppt
        if input.page == .remaining {
            content.line1Left = "REMAIN"
            content.line1Right = formatFrames(disc.leftFrames)
        } else {
            content.line1Left = "\(disc.trackCount) TR"
            content.line1Right = formatFrames(disc.usedFrames)
        }
        content.line2 = discName(disc)
        content.ring = .still
        let title = disc.title.isEmpty ? String(localized: "Ohne Titel") : disc.title
        content.spoken = [String(localized: "Gestoppt"), title, String(localized: "\(disc.trackCount) Titel"),
                          input.page == .remaining ? FreeTime.text(disc, in: .sp) : formatFrames(disc.usedFrames)]
            .joined(separator: ", ")
        return content
    }

    /// Zeile 1 für `columns` Zeichen: links und rechts bündig, dazwischen Leerraum. Passt beides
    /// nicht, behält sie die rechte Seite (die Zeit) und kürzt links.
    static func composeLine1(_ content: MatrixDisplayContent, columns: Int) -> String {
        let left = Array(content.line1Left), right = Array(content.line1Right)
        if content.line1Centered && right.isEmpty {
            let pad = max(0, (columns - left.count) / 2)
            return String((Array(repeating: " ", count: pad) + left).prefix(columns))
        }
        guard columns > right.count else { return String(right.suffix(columns)) }
        let room = columns - right.count - (right.isEmpty ? 0 : 1)
        let shownLeft = left.prefix(max(0, room))
        let gap = columns - shownLeft.count - right.count
        return String(shownLeft) + String(repeating: " ", count: gap) + String(right)
    }

    private static func reading(done: Int, total: Int, toc: Lamp) -> MatrixDisplayContent {
        var content = MatrixDisplayContent()
        content.line1Left = "READING"
        content.line1Centered = true
        content.line2 = total > 0 ? "\(done)/\(total)" : ""
        content.ring = .spinning
        content.toc = toc
        content.spoken = DeviceState.readingTOC.label
        return content
    }

    private static func symbol(for state: DeviceState) -> Character? {
        switch state {
        case .playing: DotMatrixFont.play
        case .paused: DotMatrixFont.pause
        case .fastForward: DotMatrixFont.fastForward
        case .rewind: DotMatrixFont.rewind
        default: nil
        }
    }

    /// „1:05“, ab einer Stunde „1:02:05“.
    private static func clock(_ seconds: Int) -> String {
        formatDuration(Double(max(0, seconds)))
    }

    /// Disc-Titel wie am Gerät, ohne Titel „No Name“.
    private static func discName(_ disc: Disc) -> String {
        disc.title.isEmpty ? "No Name" : DotMatrixFont.displayable(disc.title)
    }

    private static func trackName(_ track: DiscTrack) -> String {
        track.title.isEmpty ? "No Name" : DotMatrixFont.displayable(track.title)
    }
}

/// Lauftext wie bei den Geräten: Er springt zeichenweise weiter, mit einer Pause am Anfang und am
/// Ende, und beginnt dann von vorn.
enum Marquee {
    /// Pause am Anfang und am Ende in Sekunden.
    static let hold: TimeInterval = 2
    /// Zeit pro Zeichen.
    static let step: TimeInterval = 0.25

    /// Das erste sichtbare Zeichen, `elapsed` Sekunden nachdem der Text erschienen ist.
    static func offset(length: Int, columns: Int, elapsed: TimeInterval) -> Int {
        let overflow = length - columns
        guard overflow > 0, columns > 0, elapsed > 0 else { return 0 }
        let period = hold + Double(overflow) * step + hold
        let time = elapsed.truncatingRemainder(dividingBy: period)
        guard time >= hold else { return 0 }
        return min(overflow, Int((time - hold) / step) + 1)
    }
}

/// Das Disc-Symbol oben links: eine Scheibe aus sechs Tortenstücken. Dreht sich die Disc, ist
/// immer genau ein Stück aus, und dieses dunkle Stück wandert im Uhrzeigersinn weiter: Bei jedem
/// Schritt geht das nächste aus und das vorige wieder an. Wie bei einem echten LCD ist jedes
/// Stück nur an oder aus.
enum DiscRing {
    static let slices = 6
    /// Zeit pro Schritt: drei Bilder des Displays (20 Bilder/s), damit jeder Schritt gleich lang
    /// steht. Eine Umdrehung dauert 0,9 s.
    static let step: TimeInterval = 0.15

    /// Ob ein Stück leuchtet. Stück 0 beginnt bei 12 Uhr, gezählt wird im Uhrzeigersinn.
    static func isLit(_ slice: Int, ring: MatrixDisplayContent.Ring, time: TimeInterval,
                      blinkOn: Bool = true, reduceMotion: Bool = false) -> Bool {
        switch ring {
        case .off:
            return false
        case .still:
            return true
        case .blinking:
            return blinkOn
        case .spinning:
            guard !reduceMotion else { return true }
            let dark = Int((max(0, time) / step).rounded(.down)) % slices
            return slice != dark
        }
    }
}

private extension Array where Element: Equatable {
    /// Lässt ein Element weg, das genauso lautet wie sein Vorgänger („Titel 3, Titel 3“).
    func removingDuplicateNeighbours() -> [Element] {
        var result: [Element] = []
        for element in self where result.last != element { result.append(element) }
        return result
    }
}

extension AppModel {
    /// Zustand für das Display im Mini-Player.
    func matrixDisplayInput(page: MatrixDisplayContent.Page) -> MatrixDisplayContent.Input {
        var input = MatrixDisplayContent.Input()
        switch playerLink {
        case .none: input.player = .none
        case .connecting: input.player = .connecting
        case .ready, .transferring: input.player = .connected
        case .busy: input.player = .busy
        case .failed: input.player = .failed
        }
        switch content {
        case .unknown: input.discState = .unknown
        case .noDisc: input.discState = .noDisc
        case .loading(let done, let total): input.discState = .loading(done: done, total: total)
        case .loaded: input.discState = .loaded
        case .failed: input.discState = .failed
        }
        input.disc = disc
        // Beim Finalisieren ruht die Statusabfrage; dass geschrieben wird, weiß die App selbst.
        input.state = isWritingTOC ? .writingTOC : deviceStatus?.state
        input.track = deviceStatus?.track
        input.elapsed = deviceStatus?.time.map { $0.minute * 60 + $0.second }
        input.tocPending = pendingTOC.isPending
        input.transfer = uploads.isRunning ? uploads.displayTransfer : nil
        input.page = page
        input.showsSources = cd.isPresent
        if playbackSource == .cd && cd.isPresent { input.cd = cdDisplayInput }
        return input
    }

    /// Die Audio-CD für das Display.
    var cdDisplayInput: MatrixDisplayContent.Input.CDPlayback {
        let player = cd.player
        var input = MatrixDisplayContent.Input.CDPlayback(
            album: cd.album, trackCount: cd.tracks.count, totalSeconds: Int(cd.totalDuration.rounded(.down)))
        input.state = switch player.state {
        case .stopped: .stopped
        case .playing: .playing
        case .paused: .paused
        }
        if let number = player.track, let track = cd.tracks.first(where: { $0.number == number }) {
            input.track = number
            input.title = track.title
            input.duration = Int(track.duration.rounded(.down))
            input.elapsed = Int(player.elapsed.rounded(.down))
        }
        return input
    }
}

extension UploadQueue {
    /// Die laufende Übertragung für das Display: der Titel, der gerade übertragen wird, sonst der,
    /// der aufbereitet wird.
    var displayTransfer: MatrixDisplayContent.Input.Transfer {
        func isOnTheWire(_ item: UploadItem) -> Bool {
            switch item.state {
            case .transferring, .finishing: true
            default: false
            }
        }
        let item = items.first(where: isOnTheWire) ?? items.first(where: \.isActive)
        let counts = runCounts
        let fraction: Double? = switch item?.state {
        case .some(.transferring(let share)): share
        case .some(.finishing): 1
        default: nil
        }
        let count = max(counts.total, 1)
        return .init(title: item?.title ?? "", number: min(counts.done + 1, count), count: count, fraction: fraction,
                     remainingMinutes: remainingMinutes)
    }
}
