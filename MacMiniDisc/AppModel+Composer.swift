import AudioPipeline
import Foundation
import NetMDKit

/// Wie eine Playlist des Playlist-Composers auf die MiniDisc im Player passt, zusammen mit dem,
/// was schon in der Warteschlange wartet.
struct PlaylistDiscFit: Equatable {
    /// Disc-Titel der eingelegten MiniDisc, leer ohne.
    let discTitle: String
    let space: QueueSpace
    /// Frames (SP), die die Disc schon belegt.
    let usedFrames: Int
    let totalFrames: Int
    /// Frames (SP), die die Warteschlange schon braucht.
    let queuedFrames: Int
    /// Titel, die die Disc schon hat.
    let trackCount: Int
}

/// Warum eine Playlist nicht in die Warteschlange kam.
enum PlaylistEnqueueError: Error, Equatable {
    /// Nicht alle Titel sind bereit (CD-Titel nicht gesichert, Datei fehlt), oder es gibt keine.
    case notReady
    /// „Übertragen“ geht gerade nicht: kein Player, keine beschreibbare Disc oder kein Platz.
    case cannotTransfer
    /// Dateien ließen sich nicht für die Warteschlange kopieren.
    case files([String])
}

extension AppModel {
    /// Platz für die Titel einer Playlist auf der eingelegten Disc, nach der Warteschlange;
    /// `nil` ohne Disc oder ohne Titel.
    func discFit(for playlist: Playlist) -> PlaylistDiscFit? {
        guard let disc else { return nil }
        let format = playlist.mode.wireformat
        let pending = uploads.pendingItems.map { ($0.duration, $0.mode.wireformat) }
        let planned = playlist.tracks.map { ($0.duration, format) }
        guard let space = QueueSpace.make(disc: disc, tracks: pending + planned) else { return nil }
        let queued = QueueSpace.make(disc: disc, tracks: pending)?.frames ?? 0
        return PlaylistDiscFit(discTitle: disc.title, space: space, usedFrames: disc.usedFrames,
                               totalFrames: disc.totalFrames, queuedFrames: queued, trackCount: disc.trackCount)
    }

    /// „In die Warteschlange“ bzw. „Übertragen“ im Playlist-Composer: alle Titel der Playlist in
    /// ihrer Reihenfolge, im Modus der Playlist. Notizen bleiben weg. Titel von Audio-CDs kommen
    /// aus den verlustfreien Kopien des Composers; die Warteschlange bekommt davon je eine eigene
    /// Kopie (auf APFS ein Klon ohne zusätzlichen Platz), die sie nach der Übertragung löscht.
    /// Die Playlist bleibt, wie sie ist.
    ///
    /// `discTitle`: Ist die MiniDisc vor dem ersten Titel leer, bekommt sie den Namen der
    /// Playlist als Disc-Titel. Gruppen legt der Composer nicht an.
    /// - Returns: Die Zahl der eingereihten Titel, oder warum nichts eingereiht wurde.
    @discardableResult
    func enqueuePlaylist(_ playlist: Playlist, discTitle: Bool, transfer: Bool) async -> Result<Int, PlaylistEnqueueError> {
        let tracks = playlist.tracks
        guard !tracks.isEmpty, tracks.allSatisfy(composer.isReady) else { return .failure(.notReady) }
        if transfer {
            guard canUpload, !uploads.isCancelling, discFit(for: playlist)?.space.fits == true else {
                return .failure(.cannotTransfer)
            }
        }
        let template = TrackTitleTemplate.current
        try? FileManager.default.createDirectory(at: uploads.workFolder, withIntermediateDirectories: true)
        var items: [UploadItem] = []
        var failures: [String] = []
        for entry in tracks {
            guard let source = composer.audioFile(for: entry) else { continue }
            var url = source
            var isCopy = false
            if entry.cdKey != nil {
                let copy = uploads.workFolder.appending(path: "\(UUID().uuidString).m4a")
                do {
                    try FileManager.default.copyItem(at: source, to: copy)
                } catch {
                    failures.append(String(localized: "„\(entry.title)“") + ": " + error.localizedDescription)
                    continue
                }
                url = copy
                isCopy = true
            }
            let metadata = await metadata(for: entry, file: source)
            items.append(uploads.makeItem(url: url, metadata: metadata, mode: playlist.mode, template: template,
                                          isTemporaryCopy: isCopy))
        }
        if !failures.isEmpty {
            for item in items where item.isTemporaryCopy { try? FileManager.default.removeItem(at: item.url) }
            return .failure(.files(failures))
        }
        guard !items.isEmpty else { return .failure(.notReady) }
        if discTitle {
            var batch = CDBatch(album: playlist.name, artist: "", setsNames: true)
            batch.groupsOnUsedDisc = false
            batch.itemIDs = Set(items.map(\.id))
            cdBatches.append(batch)
        }
        appLog.info("Playlist-Composer: \(items.count, privacy: .public) Titel in \(playlist.mode.label, privacy: .public)\(transfer ? ", gleich übertragen" : "", privacy: .public)")
        uploads.append(items, release: transfer)
        if transfer {
            startUploads()
        } else {
            showQueuedNotice()
        }
        return .success(items.count)
    }

    /// Titel, Interpret und Album, wie der Composer sie zeigt. Bei Dateien kommen Sortiernamen
    /// und Albumnummer aus der Datei, solange der Titel nicht umbenannt ist.
    private func metadata(for entry: PlaylistEntry, file: URL) async -> AudioMetadata {
        func nonEmpty(_ text: String) -> String? { text.isEmpty ? nil : text }
        var metadata: AudioMetadata
        if entry.fileURL != nil, let read = try? await AudioPipeline.metadata(of: file) {
            metadata = read
            if read.title != entry.title {
                metadata.titleSort = nil
            }
        } else {
            metadata = AudioMetadata(title: nil, artist: nil, album: nil, duration: entry.duration,
                                     fileName: file.deletingPathExtension().lastPathComponent)
        }
        metadata.title = entry.title
        metadata.artist = nonEmpty(entry.artist)
        metadata.album = nonEmpty(entry.album)
        metadata.albumArtist = nonEmpty(entry.albumArtist)
        metadata.trackNumber = entry.trackNumber
        metadata.duration = entry.duration
        return metadata
    }
}
