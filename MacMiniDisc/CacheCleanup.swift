import Foundation

/// Die Arbeitsordner der App im temporären Ordner des Benutzers: eingelesene Titel der Audio-CD
/// und ihre Abschnitte für die Warteschlange (`MacMiniDisc-CD`), aufbereitete Daten für die
/// Übertragung (`MacMiniDisc-Upload`) und Dateien, die andere Apps beim Hineinziehen erst
/// schreiben (`MacMiniDisc-Drops`). Die App leert sie beim Start und Beenden, dazwischen mit
/// „Ablage > Zwischenspeicher leeren …“.
enum WorkFolders {
    static let base: URL = {
        #if DEBUG
        // Testhilfe: `-temporaryFolder <Pfad>` legt die Ordner woanders hin. Eine zweite Instanz
        // neben einer laufenden löschte sonst beim Start deren Dateien.
        if let path = UserDefaults.standard.string(forKey: "temporaryFolder"), !path.isEmpty {
            return URL(filePath: path, directoryHint: .isDirectory)
        }
        #endif
        return FileManager.default.temporaryDirectory
    }()

    static let cd = base.appending(path: "MacMiniDisc-CD", directoryHint: .isDirectory)
    static let upload = base.appending(path: "MacMiniDisc-Upload", directoryHint: .isDirectory)
    static let drops = base.appending(path: "MacMiniDisc-Drops", directoryHint: .isDirectory)
}

/// „Ablage > Zwischenspeicher leeren …“: löscht, was die App auf dem Mac zwischengespeichert hat
/// und gerade nicht braucht. Vor allem die eingelesenen Titel der Audio-CD (bis zu etwa 850 MB
/// je CD), dazu Abschnitte, aufbereitete Daten und übernommene Dateien, die zu keinem Titel in
/// der Warteschlange mehr gehören.
///
/// Titel, die in der Warteschlange warten, behalten ihre Dateien. Sie sind kein Zwischenspeicher,
/// sondern stehen zur Übertragung an, und die Warteschlange löscht sie ohnehin nach der
/// Übertragung oder beim Entfernen. So bleibt die Warteschlange heil: Kein wartender Titel muss
/// beim Übertragen erst wieder von der CD gelesen werden oder fehlt, weil die CD inzwischen
/// draußen ist. Die gespeicherten Antworten und Cover von MusicBrainz (Application Support) bleiben;
/// sie sind klein und ersparen die Abfrage.
struct CacheCleanup: Identifiable {
    /// Eine Datei oder ein Ordner direkt in einem Arbeitsordner.
    struct Entry: Equatable {
        let url: URL
        let bytes: Int64
    }

    let id = UUID()
    /// Was gelöscht wird.
    var removals: [Entry] = []
    /// Eingelesene Titel der eingelegten CD darunter.
    var cdTracks = 0
    /// Titel der Warteschlange, deren Dateien bleiben.
    var keptItems = 0
    /// Größe ihrer Dateien.
    var keptBytes: Int64 = 0

    /// Größe dessen, was gelöscht wird.
    var bytes: Int64 { removals.reduce(0) { $0 + $1.bytes } }

    /// Nichts, das Platz belegt.
    var isEmpty: Bool { bytes == 0 }

    /// Was in `folders` liegt, ohne die Dateien, die wartende Titel brauchen. Ein Eintrag bleibt,
    /// wenn eine dieser Dateien er selbst ist oder in ihm liegt.
    /// - Parameter inUse: je wartendem Titel seine Dateien (Audiodatei, aufbereitete Daten).
    static func plan(folders: [URL], inUse: [[URL]]) -> CacheCleanup {
        let used = inUse.map { $0.map(path) }
        var plan = CacheCleanup()
        var keptPaths: [String] = []
        for folder in folders {
            let names = (try? FileManager.default.contentsOfDirectory(atPath: path(folder))) ?? []
            for name in names.sorted() {
                let entry = folder.appending(path: name)
                let entryPath = path(entry)
                let bytes = size(of: entry)
                if used.joined().contains(where: { $0 == entryPath || $0.hasPrefix(entryPath + "/") }) {
                    keptPaths.append(entryPath)
                    plan.keptBytes += bytes
                } else {
                    plan.removals.append(Entry(url: entry, bytes: bytes))
                }
            }
        }
        plan.keptItems = used.count { files in
            files.contains { file in keptPaths.contains { file == $0 || file.hasPrefix($0 + "/") } }
        }
        return plan
    }

    /// Löscht, was `removals` nennt; liefert, wie viel davon gelöscht ist.
    @discardableResult
    func remove() -> Int64 {
        var freed: Int64 = 0
        for entry in removals {
            do {
                try FileManager.default.removeItem(at: entry.url)
                freed += entry.bytes
            } catch CocoaError.fileNoSuchFile {
                continue
            } catch {
                appLog.error("Zwischenspeicher: \(entry.url.lastPathComponent, privacy: .public) nicht gelöscht: \(error.localizedDescription, privacy: .public)")
            }
        }
        return freed
    }

    /// Pfad ohne Schrägstrich am Ende, mit aufgelösten Links (`/var` und `/private/var`).
    private static func path(_ url: URL) -> String {
        var path = url.standardizedFileURL.resolvingSymlinksInPath().path(percentEncoded: false)
        while path.count > 1 && path.hasSuffix("/") { path.removeLast() }
        return path
    }

