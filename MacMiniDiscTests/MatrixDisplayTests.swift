import Foundation
import NetMDKit
import SwiftUI
import Testing
@testable import MacMiniDisc

@Suite("Punktmatrix-Display")
struct MatrixDisplayTests {
    typealias Content = MatrixDisplayContent
    typealias Input = MatrixDisplayContent.Input

    /// 80-Minuten-Disc; Titel 3 ist 3:41 lang.
    private func disc(_ entries: [(String, Int)] = [("Morgenlicht", 232), ("Küstenstraße", 228), ("Leuchtturm", 221)],
                      title: String = "Roadtrip 98", encoding: TrackEncoding = .sp) -> Disc {
        let tracks = entries.enumerated().map { index, entry in
            DiscTrack(index: index, title: entry.0, fullWidthTitle: "", duration: entry.1 * framesPerSecond,
                      encoding: encoding, channels: .stereo, flags: .unprotected)
        }
        let used = tracks.reduce(0) { $0 + $1.duration }
        let total = (80 * 60 + 59) * framesPerSecond
        return Disc(title: title, fullWidthTitle: "", writable: true, writeProtected: false,
                    usedFrames: used, totalFrames: total, leftFrames: total - used, trackCount: tracks.count,
                    groups: [DiscGroup(index: 0, title: nil, fullWidthTitle: nil, tracks: tracks)])
    }

    private func input(_ state: DeviceState? = .playing, track: Int? = 2, elapsed: Int? = 65,
                       disc: Disc? = nil, page: Content.Page = .elapsed) -> Input {
        Input(player: .connected, discState: .loaded, disc: disc ?? self.disc(), state: state, track: track,
              elapsed: elapsed, page: page)
    }

    // MARK: - Schrift

    @Test("Schrift: alle druckbaren ASCII-Zeichen und die Symbole, je 7 Zeilen mit 5 Punkten")
    func font() {
        for value in UInt8(0x20)...UInt8(0x7E) {
            let character = Character(UnicodeScalar(value))
            #expect(DotMatrixFont.contains(character), "fehlt: \(character)")
        }
        let symbols = [DotMatrixFont.play, DotMatrixFont.pause, DotMatrixFont.stop, DotMatrixFont.record,
                       DotMatrixFont.fastForward, DotMatrixFont.rewind]
        for symbol in symbols {
            #expect(DotMatrixFont.contains(symbol), "fehlt: \(symbol)")
        }
        #expect(DotMatrixFont.glyphs.count == 95 + symbols.count)
        for (character, rows) in DotMatrixFont.glyphs {
            #expect(rows.count == DotMatrixFont.rows, "\(character)")
            #expect(rows.allSatisfy { $0 < 1 << DotMatrixFont.columns }, "\(character)")
        }
        #expect(DotMatrixFont.glyph(for: " ") == Array(repeating: 0, count: 7))
        #expect(DotMatrixFont.glyph(for: "€") == DotMatrixFont.notDefined)
    }

    @Test("Titel für das Display: Umlaute und Akzente werden Grundbuchstaben, vollbreit wird halbbreit")
    func displayable() {
        #expect(DotMatrixFont.displayable("Küstenstraße") == "Kustenstrasse")
        #expect(DotMatrixFont.displayable("Café Ａ1") == "Cafe A1")
        #expect(DotMatrixFont.displayable("Leuchtturm") == "Leuchtturm")
    }

    // MARK: - Inhalt

    @Test("Wiedergabe: Symbol, Titelnummer, Zeit, Titelname, Format und Balken")
    func playing() {
        let content = Content.make(input())
        #expect(content.line1Left == "\(DotMatrixFont.play) 03")
        #expect(content.line1Right == "1:05")
        #expect(!content.line1RightBlinks)
        #expect(content.line2 == "Leuchtturm")
        #expect(content.ring == .spinning)
        #expect(content.format == .sp)
        #expect(content.toc == .off)
        #expect(content.rec == .off)
        #expect(content.progress == 65.0 / 221.0)
        #expect(Content.composeLine1(content, columns: 14) == "\(DotMatrixFont.play) 03" + String(repeating: " ", count: 6) + "1:05")
    }

