import AppKit
import UniformTypeIdentifiers

/// Was beim Hineinziehen ankommt: Dateien und Ordner aus dem Finder, Titel aus der Musik-App
/// und Dateien, die andere Apps erst beim Ablegen schreiben (File Promises, z. B. aus Mail).
/// Gestreamte Titel kommen nur als Link an; die lassen sich nicht übertragen.
enum AudioDrop {
    static let acceptedTypes: [UTType] = [.fileURL, .audio, .url]

    /// Ordner für versprochene Dateien. Wird beim Start und beim Beenden geleert.
    static let folder = WorkFolders.drops

    static func removeReceivedFiles() {
        try? FileManager.default.removeItem(at: folder)
    }

    /// Liest die abgelegten Objekte: Datei-URLs direkt, versprochene Dateien als Kopie im
    /// eigenen Ordner (`into`; der Playlist-Composer nimmt einen, der beim Beenden bleibt).
    /// Liefert eine Meldung je Objekt, das keine Datei ist.
    static func receive(_ providers: [NSItemProvider], into target: URL = folder) async -> (urls: [URL], errors: [String]) {
        var urls: [URL] = []
        var errors: [String] = []
        for provider in providers {
            let types = provider.registeredTypeIdentifiers
            let name = provider.suggestedName.map { String(localized: "„\($0)“") } ?? String(localized: "Ein Objekt")
            appLog.info("Abgelegt: \(name, privacy: .public), Typen \(types.joined(separator: ", "), privacy: .public)")
            if provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier),
               let url = await loadURL(provider), url.isFileURL {
                urls.append(url)
            } else if let type = types.compactMap(UTType.init).first(where: { $0.conforms(to: .audio) }) {
                do {
                    urls.append(try await loadFile(provider, type: type, into: target))
                } catch {
                    appLog.error("Versprochene Datei: \(error.localizedDescription, privacy: .public)")
                    errors.append(String(localized: "\(name) ließ sich nicht übernehmen. Titel aus der Musik-App, die nur gestreamt werden oder kopiergeschützt sind, lassen sich nicht übertragen."))
                }
            } else if provider.hasItemConformingToTypeIdentifier(UTType.url.identifier), let url = await loadURL(provider) {
                let link = provider.suggestedName ?? url.absoluteString
                errors.append(String(localized: "„\(link)“ ist keine Datei auf diesem Mac, sondern ein Link, etwa auf einen gestreamten Titel. Übertragen lassen sich nur Audiodateien, die auf dem Mac liegen und nicht kopiergeschützt sind."))
            } else {
                errors.append(String(localized: "\(name) ist keine Audiodatei."))
            }
        }
        return (urls, errors)
    }

    private static func loadURL(_ provider: NSItemProvider) async -> URL? {
        await withCheckedContinuation { continuation in
            _ = provider.loadObject(ofClass: URL.self) { url, _ in
                continuation.resume(returning: url)
            }
        }
    }

    /// Lässt die Datei schreiben und kopiert sie in einen eigenen Ordner; die übergebene Datei
    /// gibt es nur während des Aufrufs.
    private static func loadFile(_ provider: NSItemProvider, type: UTType, into folder: URL) async throws -> URL {
        let target = folder.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let suggested = provider.suggestedName
        return try await withCheckedThrowingContinuation { continuation in
            _ = provider.loadFileRepresentation(for: type, openInPlace: false) { url, _, error in
                guard let url else {
                    continuation.resume(throwing: error ?? CocoaError(.fileReadUnknown))
                    return
                }
                do {
                    try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
                    var name = url.lastPathComponent
                    if let suggested, !suggested.isEmpty {
                        let ext = url.pathExtension.isEmpty ? (type.preferredFilenameExtension ?? "") : url.pathExtension
                        name = ext.isEmpty || suggested.hasSuffix("." + ext) ? suggested : suggested + "." + ext
                    }
                    let destination = target.appendingPathComponent(name.replacingOccurrences(of: "/", with: "-"))
                    try FileManager.default.copyItem(at: url, to: destination)
                    continuation.resume(returning: destination)
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }
}
