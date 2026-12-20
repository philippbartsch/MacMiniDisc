import Foundation
import UniformTypeIdentifiers

/// Ordner mit Audiodateien, z. B. ein Album: die Dateien finden und in eine sinnvolle
/// Reihenfolge bringen.
public enum AudioFolder {
    /// Alle Audiodateien im Ordner und seinen Unterordnern, ohne versteckte Dateien und ohne
    /// den Inhalt von Paketen.
    public static func audioFiles(in folder: URL) -> [URL] {
        let keys: [URLResourceKey] = [.isRegularFileKey, .contentTypeKey]
        guard let enumerator = FileManager.default.enumerator(
            at: folder, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles, .skipsPackageDescendants]
        ) else { return [] }
        var files: [URL] = []
        for case let url as URL in enumerator {
            guard let values = try? url.resourceValues(forKeys: Set(keys)), values.isRegularFile == true else { continue }
            let type = values.contentType ?? UTType(filenameExtension: url.pathExtension)
            if type?.conforms(to: .audio) == true { files.append(url) }
        }
        return files
    }

    /// Reihenfolge wie auf dem Album: Unterordner nach ihrem Namen (Dateien direkt im Ordner
    /// zuerst). Innerhalb eines Ordners nach CD- und Titelnummer, wenn jede Datei dort eine
    /// Titelnummer hat, sonst nach dem Dateinamen, wie im Finder („2“ vor „10“).
    public static func albumOrder<Entry>(_ entries: [Entry], url: (Entry) -> URL, metadata: (Entry) -> AudioMetadata) -> [Entry] {
        func before(_ a: String, _ b: String) -> Bool { a.localizedStandardCompare(b) == .orderedAscending }
        let folders = Dictionary(grouping: entries.indices) { url(entries[$0]).deletingLastPathComponent().standardizedFileURL.path }
        return folders.keys.sorted(by: before).flatMap { folder -> [Entry] in
            let byName = folders[folder]!.sorted { before(url(entries[$0]).lastPathComponent, url(entries[$1]).lastPathComponent) }
            guard byName.allSatisfy({ metadata(entries[$0]).trackNumber != nil }) else {
                return byName.map { entries[$0] }
            }
            return byName.enumerated()
                .sorted { a, b in
                    let ma = metadata(entries[a.element]), mb = metadata(entries[b.element])
                    return (ma.discNumber ?? 1, ma.trackNumber ?? 0, a.offset) < (mb.discNumber ?? 1, mb.trackNumber ?? 0, b.offset)
                }
                .map { entries[$0.element] }
        }
    }
}
