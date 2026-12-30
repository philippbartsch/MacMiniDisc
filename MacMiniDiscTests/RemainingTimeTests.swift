import Foundation
import Testing
@testable import MacMiniDisc

@Suite("Restzeit: Tempo und Minuten")
struct TransferSpeedTests {
    private let start = Date(timeIntervalSinceReferenceDate: 0)

    /// Überträgt `wall` Sekunden lang mit `rate` Sekunden Spielzeit je Sekunde.
    private func run(_ speed: inout TransferSpeed, mode: RecordingMode = .sp, rate: Double, wall: Int) {
        let id = UUID()
        for step in 0...(wall * 4) {
            let time = Double(step) / 4
            speed.observe(id, mode: mode, played: time * rate, at: start + time)
        }
    }

    @Test("Eine volle 74er MD in SP dauert rund 40 Minuten")
    func fullDisc() {
        let seconds = TransferSpeed().transferTime(74 * 60, mode: .sp, tracks: 18)
        #expect((38...42).contains(RemainingTime.minutes(seconds, shown: nil)))
    }

    @Test("Passt zu den am MZ-N707 gemessenen Zeiten")
    func measuredTransfers() {
        let speed = TransferSpeed()
        // Je zwei Titel: 170 s in SP, 540 s in LP2 und in LP4.
        #expect(abs(speed.transferTime(170, mode: .sp, tracks: 2) - 104.5) < 3)
        #expect(abs(speed.transferTime(540, mode: .lp2, tracks: 2) - 53.8) < 3)
        #expect(abs(speed.transferTime(540, mode: .lp4, tracks: 2) - 44.3) < 3)
    }

    @Test("Das gemessene Tempo löst den üblichen Wert ab, je Modus")
    func measured() {
        var speed = TransferSpeed()
        run(&speed, rate: 1.2, wall: 10)
        // Nach 10 s zählt die Messung erst zu knapp einem Drittel.
        #expect(speed.speed(.sp) < 1.75 && speed.speed(.sp) > 1.6)
        run(&speed, rate: 1.2, wall: 180)
        #expect(abs(speed.speed(.sp) - 1.2) < 0.01)
        #expect(speed.speed(.lp2) == TransferSpeed.typical(.lp2))
    }

    @Test("Pausen zwischen zwei Titeln zählen nicht zum Tempo")
    func gapBetweenTracks() {
        var speed = TransferSpeed()
        run(&speed, rate: 1.9, wall: 60)
        let before = speed.speed(.sp)
        let next = UUID()
        speed.observe(next, mode: .sp, played: 0, at: start + 300)
        speed.observe(next, mode: .sp, played: 0, at: start + 305)
        speed.observe(next, mode: .sp, played: 0.1, at: start + 305.05)
        #expect(speed.speed(.sp) == before)
    }

    @Test("Stockt die Übertragung lange, bleibt das Tempo begrenzt")
    func stall() {
        var speed = TransferSpeed()
        let id = UUID()
        speed.observe(id, mode: .sp, played: 1, at: start)
        speed.observe(id, mode: .sp, played: 1.5, at: start + 3600)
        #expect(speed.speed(.sp) == TransferSpeed.typical(.sp) / 4)
    }

    @Test("Ganze Minuten; unter einer Minute 0")
    func minutes() {
        #expect(RemainingTime.minutes(0, shown: nil) == 0)
        #expect(RemainingTime.minutes(59, shown: nil) == 0)
        #expect(RemainingTime.minutes(60, shown: nil) == 1)
        #expect(RemainingTime.minutes(12 * 60 + 20, shown: nil) == 12)
        #expect(RemainingTime.minutes(12 * 60 + 40, shown: nil) == 13)
    }

    @Test("Die Anzeige springt an der Grenze nicht hin und her")
    func steady() {
        // Von 13 auf 12, danach schwankt die Schätzung um die Grenze.
        #expect(RemainingTime.minutes(12 * 60 + 29, shown: 13) == 12)
        #expect(RemainingTime.minutes(12 * 60 + 45, shown: 12) == 12)
        #expect(RemainingTime.minutes(70, shown: 0) == 0)
        // Kommen Titel dazu, steigt sie.
        #expect(RemainingTime.minutes(13 * 60 + 5, shown: 12) == 13)
        #expect(RemainingTime.minutes(95, shown: 0) == 2)
    }

