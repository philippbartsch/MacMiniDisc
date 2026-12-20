import Foundation
import Testing
@testable import MacMiniDisc

/// „Zwischenspeicher leeren …“: was gelöscht wird, was bleibt, wie groß es ist.
@MainActor
@Suite("Zwischenspeicher leeren")
final class CacheCleanupTests {
    let folder: URL

    init() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("MacMiniDiscTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    deinit {
        try? FileManager.default.removeItem(at: folder)
    }

    @discardableResult
    private func write(_ path: String, bytes: Int) throws -> URL {
        let url = folder.appending(path: path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(count: bytes).write(to: url)
        return url
    }

    private func exists(_ url: URL) -> Bool {
        FileManager.default.fileExists(atPath: url.path(percentEncoded: false))
    }

    @Test("Ohne Ordner oder mit leeren Ordnern gibt es nichts zu löschen")
    func empty() throws {
        let missing = CacheCleanup.plan(folders: [folder.appending(path: "gibt es nicht")], inUse: [])
        #expect(missing.isEmpty)
        #expect(missing.removals.isEmpty)
        try FileManager.default.createDirectory(at: folder.appending(path: "CD"), withIntermediateDirectories: true)
        let empty = CacheCleanup.plan(folders: [folder.appending(path: "CD")], inUse: [])
        #expect(empty.isEmpty)
        #expect(empty.keptItems == 0)
    }

    @Test("Was wartende Titel brauchen, bleibt; der Rest wird gelöscht, mit Größe")
    func keepsFilesInUse() throws {
        let cd = folder.appending(path: "CD")
        let upload = folder.appending(path: "Upload")
        let drops = folder.appending(path: "Drops")
        // Zwischenspeicher der CD: zwei eingelesene Titel in einem Ordner.
        try write("CD/CD-1/1.wav", bytes: 1_000)
        try write("CD/CD-1/2.wav", bytes: 2_000)
        // Abschnitte: einer wartet in der Warteschlange, einer ist übrig.
        let waitingSection = try write("CD/A.wav", bytes: 300)
        try write("CD/B.wav", bytes: 400)
        // Aufbereitete Daten: die des wartenden Titels und ein Rest.
        let prepared = try write("Upload/A", bytes: 50)
        try write("Upload/X", bytes: 60)
        // Übernommene Dateien: eine wartet, eine nicht.
        let waitingDrop = try write("Drops/D1/Lied.m4a", bytes: 70)
        try write("Drops/D2/Anderes.m4a", bytes: 80)
        // Eine eigene Datei des Nutzers liegt woanders und zählt nicht.
        let own = try write("Musik/Eigenes.m4a", bytes: 90)

        // Die Warteschlange nennt die Pfade auch über /private/var.
        let viaPrivate = URL(filePath: "/private" + waitingDrop.path(percentEncoded: false))
        let plan = CacheCleanup.plan(folders: [cd, upload, drops],
                                     inUse: [[waitingSection, prepared], [viaPrivate, upload.appending(path: "D")], [own]])
        #expect(Set(plan.removals.map { $0.url.lastPathComponent }) == ["CD-1", "B.wav", "X", "D2"])
        #expect(plan.bytes == 3_000 + 400 + 60 + 80)
        #expect(plan.keptItems == 2)
        #expect(plan.keptBytes == 300 + 50 + 70)
        #expect(!plan.isEmpty)
        #expect(plan.title.contains(CacheCleanup.format(plan.bytes)))

        #expect(plan.remove() == plan.bytes)
        for entry in plan.removals { #expect(!exists(entry.url)) }
        for kept in [waitingSection, prepared, waitingDrop, own] { #expect(exists(kept)) }
        // Danach bleibt nichts mehr zu löschen, und die Ordner selbst sind noch da.
        let after = CacheCleanup.plan(folders: [cd, upload, drops],
                                      inUse: [[waitingSection, prepared], [waitingDrop]])
        #expect(after.isEmpty)
        #expect(after.keptItems == 2)
        #expect(exists(cd) && exists(upload) && exists(drops))
    }

    @Test("Schon gelöschte Einträge zählen nicht als gelöscht")
    func alreadyGone() throws {
        let file = try write("CD/B.wav", bytes: 400)
        let plan = CacheCleanup.plan(folders: [folder.appending(path: "CD")], inUse: [])
        try FileManager.default.removeItem(at: file)
        #expect(plan.remove() == 0)
    }

    @Test("Gesperrt, solange übertragen wird")
    func lockedWhileTransferring() {
        let model = AppModel()
        #expect(model.canClearCache)
        model.uploads.beginRunForTests()
        #expect(!model.canClearCache)
        model.requestCacheCleanup()
        #expect(model.cacheCleanup == nil)
    }
}