    /// Größe einer Datei, bei einem Ordner aller Dateien darin.
    static func size(of url: URL) -> Int64 {
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .fileSizeKey]
        guard let values = try? url.resourceValues(forKeys: keys) else { return 0 }
        if values.isRegularFile == true { return Int64(values.fileSize ?? 0) }
        guard let files = FileManager.default.enumerator(at: url, includingPropertiesForKeys: Array(keys)) else { return 0 }
        var total: Int64 = 0
        for case let file as URL in files {
            let values = try? file.resourceValues(forKeys: keys)
            if values?.isRegularFile == true { total += Int64(values?.fileSize ?? 0) }
        }
        return total
    }

    // MARK: - Texte

    static func format(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }

    /// „412 MB Zwischenspeicher löschen?“
    var title: String {
        String(localized: "\(Self.format(bytes)) Zwischenspeicher löschen?")
    }

    /// Was gelöscht wird, was das heißt und was bleibt.
    var message: String {
        var parts: [String] = []
        switch cdTracks {
        case 0: break
        case 1: parts.append(String(localized: "Der eingelesene Titel der Audio-CD wird vom Mac gelöscht. Reihst du ihn noch einmal ein, liest MacMiniDisc ihn wieder von der CD."))
        default: parts.append(String(localized: "Die \(cdTracks) eingelesenen Titel der Audio-CD werden vom Mac gelöscht. Reihst du sie noch einmal ein, liest MacMiniDisc sie wieder von der CD."))
        }
        if removals.count > (cdTracks > 0 ? 1 : 0) {
            parts.append(cdTracks > 0 ? String(localized: "Dazu kommen Dateien, die die Warteschlange nicht mehr braucht.")
                                      : String(localized: "Gelöscht werden Dateien, die die Warteschlange nicht mehr braucht."))
        }
        switch keptItems {
        case 0: break
        case 1: parts.append(String(localized: "1 Titel in der Warteschlange behält seine Datei (\(Self.format(keptBytes))) bis zur Übertragung."))
        default: parts.append(String(localized: "\(keptItems) Titel in der Warteschlange behalten ihre Dateien (\(Self.format(keptBytes))) bis zur Übertragung."))
        }
        return parts.joined(separator: " ")
    }
}

extension CacheCleanup {
    /// Die Arbeitsordner von CD und Warteschlange und, wenn `drops` gesetzt ist, die übernommenen
    /// Dateien. Behalten wird, was Titel in der Warteschlange brauchen, die noch nicht übertragen
    /// sind: ihre Audiodatei (etwa ein Abschnitt von der CD oder eine übernommene Datei) und ihre
    /// aufbereiteten Daten.
    @MainActor
    static func plan(cd: AudioCDModel, uploads: UploadQueue, drops: URL?) -> CacheCleanup {
        let inUse = uploads.pendingItems.map { [$0.url, uploads.preparedFile(for: $0.id)] }
        var plan = plan(folders: [cd.workFolder, uploads.workFolder] + (drops.map { [$0] } ?? []), inUse: inUse)
        let cacheFolder = path(cd.cacheFolder)
        if plan.removals.contains(where: { path($0.url) == cacheFolder }) {
            plan.cdTracks = cd.cachedNumbers.count
        }
        return plan
    }

    /// Löscht und setzt die Anzeige „eingelesen“ der CD-Seite zurück; liefert die gelöschten Bytes.
    @MainActor
    func run(cd: AudioCDModel) -> Int64 {
        let freed = remove()
        cd.clearCache()
        return freed
    }
}

extension AppModel {
    /// „Zwischenspeicher leeren …“ geht nicht, während eingelesen oder übertragen wird.
    var canClearCache: Bool {
        !cd.isImporting && !uploads.isRunning
    }

    /// Fragt mit der Größe nach, was gelöscht wird. Ist nichts da, sagt das eine kurze Meldung.
    func requestCacheCleanup() {
        guard canClearCache else { return }
        let plan = currentCacheCleanup()
        guard !plan.isEmpty else {
            showNotice(plan.keptItems > 0 ? String(localized: "Nichts zu löschen · Die Warteschlange braucht ihre Dateien noch")
                                          : String(localized: "Nichts zu löschen · Der Zwischenspeicher ist leer"))
            return
        }
        cacheCleanup = plan
    }

    /// Nach der Bestätigung. Gelöscht wird, was jetzt nach denselben Regeln entbehrlich ist.
    func performCacheCleanup() {
        cacheCleanup = nil
        guard canClearCache else {
            errorMessage = String(localized: "Während eingelesen oder übertragen wird, lässt sich der Zwischenspeicher nicht leeren. Es wurde nichts gelöscht.")
            return
        }
        let plan = currentCacheCleanup()
        let freed = plan.run(cd: cd)
        appLog.info("Zwischenspeicher geleert: \(CacheCleanup.format(freed), privacy: .public), \(plan.removals.count, privacy: .public) Einträge, \(plan.cdTracks, privacy: .public) eingelesene CD-Titel; \(plan.keptItems, privacy: .public) Titel der Warteschlange behalten \(CacheCleanup.format(plan.keptBytes), privacy: .public)")
        showNotice(String(localized: "\(CacheCleanup.format(freed)) Zwischenspeicher gelöscht"))
    }

    /// Solange ins Fenster gezogene Dateien übernommen werden, bleiben die übernommenen Dateien.
    private func currentCacheCleanup() -> CacheCleanup {
        CacheCleanup.plan(cd: cd, uploads: uploads, drops: receivingDrops == 0 ? AudioDrop.folder : nil)
    }
}
