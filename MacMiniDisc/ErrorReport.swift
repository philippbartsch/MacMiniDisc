import AppKit
import Foundation
import NetMDKit
import OSLog

/// „Hilfe > Fehlerbericht kopieren“: App, Mac, Player, Disc, letzter Fehler und die letzten
/// Zeilen des App-Protokolls als Text für die Zwischenablage. Persönliches steht nur drin,
/// soweit es zur Disc gehört (Disc-Titel); Pfade und Dateinamen nicht.
enum ErrorReport {
    /// Ein Abschnitt des Berichts.
    struct Section: Equatable {
        var title: String
        var lines: [String]
    }

    static func compose(_ sections: [Section]) -> String {
        sections.map { section in
            ([section.title] + section.lines.map { "  " + $0 }).joined(separator: "\n")
        }.joined(separator: "\n\n") + "\n"
    }

    @MainActor
    static func make(model: AppModel, logLines: [String] = recentLogLines()) -> String {
        compose(sections(model: model) + [Section(title: "Letzte Protokollzeilen", lines: logLines.isEmpty ? ["(keine)"] : logLines)])
    }

    @MainActor
    static func copy(model: AppModel) {
        let text = make(model: model)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        appLog.info("Fehlerbericht kopiert (\(text.count, privacy: .public) Zeichen)")
    }

    @MainActor
    static func sections(model: AppModel) -> [Section] {
        let bundle = Bundle.main
        let version = bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"
        let build = bundle.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "?"
        #if DEBUG
        let configuration = "Debug"
        #else
        let configuration = "Release"
        #endif
        let system = ProcessInfo.processInfo.operatingSystemVersion
        let date = Date().formatted(.iso8601)

        var sections = [
            Section(title: "MacMiniDisc-Fehlerbericht", lines: [
                "Erstellt: \(date)",
                "App: \(version) (\(build), \(configuration))",
                "macOS: \(system.majorVersion).\(system.minorVersion).\(system.patchVersion)",
                "Mac: \(hardwareModel() ?? "?"), \(architecture)",
            ]),
        ]

        var deviceLines = model.devices.isEmpty ? ["Kein NetMD-Gerät angeschlossen"] : []
        for device in model.devices {
            var line = "\(device.displayName) (USB \(device.usbID)"
            if let location = device.locationID { line += String(format: ", Ort 0x%08x", location) }
            if let hubs = device.hubCount { line += ", \(hubs == 0 ? "direkt am Mac" : "\(hubs) Hub(s) dazwischen")" }
            line += ")"
            if device.id == model.selectedDeviceID { line += " – ausgewählt" }
            deviceLines.append(line)
        }
        deviceLines.append("Verbindung: \(describe(model.connection))")
        if let info = model.deviceInfo {
            deviceLines.append("NetMD-Level: \(info.netMDLevel.map(String.init) ?? "?"), Zustand: \(info.status.state.label)")
        }
        sections.append(Section(title: "Player", lines: deviceLines))

        var discLines = ["Inhalt: \(describe(model.content))"]
        if let disc = model.disc {
            discLines.append("Titel der Disc: „\(disc.title)“")
            discLines.append("\(disc.trackCount) Titel, \(disc.groups.filter { !$0.isUngrouped }.count) Gruppen")
            discLines.append("Belegt \(formatDuration(disc.usedSeconds)), frei \(formatDuration(disc.leftSeconds)) von \(formatDuration(disc.totalSeconds))")
            discLines.append("Beschreibbar: \(disc.writable ? "ja" : "nein"), schreibgeschützt: \(disc.writeProtected ? "ja" : "nein")")
            discLines.append("Inhaltsverzeichnis: \(model.pendingTOC.isPending ? "Änderungen noch nicht finalisiert" : "nichts zu finalisieren")")
            let formats = Dictionary(grouping: disc.tracks, by: { $0.encoding.name }).map { "\($0.value.count) × \($0.key)" }.sorted()
            if !formats.isEmpty { discLines.append("Formate: " + formats.joined(separator: ", ")) }
        }
        sections.append(Section(title: "Disc", lines: discLines))

        let uploads = model.uploads
        var queueLines = [
            "Läuft: \(uploads.isRunning ? "ja" : "nein")\(uploads.isCancelling ? " (wird abgebrochen)" : "")",
            "Modus für neue Titel: \(uploads.mode.label)",
            "Übertragung sofort starten: \(AppSettings.startUploadsImmediately ? "ja" : "nein")",
        ]
        let states = Dictionary(grouping: uploads.items, by: { stateName($0) }).map { "\($0.value.count) \($0.key)" }.sorted()
        queueLines.append("Einträge: " + (states.isEmpty ? "keine" : states.joined(separator: ", ")))
        for item in uploads.items {
            if case .failed(let message) = item.state { queueLines.append("Fehlgeschlagen (\(item.mode.label)): \(message)") }
        }
        sections.append(Section(title: "Warteschlange", lines: queueLines))

        if let problem = model.lastProblem {
            sections.append(Section(title: "Letzter Fehler", lines: [problem.title, problem.message]))
        }
        return sections
    }

