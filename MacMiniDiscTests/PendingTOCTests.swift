import NetMDKit
import Testing
@testable import MacMiniDisc

@Suite("Finalisieren: ausstehende Änderungen am Inhaltsverzeichnis")
struct PendingTOCTests {
    @Test("Anfangs gibt es nichts zu finalisieren, nach einer Änderung schon")
    func markChanged() {
        var toc = PendingTOC()
        #expect(!toc.isPending)
        toc.markChanged()
        #expect(toc.isPending)
    }

    @Test("Finalisieren hakt nur ab, was vor seinem Beginn geändert wurde")
    func finalizedOnlyClearsOlderChanges() {
        var toc = PendingTOC()
        toc.markChanged()
        let start = toc.generation
        toc.finalized(startedAt: start)
        #expect(!toc.isPending)

        toc.markChanged()
        let second = toc.generation
        toc.markChanged()           // während des Finalisierens umbenannt
        toc.finalized(startedAt: second)
        #expect(toc.isPending)
    }

    @Test("Schreibt der Player von selbst, ist nichts mehr offen – außer eine Änderung läuft noch")
    func observedWriting() {
        var toc = PendingTOC()
        toc.markChanged()
        toc.observe(.ready, changesRunning: false)
        #expect(toc.isPending)
        toc.observe(.writingTOC, changesRunning: true)
        #expect(toc.isPending)
        toc.observe(.writingTOC, changesRunning: false)
        #expect(!toc.isPending)
    }

    @Test("Disc-Wechsel oder Trennen setzt zurück")
    func reset() {
        var toc = PendingTOC()
        toc.markChanged()
        toc.reset()
        #expect(!toc.isPending)
    }
}