    @Test("Text: weniger als eine, eine, mehrere Minuten")
    func text() {
        #expect(RemainingTime.text(minutes: 0) == "Noch weniger als 1 Minute")
        #expect(RemainingTime.text(minutes: 1) == "Noch etwa 1 Minute")
        #expect(RemainingTime.text(minutes: 12) == "Noch etwa 12 Minuten")
    }
}

@MainActor
@Suite("Restzeit: Warteschlange")
struct QueueRemainingTimeTests {
    private func makeQueue() -> UploadQueue {
        // Nichts davon schreibt Einstellungen oder Dateien.
        UploadQueue(workFolder: FileManager.default.temporaryDirectory
            .appendingPathComponent("MacMiniDiscTests-\(UUID().uuidString)"))
    }

    private func item(_ title: String, minutes: Double, _ state: UploadItem.State = .waiting,
                      released: Bool = true) -> UploadItem {
        UploadItem(id: UUID(), url: URL(filePath: "/dev/null"), title: title, duration: minutes * 60,
                   mode: .sp, state: state, isReleased: released)
    }

    @Test("Nur die laufende Übertragung zählt, ohne wartende und fertige Titel")
    func countsRun() {
        let queue = makeQueue()
        let items = [item("Fertig", minutes: 19, .done(track: 0)), item("Läuft", minutes: 19, .transferring(0.5)),
                     item("Freigegeben", minutes: 9.5), item("Wartet", minutes: 38, released: false)]
        queue.loadDemo(items, running: false)
        #expect(queue.remainingMinutes == nil)
        queue.loadDemo(items, running: true)
        // (9,5 + 9,5) min / 1,9 und zweimal 7 s.
        #expect(queue.remainingMinutes == 10)
        #expect(queue.displayTransfer.remainingMinutes == 10)
    }

    @Test("Nach „Abbrechen“ zählt nur noch der laufende Titel")
    func cancelling() {
        let queue = makeQueue()
        queue.loadDemo([item("Läuft", minutes: 19, .transferring(0.5)), item("B", minutes: 19), item("C", minutes: 19)],
                       running: true)
        #expect(queue.remainingMinutes == 25)
        queue.cancel()
        #expect(queue.remainingMinutes == 5)
    }

    @Test("Ein langsamer Player verlängert die Restzeit")
    func slowPlayer() {
        let queue = makeQueue()
        let running = item("Läuft", minutes: 19, .transferring(0))
        queue.loadDemo([running, item("B", minutes: 19)], running: true)
        #expect(queue.remainingMinutes == 20)
        let start = Date(timeIntervalSinceReferenceDate: 0)
        for second in 0...200 {
            queue.measureSpeed(running.id, fraction: 0.001 + Double(second) * 0.95 / (19 * 60), at: start + Double(second))
        }
        // Halb so schnell wie üblich: Mit der nächsten Änderung der Liste gilt das neue Tempo.
        queue.loadDemo(queue.items, running: true)
        #expect(queue.remainingMinutes == 40)
    }

    @Test("Titel, die noch von der CD kommen, zählen schon mit")
    func incomingFromCD() {
        let queue = makeQueue()
        queue.loadDemo([item("Läuft", minutes: 19, .transferring(0))], running: true)
        #expect(queue.remainingMinutes == 10)
        queue.expectIncoming(2, seconds: 19 * 60, mode: .sp)
        #expect(queue.remainingMinutes == 20)
        queue.expectIncoming(0)
        #expect(queue.remainingMinutes == 10)
        // In LP4 dauert das Einlesen länger als die Übertragung.
        queue.expectIncoming(8, seconds: 90 * 60, mode: .lp4)
        #expect(queue.remainingMinutes == 18)
    }
}
