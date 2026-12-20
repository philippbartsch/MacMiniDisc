import Testing
@testable import MacMiniDisc

@Suite("Warteschlange in der Seitenleiste")
struct QueueSummaryTests {
    @Test("Leer oder nur Übertragenes: kein Abzeichen")
    func empty() {
        #expect(QueueSummary.make(state: .nothingWaiting, run: nil, finished: 0, hasDisc: true)
                == QueueSummary(badge: 0, detail: "Leer", isWarning: false))
        #expect(QueueSummary.make(state: .nothingWaiting, run: nil, finished: 3, hasDisc: true)
                == QueueSummary(badge: 0, detail: "3 übertragen", isWarning: false))
    }

    @Test("Wartende Titel: Anzahl im Abzeichen, Dauer und ob sie passen")
    func waiting() {
        #expect(QueueSummary.make(state: .ready(count: 2, duration: 205), run: nil, finished: 0, hasDisc: true)
                == QueueSummary(badge: 2, detail: "3:25 · passt", isWarning: false))
        #expect(QueueSummary.make(state: .doesNotFit(count: 5, duration: 5400, message: "…"), run: nil, finished: 0, hasDisc: true)
                == QueueSummary(badge: 5, detail: "1:30:00 · passt nicht", isWarning: true))
        // Ohne Disc lässt sich nichts über den Platz sagen.
        #expect(QueueSummary.make(state: .ready(count: 1, duration: 25), run: nil, finished: 0, hasDisc: false)
                == QueueSummary(badge: 1, detail: "0:25", isWarning: false))
    }

    @Test("Laufende Übertragung: offene Titel im Abzeichen, dazu die wartenden")
    func running() {
        #expect(QueueSummary.make(state: .nothingWaiting, run: (done: 1, total: 3), finished: 1, hasDisc: true)
                == QueueSummary(badge: 2, detail: "Übertrage 2 von 3", isWarning: false))
        #expect(QueueSummary.make(state: .ready(count: 1, duration: 60), run: (done: 0, total: 2), finished: 0, hasDisc: true)
                == QueueSummary(badge: 3, detail: "Übertrage 1 von 2, 1 wartet", isWarning: false))
    }
}

@Suite("Mini-Player")
struct NowPlayingTests {
    @Test("Ohne laufenden Titel: Gestoppt oder Keine Disc")
    func stopped() {
        #expect(NowPlaying.make(track: nil, title: nil, elapsed: nil, duration: nil, isPaused: false, hasDisc: true)
                == NowPlaying(title: "Gestoppt", detail: "MiniDisc", progress: nil))
        #expect(NowPlaying.make(track: nil, title: nil, elapsed: nil, duration: nil, isPaused: false, hasDisc: false).title
                == "Keine Disc")
    }

    @Test("Laufender Titel mit Zeit, Länge und Position")
    func playing() {
        let now = NowPlaying.make(track: 1, title: "Morgenlicht", elapsed: 65, duration: 234, isPaused: false, hasDisc: true)
        #expect(now.title == "Morgenlicht")
        #expect(now.detail == "MiniDisc · Titel 2 · 1:05 / 3:54")
        #expect(abs((now.progress ?? 0) - 65.0 / 234) < 0.0001)
    }

    @Test("Pausiert, ohne Namen")
    func paused() {
        let now = NowPlaying.make(track: 0, title: "", elapsed: 3, duration: nil, isPaused: true, hasDisc: true)
        #expect(now == NowPlaying(title: "Titel 1", detail: "MiniDisc · Titel 1 · 0:03 · Pause", progress: nil))
    }
}