    /// Die letzten Zeilen des App-Protokolls (Info und Fehler, keine Debug-Zeilen) aus diesem
    /// Programmlauf. Private Werte bleiben ausgeblendet.
    static func recentLogLines(limit: Int = 80, within interval: TimeInterval = 3600) -> [String] {
        do {
            let store = try OSLogStore(scope: .currentProcessIdentifier)
            let start = store.position(date: Date().addingTimeInterval(-interval))
            let predicate = NSPredicate(format: "subsystem BEGINSWITH %@", "MacMiniDisc")
            let formatter = DateFormatter()
            formatter.dateFormat = "HH:mm:ss.SSS"
            var lines: [String] = []
            for case let entry as OSLogEntryLog in try store.getEntries(at: start, matching: predicate) {
                let level = switch entry.level {
                case .error, .fault: "Fehler"
                case .notice: "Hinweis"
                default: "Info"
                }
                lines.append("\(formatter.string(from: entry.date)) \(level) [\(entry.category)] \(entry.composedMessage)")
            }
            return Array(lines.suffix(limit))
        } catch {
            return ["Protokoll nicht lesbar: \(error.localizedDescription)"]
        }
    }

    private static func describe(_ state: AppModel.ConnectionState) -> String {
        switch state {
        case .idle: "keine"
        case .connecting: "wird aufgebaut"
        case .connected: "verbunden"
        case .failed(let problem): "fehlgeschlagen – \(problem.title): \(problem.message)"
        }
    }

    private static func describe(_ state: AppModel.ContentState) -> String {
        switch state {
        case .unknown: "unbekannt"
        case .noDisc: "keine Disc"
        case .loading(let done, let total): "wird gelesen (\(done)/\(total))"
        case .loaded: "gelesen"
        case .failed(let problem): "Lesen fehlgeschlagen – \(problem.title): \(problem.message)"
        }
    }

    private static func stateName(_ item: UploadItem) -> String {
        switch item.state {
        case .waiting: item.isReleased ? "freigegeben" : "wartend"
        case .preparing, .transferring, .finishing: "in Arbeit"
        case .done: "übertragen"
        case .failed: "fehlgeschlagen"
        case .cancelled: "abgebrochen"
        }
    }

    private static func hardwareModel() -> String? {
        var size = 0
        guard sysctlbyname("hw.model", nil, &size, nil, 0) == 0, size > 0 else { return nil }
        var buffer = [UInt8](repeating: 0, count: size)
        guard sysctlbyname("hw.model", &buffer, &size, nil, 0) == 0 else { return nil }
        return String(decoding: buffer.prefix { $0 != 0 }, as: UTF8.self)
    }

    private static var architecture: String {
        #if arch(arm64)
        "Apple Silicon"
        #else
        "Intel"
        #endif
    }
}