    @Test("Pause: Zeit und Disc-Ring blinken")
    func paused() {
        let content = Content.make(input(.paused))
        #expect(content.line1Left == "\(DotMatrixFont.pause) 03")
        #expect(content.line1RightBlinks)
        #expect(content.ring == .blinking)
        #expect(content.hasMotion)
    }

    @Test("Spulen zeigt eigene Symbole")
    func winding() {
        #expect(Content.make(input(.fastForward)).line1Left == "\(DotMatrixFont.fastForward) 03")
        #expect(Content.make(input(.rewind)).line1Left == "\(DotMatrixFont.rewind) 03")
    }

    @Test("Ein Klick schaltet weiter: Restzeit, dann Disc-Titel, dann wieder Zeit")
    func pages() {
        #expect(Content.Page.elapsed.next == .remaining)
        #expect(Content.Page.remaining.next == .disc)
        #expect(Content.Page.disc.next == .elapsed)
        #expect(Content.make(input(page: .remaining)).line1Right == "-2:36")
        let disc = Content.make(input(page: .disc))
        #expect(disc.line1Right == "1:05")
        #expect(disc.line2 == "Roadtrip 98")
    }

    @Test("Titel mit Umlaut und Titel ohne Namen")
    func trackNames() {
        #expect(Content.make(input(track: 1)).line2 == "Kustenstrasse")
        let unnamed = disc([("", 200)])
        #expect(Content.make(input(track: 0, disc: unnamed)).line2 == "No Name")
    }

    @Test("Zeit bleibt in den Grenzen des Titels; LP2 leuchtet bei LP2-Titeln")
    func clamping() {
        let content = Content.make(input(track: 0, elapsed: 999, disc: disc([("A", 100)], encoding: .lp2)))
        #expect(content.line1Right == "1:40")
        #expect(content.progress == 1)
        #expect(content.format == .lp2)
    }

    @Test("Gestoppt: Titelanzahl, belegte Zeit und Disc-Titel; Restseite mit freier Zeit")
    func stopped() {
        let content = Content.make(input(.ready, track: 0, elapsed: 0))
        #expect(content.line1Left == "3 TR")
        #expect(content.line1Right == "11:21")
        #expect(content.line2 == "Roadtrip 98")
        #expect(content.ring == .still)
        #expect(content.format == nil)
        #expect(content.progress == nil)
        #expect(!content.hasMotion)

        let remaining = Content.make(input(.ready, track: 0, elapsed: 0, page: .remaining))
        #expect(remaining.line1Left == "REMAIN")
        #expect(remaining.line1Right == "1:09:38")
        #expect(Content.composeLine1(remaining, columns: 14) == "REMAIN 1:09:38")
        #expect(Content.composeLine1(remaining, columns: 12) == "REMA 1:09:38")

        let noName = Content.make(input(.ready, track: 0, elapsed: 0, disc: disc(title: "")))
        #expect(noName.line2 == "No Name")
    }

    @Test("Ohne Disc, beim Lesen, leere Disc")
    func discStates() {
        var noDisc = input(.noDisc, track: nil)
        noDisc.discState = .noDisc
        let content = Content.make(noDisc)
        #expect(content.line1Left == "NO DISC")
        #expect(content.line1Blinks)
        #expect(Content.composeLine1(content, columns: 14) == "   NO DISC")

        var reading = input(.readingTOC)
        reading.discState = .loading(done: 4, total: 11)
        let read = Content.make(reading)
        #expect(read.line1Left == "READING")
        #expect(read.line2 == "4/11")
        #expect(read.ring == .spinning)

        let blank = Content.make(input(.ready, track: 0, disc: disc([])))
        #expect(blank.line1Left == "BLANK DISC")
        #expect(blank.line2 == "Roadtrip 98")
    }

