import AudioCD
import AudioPipeline
import Foundation
import NetMDKit

/// Titel einer Audio-CD, die zusammen eingereiht wurden. Nach der Übertragung wird aus dem Album
/// der Disc-Titel (leere MiniDisc) oder eine Gruppe.
struct CDBatch: Identifiable {
    let id = UUID()
    var album: String
    var artist: String
    /// Disc-Titel bzw. Gruppe setzen (Einstellung beim Einreihen).
    var setsNames: Bool
    /// Auf eine MiniDisc mit Titeln kommt eine Gruppe mit dem Album; ohne nur der Disc-Titel auf
    /// eine leere (Playlist-Composer).
    var groupsOnUsedDisc = true
    /// Einträge der Warteschlange.
    var itemIDs: Set<UUID> = []
    /// Auf der Disc gelandet, als Titel (ab 0).
    var uploadedTracks: [Int] = []
    /// Die Disc hatte vor dem ersten Titel des Albums noch keine Titel.
    var discWasEmpty: Bool?
    /// Disc-Titel oder Gruppe ist gesetzt; weitere Titel des Albums ändern nichts mehr.
    var isNamed = false

    /// Disc-Titel für eine leere MiniDisc: „Interpret - Album“, ohne Interpret nur das Album. Mit
    /// ASCII-Bindestrich, denn den Gedankenstrich kennt die MiniDisc nicht.
    var discTitle: String {
        artist.isEmpty ? album : "\(artist) - \(album)"
    }
}

/// Ob die gewählten Titel der CD auf die MiniDisc passen, im Modus für neue Titel und, falls
/// nicht, im kleinsten Modus, in dem sie passen.
struct CDFit: Equatable {
    /// Platz im eingestellten Modus, zusammen mit der Warteschlange; `nil` ohne Auswahl.
    let space: QueueSpace?
    let mode: RecordingMode
    /// Ein Modus mit längerer Spielzeit, in dem alles passt; `nil`, wenn es schon passt oder
    /// auch in LP4 nicht.
    let suggestion: RecordingMode?

    var fits: Bool { space?.fits ?? false }

    /// `pending`: Titel, die schon in der Warteschlange stehen; `selected`: Dauer der gewählten
    /// Titel der CD, die in `mode` dazukämen.
    static func make(disc: Disc, pending: [(duration: TimeInterval, format: Wireformat)],
                     selected: [TimeInterval], mode: RecordingMode) -> CDFit {
        func space(_ mode: RecordingMode) -> QueueSpace? {
            selected.isEmpty ? nil : QueueSpace.make(disc: disc, tracks: pending + selected.map { ($0, mode.wireformat) })
        }
        let current = space(mode)
        var suggestion: RecordingMode?
        if let current, !current.fits {
            suggestion = RecordingMode.allCases
                .filter { FreeTime.factor($0) > FreeTime.factor(mode) }
                .first { space($0)?.fits == true }
        }
        return CDFit(space: current, mode: mode, suggestion: suggestion)
    }
}

/// Ins Fenster gezogene Dateien, die auf der Audio-CD liegen.
struct CDDrop: Equatable {
    /// Das CD-Symbol selbst: die ganze CD.
    var wholeCD = false
    /// Einzelne Titel daraus, nach Nummer.
    var numbers: Set<Int> = []
    /// Alles andere, wie bisher als Dateien.
    var rest: [URL] = []

    var isEmpty: Bool { !wholeCD && numbers.isEmpty }

    init(urls: [URL], volumeURL: URL) {
        func path(_ url: URL) -> String {
            var path = url.standardizedFileURL.path(percentEncoded: false)
            while path.count > 1 && path.hasSuffix("/") { path.removeLast() }
            return path
        }
        let root = path(volumeURL)
        for url in urls {
            let file = path(url)
            if file == root {
                wholeCD = true
            } else if file.hasPrefix(root + "/"), let number = CDVolumeContent.trackNumber(ofFile: url.lastPathComponent) {
                numbers.insert(number)
            } else {
                rest.append(url)
            }
        }
    }
}

extension AppModel {
    func startAudioCD() {
        cd.onInserted = { [weak self] in
            self?.cdInserted()
        }
        cd.start()
        #if DEBUG
        installCDTestHook()
        #endif
    }

