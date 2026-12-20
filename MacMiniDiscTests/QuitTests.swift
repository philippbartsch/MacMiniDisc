import Foundation
import NetMDKit
import Testing
@testable import MacMiniDisc

/// Beenden mit offener Meldung: Solange ein Sheet am Fenster hängt, ignoriert AppKit `terminate`.
/// Vor dem Beenden schließt die App deshalb alle ihre Dialoge; jeder davon heißt „Abbrechen“.
@MainActor
@Suite("Beenden mit offenem Dialog")
struct QuitTests {
    @Test("Alle Dialoge der App gehen zu, ohne etwas auszuführen")
    func dismissesAllDialogs() {
        let model = AppModel()
        let disc = Disc(title: "Test Disc", fullWidthTitle: "", writable: true, writeProtected: false,
                        usedFrames: 0, totalFrames: 80 * 60 * 512, leftFrames: 80 * 60 * 512, trackCount: 1, groups: [])
        model.problem = ErrorHelp.audioFile("„Kaputt.wav“ enthält keine Audiodaten.")
        model.isImporting = true
        model.renameRequest = RenameRequest(target: .disc, title: "Test Disc", fullWidthTitle: "")
        model.deleteRequest = DeleteRequest(kind: .tracks([0]), disc: disc)
        model.cacheCleanup = CacheCleanup()

        model.dismissDialogsForQuit()

        #expect(model.problem == nil)
        #expect(!model.isImporting)
        #expect(model.renameRequest == nil)
        #expect(model.deleteRequest == nil)
        #expect(model.cacheCleanup == nil)
        // Für den Fehlerbericht bleibt die letzte Meldung erhalten.
        #expect(model.lastProblem?.message.contains("Kaputt.wav") == true)
    }
}