    @Test("Inhaltsverzeichnis: TOC leuchtet, solange etwas offen ist, und blinkt beim Schreiben")
    func toc() {
        var pending = input(.ready, track: 0)
        pending.tocPending = true
        #expect(Content.make(pending).toc == .on)

        var writing = input(.writingTOC)
        writing.tocPending = true
        let content = Content.make(writing)
        #expect(content.line1Left == "TOC Writing")
        #expect(content.toc == .blinking)
    }

    @Test("Übertragung: REC und TOC leuchten, Nummer, Prozent und Titel")
    func transfer() {
        var transfer = input()
        transfer.transfer = .init(title: "Abendrot", number: 2, count: 4, fraction: 0.47)
        let content = Content.make(transfer)
        #expect(content.line1Left == "\(DotMatrixFont.record) 2/4")
        #expect(content.line1Right == "47%")
        #expect(content.line2 == "Abendrot")
        #expect(content.rec == .on)
        #expect(content.toc == .on)
        #expect(content.progress == 0.47)

        transfer.transfer = .init(title: "Fernweh", number: 3, count: 4, fraction: nil)
        #expect(Content.make(transfer).line1Right == "")
    }

    @Test("Übertragung: Ein Klick zeigt die Restzeit, der nächste den Disc-Titel")
    func transferPages() {
        var transfer = input(page: .remaining)
        transfer.transfer = .init(title: "Abendrot", number: 2, count: 4, fraction: 0.47, remainingMinutes: 12)
        let remaining = Content.make(transfer)
        #expect(remaining.line1Left == "REMAIN")
        #expect(remaining.line1Right == "12 MIN")
        #expect(remaining.line2 == "Abendrot")
        #expect(remaining.rec == .on)
        #expect(remaining.progress == 0.47)
        #expect(remaining.spoken.contains("Noch etwa 12 Minuten"))
        #expect(remaining.spoken.contains("47%"))

        // Auch dreistellig passt die Restzeit ganz in die schmalste Zeile.
        transfer.transfer?.remainingMinutes = 100
        #expect(Content.composeLine1(Content.make(transfer), columns: 14) == "REMAIN 100 MIN")
        transfer.transfer?.remainingMinutes = 0
        #expect(Content.composeLine1(Content.make(transfer), columns: 14) == "REMAIN  <1 MIN")

        transfer.page = .disc
        let disc = Content.make(transfer)
        #expect(disc.line1Left == "\(DotMatrixFont.record) 2/4")
        #expect(disc.line1Right == "47%")
        #expect(disc.line2 == Content.make(input(page: .disc)).line2)
        #expect(disc.line2 != "Abendrot")

        // Ohne Schätzung bleibt der Fortschritt stehen.
        transfer.page = .remaining
        transfer.transfer?.remainingMinutes = nil
        #expect(Content.make(transfer).line1Right == "47%")
    }

    @Test("Ohne Player bleibt alles dunkel; belegt und Fehler blinken")
    func player() {
        var none = input()
        none.player = .none
        let content = Content.make(none)
        #expect(content.line1Left.isEmpty && content.line2.isEmpty)
        #expect(content.ring == .off)
        #expect(!content.spoken.isEmpty)

        var busy = input()
        busy.player = .busy
        #expect(Content.make(busy).line1Left == "BUSY")
        #expect(Content.make(busy).line1Blinks)
    }

    @Test("Die Zeit zählt zwischen zwei Abfragen weiter, höchstens drei Sekunden, nur bei Wiedergabe")
    func ticking() {
        #expect(input().advanced(by: 1.6).elapsed == 66)
        #expect(input().advanced(by: 10).elapsed == 68)
        #expect(input().advanced(by: 10, limit: .infinity).elapsed == 75)
        #expect(input(.paused).advanced(by: 5).elapsed == 65)
    }

    // MARK: - Lauftext und Maße