    #if DEBUG
    /// Testhilfe ohne Mausklick: `MacMiniDisc.debug.cd` mit „select 2,3,4“, „all“, „queue“,
    /// „transfer“, „cancel“, „eject“, „lookup“ (erneut bei MusicBrainz suchen) oder „release 2“
    /// (zweite Ausgabe wählen), wie die Häkchen und Knöpfe der CD-Seite. Dazu „unqueue“ (alle
    /// Titel, die auf „Übertragen“ warten, aus der Warteschlange entfernen) und „read 2,3 lp2“:
    /// diese Titel wie „In die Warteschlange“ einlesen, mit den Grenzen des Modus, aber ohne
    /// MiniDisc und ohne Warteschlange (der Abschnitt wird gleich wieder gelöscht, wie beim
    /// Entfernen aus der Warteschlange). „cache“ öffnet die Rückfrage von „Zwischenspeicher leeren …“,
    /// „cache clear“ leert ihn ohne Rückfrage. Wiedergabe: „play 3“ (wie ein Doppelklick auf Titel 3),
    /// „toggle“, „stop“, „next“, „previous“ (wie die Knöpfe des Mini-Players), „source md|cd“. Andere Instanzen der App kennen die neuen Befehle
    /// nicht und lassen sie liegen.
    private func installCDTestHook() {
        DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name("MacMiniDisc.debug.cd"), object: nil, queue: .main
        ) { [weak self] notification in
            let command = notification.object as? String ?? ""
            MainActor.assumeIsolated {
                guard let self else { return }
                self.runCDTestCommand(command)
            }
        }
    }

    private func runCDTestCommand(_ command: String) {
        appLog.info("Testhilfe CD: \(command, privacy: .public)")
        switch command {
        case let select where select.hasPrefix("select "):
            let numbers = Set(select.dropFirst(7).split(separator: ",").compactMap { Int($0) })
            for track in cd.tracks { cd.setSelected(track.number, numbers.contains(track.number)) }
        case "all": cd.selectAll(true)
        case "queue": importCD(transfer: false)
        case "transfer": importCD(transfer: true)
        case "cancel": cancelCDImport()
        case "eject": ejectCD()
        case "lookup": cd.retryLookup()
        case "unqueue":
            for item in uploads.heldItems { uploads.remove(item.id) }
        case "cache":
            requestCacheCleanup()
            if let cacheCleanup {
                appLog.info("Testhilfe CD: \(cacheCleanup.title, privacy: .public) \(cacheCleanup.message, privacy: .public)")
            }
        case "cache clear": performCacheCleanup()
        case let read where read.hasPrefix("read "):
            let parts = read.split(separator: " ")
            let numbers = Set(parts.count > 1 ? parts[1].split(separator: ",").compactMap { Int($0) } : [])
            let mode = parts.count > 2 ? RecordingMode(rawValue: String(parts[2])) ?? uploads.mode : uploads.mode
            for track in cd.tracks { cd.setSelected(track.number, numbers.contains(track.number)) }
            var sections: [Int] = []
            cd.importSelected(alignment: mode.samplesPerSoundGroup) { _, section in
                sections.append(section.sampleCount)
                try? FileManager.default.removeItem(at: section.url)
            } completion: { [weak self] error in
                guard let self else { return }
                appLog.info("Testhilfe CD: \(mode.label, privacy: .public), Abschnitte \(sections, privacy: .public) Samples\(error.map { ", Fehler: \($0.localizedDescription)" } ?? "", privacy: .public), eingelesen \(self.cd.cachedNumbers.sorted(), privacy: .public)")
            }
        case let play where play.hasPrefix("play "):
            if let number = Int(play.dropFirst(5)) { playCD(track: number) }
        case "toggle": transportToggle()
        case "stop": transport(.stop)
        case "next": transport(.next)
        case "previous": transport(.previous)
        case "source md": choosePlaybackSource(.minidisc)
        case "source cd": choosePlaybackSource(.cd)
        case let release where release.hasPrefix("release "):
            if let index = Int(release.dropFirst(8)), cd.releases.indices.contains(index - 1) {
                cd.chooseRelease(cd.releases[index - 1].id)
            }
        default: break
        }
        appLog.info("Testhilfe CD: Quelle \(self.playbackSource == .cd ? "CD" : "MD", privacy: .public), CD-Wiedergabe \(String(describing: self.cd.player.state), privacy: .public) Titel \(self.cd.player.track ?? 0, privacy: .public) bei \(Int(self.cd.player.elapsed), privacy: .public) s")
        appLog.info("Testhilfe CD: gewählt \(self.cd.selectedTracks.map(\.number), privacy: .public), eingelesen \(self.cd.cachedNumbers.sorted(), privacy: .public), Warteschlange \(self.uploads.pendingItems.count, privacy: .public), \(self.uploads.mode.label, privacy: .public), einlesbar \(self.canImportCD, privacy: .public), passt \(self.cdFit?.fits == true, privacy: .public)")
    }
    #endif

    /// Eine CD ist eingelegt: Die Seitenleiste zeigt sie, die CD-Seite wählt `ContentView`. In
    /// die Warteschlange kommt nichts von selbst.
    private func cdInserted() {
        cdInsertions += 1
    }

    /// macOS hat MacMiniDisc mit der CD geöffnet: beim Einlegen (Einstellung „Beim Einlegen einer
    /// Audio-CD MacMiniDisc öffnen“) oder weil sie aufs Dock-Symbol gezogen wurde. Wie beim Einlegen
    /// zeigt das die CD-Seite, außer während einer Übertragung; in die Warteschlange kommt nichts.
    func cdOpened() {
        cdInsertions += 1
    }

    /// „CD zeigen“ in den Details zur CD: die CD-Seite, auch während einer Übertragung.
    func showCDPage() {
        cdPageRequests += 1
    }

    // MARK: - Platz

    /// Passen die gewählten Titel zusammen mit der Warteschlange auf die Disc?
    var cdFit: CDFit? {
        guard let disc else { return nil }
        return CDFit.make(disc: disc, pending: uploads.pendingItems.map { ($0.duration, $0.mode.wireformat) },
                          selected: cd.selectedTracks.map(\.duration), mode: uploads.mode)
    }

    /// Lassen sich die gewählten Titel einreihen? Wie beim Hinzufügen von Dateien auch ohne
    /// Player oder MiniDisc: Sie warten dann in der Warteschlange.
    var canImportCD: Bool {
        cd.phase == .ready && !cd.isImporting && !cd.selectedTracks.isEmpty
    }

    /// „Einlesen und übertragen“ geht nur mit beschreibbarer MiniDisc, auf die die Auswahl passt.
    var canImportAndTransferCD: Bool {
        canImportCD && (canUpload || CDDemo.isOn) && !uploads.isCancelling && cdFit?.fits == true
    }

    // MARK: - Einlesen

    /// Liest die gewählten Titel ein und reiht sie mit den Namen der CD-Seite ein. Schon
    /// eingelesene Titel kommen aus dem Zwischenspeicher, ohne die CD noch einmal zu lesen.
    ///
    /// `transfer` („Einlesen und übertragen“, oder „In die Warteschlange“ mit „Übertragung
    /// sofort starten“): Jeder Titel geht gleich nach dem Einlesen auf die Disc, die Übertragung
    /// wartet auf die übrigen. Mit „Pro Album“ beim Angleichen erst, wenn alle da sind, denn die
    /// gemeinsame Anpassung braucht alle Titel. Sonst warten die Titel auf „Übertragen“, ohne
    /// beschreibbare MiniDisc auch mit „Übertragung sofort starten“.
    func importCD(transfer: Bool) {
        guard canImportCD else { return }
        let canTransfer = canUpload || CDDemo.isOn
        guard !transfer || canTransfer else { return }
        let chosen = cd.selectedTracks
        let mode = uploads.mode
        let startNow = transfer || (AppSettings.startUploadsImmediately && canTransfer)
        if startNow {
            guard let disc else { return }
            let tracks = uploads.pendingItems.map { ($0.duration, $0.mode.wireformat) }
                + chosen.map { ($0.duration, mode.wireformat) }
            if let detail = UploadSpace.check(disc: disc, tracks: tracks).message {
                problem = ErrorHelp.discFull(detail, titleCount: chosen.count)
                return
            }
        }
        let album = cd.album.trimmingCharacters(in: .whitespaces)
        let artist = cd.artist.trimmingCharacters(in: .whitespaces)
        let batch = CDBatch(album: album, artist: artist, setsNames: AppSettings.cdSetsDiscTitle)
        cdBatches.append(batch)
        // Beim Angleichen „Pro Album“ erst kodieren, wenn das ganze Album eingelesen ist.
        let albumKey = LoudnessPlanner.albumKey(album: album, albumArtist: artist)
        uploads.albumArriving(albumKey)
        let streams = startNow && uploads.loudnessMode != .album
        if streams {
            uploads.expectIncoming(chosen.count, seconds: chosen.reduce(0) { $0 + $1.duration }, mode: mode)
        }
        let template = TrackTitleTemplate.current
        appLog.info("Audio-CD: \(chosen.count, privacy: .public) Titel in \(mode.label, privacy: .public)\(startNow ? ", gleich übertragen" : "", privacy: .public)")

        cd.importSelected(alignment: mode.samplesPerSoundGroup) { [weak self] track, imported in
            guard let self else { return }
            let title = cd.displayTitle(track)
            let metadata = AudioMetadata(
                title: title, artist: track.artist.isEmpty ? (artist.isEmpty ? nil : artist) : track.artist,
                album: album.isEmpty ? nil : album, duration: imported.duration,
                fileName: "\(track.number) \(title)", trackNumber: track.number,
                albumArtist: artist.isEmpty ? nil : artist
            )
            let item = uploads.makeItem(url: imported.url, metadata: metadata, mode: mode, template: template,
                                        isTemporaryCopy: true)
            if let index = cdBatches.firstIndex(where: { $0.id == batch.id }) {
                cdBatches[index].itemIDs.insert(item.id)
            }
            if streams {
                if uploads.appendIncoming(item), !uploads.isRunning { startUploads() }
            } else {
                uploads.append([item], release: false)
            }
        } completion: { [weak self] error in
            self?.uploads.albumArrived(albumKey)
            self?.cdImportFinished(batch.id, transfer: startNow, streamed: streams, error: error)
        }
    }

    private func cdImportFinished(_ batchID: UUID, transfer: Bool, streamed: Bool, error: Error?) {
        if streamed { uploads.expectIncoming(0) }
        // Hat der Composer gewartet, ist die CD jetzt frei.
        composer.saveMissingCDTracks()
        let ids = cdBatches.first { $0.id == batchID }?.itemIDs ?? []
        if ids.isEmpty { cdBatches.removeAll { $0.id == batchID } }
        if let error, !(error is CancellationError) {
            show(error, context: String(localized: "Die CD wurde nicht vollständig eingelesen."))
        }
        guard error == nil, !ids.isEmpty else { return }
        if transfer && !streamed {
            uploads.release(ids)
            startUploads()
        } else if !transfer {
            showQueuedNotice()
        }
        if AppSettings.cdEjectAfterImport { ejectCD() }
    }

    func cancelCDImport() {
        cd.cancelImport()
    }

    // MARK: - Auswerfen

    func ejectCD() {
        Task {
            do {
                try await cd.eject()
            } catch {
                appLog.error("Audio-CD auswerfen: \(error.localizedDescription, privacy: .public)")
                show(error)
            }
        }
    }

    // MARK: - Disc-Titel und Gruppe

    /// Ein Titel ist auf der Disc. Gehört er zu einem Album von einer CD, merkt sich die App, als
    /// welcher Titel, und ob die Disc davor leer war.
    func trackUploaded(_ id: UUID, _ track: DiscTrack) {
        if let index = cdBatches.firstIndex(where: { $0.itemIDs.contains(id) }) {
            if cdBatches[index].discWasEmpty == nil {
                cdBatches[index].discWasEmpty = (disc?.trackCount ?? 0) == 0
            }
            cdBatches[index].uploadedTracks.append(track.index)
        }
        updateDisc { $0 = $0.appendingTrack(track) }
    }

    /// Nach der Übertragung: Auf eine leere MiniDisc kommt „Interpret - Album“ als Disc-Titel,
    /// sonst stehen die neuen Titel in einer Gruppe mit dem Albumnamen. Nur wenn die Einstellung
    /// an ist, ein Album bekannt ist und die Titel zusammenhängen.
    func nameCDAlbums() {
        for index in cdBatches.indices where !cdBatches[index].isNamed && !cdBatches[index].uploadedTracks.isEmpty {
            cdBatches[index].isNamed = true
            let batch = cdBatches[index]
            guard batch.setsNames, !batch.album.isEmpty, let disc, canEdit else { continue }
            if batch.discWasEmpty == true {
                setDiscTitle(for: batch, disc: disc)
            } else if batch.groupsOnUsedDisc {
                createAlbumGroup(for: batch, disc: disc)
            }
        }
        // Fertige Alben vergessen; was noch in der Warteschlange wartet, bleibt.
        let waiting = Set(uploads.pendingItems.map(\.id))
        cdBatches.removeAll { $0.isNamed && $0.itemIDs.isDisjoint(with: waiting) }
    }

    /// „Interpret - Album“ (ohne Interpret nur das Album), notfalls gekürzt, bis es in die
    /// Titeltabelle passt. Japanische Namen kommen in den vollbreiten Titel.
    private func setDiscTitle(for batch: CDBatch, disc: Disc) {
        let text = batch.discTitle
        let japanese = AudioMetadata.containsJapanese(text)
        var title = japanese ? TitleSanitizer.halfWidth(text) : text
        let fullWidth: String? = japanese ? TitleSanitizer.fullWidth(text) : nil
        while !title.isEmpty, !titlesFit(.disc, title: title, fullWidthTitle: fullWidth) {
            title.removeLast()
        }
        guard !title.isEmpty else {
            appLog.info("Audio-CD: Disc-Titel passt nicht mehr in die Titeltabelle")
            return
        }
        appLog.info("Audio-CD: Disc-Titel „\(title, privacy: .public)“")
        applyDiscRename(title: title, fullWidthTitle: fullWidth, previous: (disc.title, disc.fullWidthTitle),
                        undoManager: nil)
    }

    /// Gruppe mit dem Albumnamen um die neuen Titel, wenn sie zusammenhängen und noch in keiner
    /// Gruppe stehen.
    private func createAlbumGroup(for batch: CDBatch, disc: Disc) {
        let tracks = batch.uploadedTracks.sorted()
        guard let first = tracks.first, canGroup(tracks) else {
            appLog.info("Audio-CD: keine Gruppe, die Titel hängen nicht zusammen")
            return
        }
        let japanese = AudioMetadata.containsJapanese(batch.album)
        do {
            let layout = try disc.layout.addingGroup(
                first: first, count: tracks.count,
                title: japanese ? TitleSanitizer.halfWidth(batch.album) : batch.album,
                fullWidthTitle: japanese ? batch.album : nil
            )
            let result = disc.withLayout(layout)
            guard TitleLimits.fits(result) else {
                appLog.info("Audio-CD: Gruppenname passt nicht mehr in die Titeltabelle")
                return
            }
            appLog.info("Audio-CD: Gruppe „\(batch.album, privacy: .public)“ für Titel \(first + 1, privacy: .public)–\(first + tracks.count, privacy: .public)")
            applyGroupChange(result, previous: disc, label: String(localized: "Lege Gruppe an …"),
                             actionName: String(localized: "Gruppe anlegen"), undoManager: nil)
        } catch {
            appLog.error("Audio-CD: Gruppe nicht angelegt: \(error.localizedDescription, privacy: .public)")
        }
    }

    // MARK: - Ziehen und Ablegen

    /// Abgelegte Dateien, die auf einer Audio-CD liegen: das CD-Symbol aus dem Finder oder
    /// einzelne Titel daraus. Sie nehmen denselben Weg wie die CD-Seite: einlesen und
    /// einreihen, bei einzelnen Titeln nur diese. Liefert die übrigen Dateien.
    func takeCDFiles(_ urls: [URL]) -> [URL] {
        guard let volume = cd.volume else { return urls }
        let drop = CDDrop(urls: urls, volumeURL: volume.url)
        guard !drop.isEmpty else { return urls }
        cdDropped(drop.wholeCD ? nil : drop.numbers)
        return drop.rest
    }

    /// Die CD (oder einzelne Titel daraus) wurde ins Fenster gezogen: zeigen und einreihen.
    private func cdDropped(_ numbers: Set<Int>?) {
        cdDropRequests += 1
        guard cd.phase == .ready, !cd.isImporting else { return }
        if let numbers {
            for track in cd.tracks { cd.setSelected(track.number, numbers.contains(track.number)) }
        }
        guard canImportCD else { return }
        importCD(transfer: false)
    }
}