    @Test("Lauftext: 2 s Pause, dann ein Zeichen alle 0,25 s, am Ende Pause, dann von vorn")
    func marquee() {
        #expect(Marquee.offset(length: 10, columns: 14, elapsed: 5) == 0)
        #expect(Marquee.offset(length: 20, columns: 14, elapsed: 0) == 0)
        #expect(Marquee.offset(length: 20, columns: 14, elapsed: 1.9) == 0)
        #expect(Marquee.offset(length: 20, columns: 14, elapsed: 2.0) == 1)
        #expect(Marquee.offset(length: 20, columns: 14, elapsed: 2.3) == 2)
        #expect(Marquee.offset(length: 20, columns: 14, elapsed: 3.3) == 6)
        #expect(Marquee.offset(length: 20, columns: 14, elapsed: 5.0) == 6)
        // Eine Runde dauert 2 + 6 × 0,25 + 2 = 5,5 s.
        #expect(Marquee.offset(length: 20, columns: 14, elapsed: 5.6) == 0)
    }

    @Test("Disc-Symbol: immer genau eins der sechs Tortenstücke ist aus und wandert im Uhrzeigersinn weiter")
    func discRing() {
        func lit(at time: TimeInterval) -> [Bool] {
            (0..<DiscRing.slices).map { DiscRing.isLit($0, ring: .spinning, time: time) }
        }
        // Schritt 0: Stück 0 (ab 12 Uhr) ist aus
        #expect(lit(at: 0.05) == [false, true, true, true, true, true])
        // 0,15 s später: Stück 1 geht aus, Stück 0 wieder an
        #expect(lit(at: 0.2) == [true, false, true, true, true, true])
        for step in 0..<DiscRing.slices {
            #expect(lit(at: 0.05 + Double(step) * DiscRing.step).filter { !$0 }.count == 1)
        }
        let before = lit(at: 0.2), after = lit(at: 0.35)
        #expect(zip(before, after).filter { !$0 && $1 }.count == 1)
        #expect(zip(before, after).filter { $0 && !$1 }.count == 1)
        // nach einer Umdrehung von 0,9 s wie am Anfang
        #expect(lit(at: 0.95) == lit(at: 0.05))

        #expect(DiscRing.isLit(2, ring: .still, time: 0))
        #expect(!DiscRing.isLit(2, ring: .off, time: 0))
        #expect(!DiscRing.isLit(2, ring: .blinking, time: 0, blinkOn: false))
        // „Bewegung reduzieren“: die ganze Scheibe steht und leuchtet
        #expect(DiscRing.isLit(2, ring: .spinning, time: 0.05, reduceMotion: true))
    }

    @Test("Zeichen pro Zeile nach Breite: 14 bei 180 pt")
    func metrics() {
        #expect(MatrixDisplayMetrics.columns(forWidth: 180) == 14)
        #expect(MatrixDisplayMetrics.columns(forWidth: 172) == 13)
        #expect(MatrixDisplayMetrics.columns(forWidth: 202) == 15)
        #expect(MatrixDisplayMetrics.height == 67)
    }

    @Test("Die Zeichen stehen in der Mitte; der Balken ist genau so breit wie sie")
    func centeredGrid() {
        // 180 pt: 14 Zeichen, 166 pt breit, links und rechts 7 pt
        #expect(MatrixDisplayMetrics.gridWidth(columns: 14) == 166)
        #expect(MatrixDisplayMetrics.gridLeft(forWidth: 180) == 7)
        // 210 pt (Seitenleiste 230 pt): 16 Zeichen, 190 pt breit, links und rechts 10 pt
        #expect(MatrixDisplayMetrics.columns(forWidth: 210) == 16)
        #expect(MatrixDisplayMetrics.gridLeft(forWidth: 210) == 10)
        // ungerader Rest: links abgerundet auf ganze Punkte
        #expect(MatrixDisplayMetrics.gridLeft(forWidth: 185) == 9)
        let segments = MatrixDisplayMetrics.barSegments(columns: 14)
        #expect(CGFloat(segments) * 6 - 2 == MatrixDisplayMetrics.gridWidth(columns: 14))
    }

    // MARK: - Stile

    @Test("Automatisch: in Hell LCD, in Dunkel VFD; Aus zeichnet nichts")
    func styles() {
        #expect(MatrixDisplayStyle.automatic.look(for: .light) == .lcd)
        #expect(MatrixDisplayStyle.automatic.look(for: .dark) == .vfd)
        #expect(MatrixDisplayStyle.backlit.look(for: .dark) == .backlit)
        #expect(MatrixDisplayStyle.lcd.look(for: .dark) == .lcd)
        #expect(MatrixDisplayStyle.vfd.look(for: .light) == .vfd)
        #expect(MatrixDisplayStyle.blue.look(for: .light) == .blue)
        #expect(MatrixDisplayStyle.led.look(for: .dark) == .led)
        #expect(MatrixDisplayStyle.off.look(for: .light) == nil)

        let defaults = UserDefaults(suiteName: "MatrixDisplayTests-\(UUID().uuidString)")!
        #expect(MatrixDisplayStyle.current(in: defaults) == .automatic)
        defaults.set("backlit", forKey: SettingsKey.matrixDisplay)
        #expect(MatrixDisplayStyle.current(in: defaults) == .backlit)
        defaults.set("unsinn", forKey: SettingsKey.matrixDisplay)
        #expect(MatrixDisplayStyle.current(in: defaults) == .automatic)
    }

    @Test("Leuchtende Punkte heben sich in jedem Stil mit mindestens 4,5:1 vom Grund ab")
    func contrast() {
        for look in MatrixDisplayLook.allCases {
            let palette = look.palette
            #expect(Theme.contrast(palette.lit, palette.top) >= 4.5, "\(look)")
            #expect(Theme.contrast(palette.lit, palette.bottom) >= 4.5, "\(look)")
        }
    }

    // MARK: - Audio-CD

    @Test("Audio-CD: „CD“ vorn in Zeile 1, das Symbol CD leuchtet, keine Symbole der MiniDisc")
    func audioCD() {
        typealias CD = Input.CDPlayback
        var input = input()
        input.showsSources = true
        #expect(Content.make(input).source == .minidisc)
        #expect(Content.make(self.input()).source == nil, "Ohne CD keine Symbole MD und CD")

        input.cd = CD(album: "Nachtfahrt", trackCount: 10, totalSeconds: 2785)
        let stopped = Content.make(input)
        #expect(stopped.source == .cd)
        #expect(stopped.line1Left == "CD 10 TR")
        #expect(stopped.line1Right == "46:25")
        #expect(stopped.line2 == "Nachtfahrt")
        #expect(stopped.ring == .still)
        #expect(stopped.format == nil)
        #expect(stopped.toc == .off && stopped.rec == .off)
        #expect(stopped.spoken.hasPrefix("Audio-CD, Gestoppt, Nachtfahrt"))

        input.cd = CD(album: "Nachtfahrt", trackCount: 10, totalSeconds: 2785, state: .playing,
                      track: 3, title: "Rastplatz", duration: 197, elapsed: 65)
        let playing = Content.make(input)
        #expect(playing.line1Left == "CD \(DotMatrixFont.play) 03")
        #expect(playing.line1Right == "1:05")
        #expect(playing.line2 == "Rastplatz")
        #expect(playing.ring == .spinning)
        #expect(playing.progress == 65.0 / 197.0)
        #expect(Content.composeLine1(playing, columns: 14) == "CD \(DotMatrixFont.play) 03   1:05")

        input.page = .remaining
        #expect(Content.make(input).line1Right == "-2:12")
        input.page = .disc
        #expect(Content.make(input).line2 == "Nachtfahrt")

        input.page = .elapsed
        input.cd?.state = .paused
        input.cd?.title = ""
        let paused = Content.make(input)
        #expect(paused.line1Left == "CD \(DotMatrixFont.pause) 03")
        #expect(paused.line1RightBlinks)
        #expect(paused.ring == .blinking)
        #expect(paused.line2 == "Track 3")

        input.cd = CD(trackCount: 1, totalSeconds: 60)
        #expect(Content.make(input).line2 == "Audio CD")
    }
}
