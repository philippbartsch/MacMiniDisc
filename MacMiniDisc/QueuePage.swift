import SwiftUI

/// Kurzfassung der Warteschlange für ihren Eintrag in der Seitenleiste.
struct QueueSummary: Equatable {
    /// Zahl im Abzeichen: offene Titel; 0 blendet das Abzeichen aus.
    let badge: Int
    /// Zeile unter „Warteschlange“.
    let detail: String
    /// Die wartenden Titel passen nicht auf die Disc.
    let isWarning: Bool

    /// - Parameters:
    ///   - state: was auf „Übertragen“ wartet.
    ///   - run: Fortschritt einer laufenden Übertragung, sonst `nil`.
    ///   - finished: übertragene Titel, die noch in der Liste stehen.
    ///   - hasDisc: ob eine Disc da ist, gegen die sich der Platz prüfen ließ.
    static func make(state: StartState, run: (done: Int, total: Int)?, finished: Int, hasDisc: Bool) -> QueueSummary {
        let waiting: Int
        let waitingDetail: String?
        var warning = false
        switch state {
        case .nothingWaiting:
            waiting = 0
            waitingDetail = nil
        case .ready(let count, let duration):
            waiting = count
            waitingDetail = hasDisc ? String(localized: "\(formatDuration(duration)) · passt") : formatDuration(duration)
        case .doesNotFit(let count, let duration, _):
            waiting = count
            waitingDetail = String(localized: "\(formatDuration(duration)) · passt nicht")
            warning = true
        }

        if let run {
            let remaining = max(run.total - run.done, 0)
            let current = min(run.done + 1, run.total)
            let detail = switch waiting {
            case 0: String(localized: "Übertrage \(current) von \(run.total)")
            case 1: String(localized: "Übertrage \(current) von \(run.total), 1 wartet")
            default: String(localized: "Übertrage \(current) von \(run.total), \(waiting) warten")
            }
            return QueueSummary(badge: remaining + waiting, detail: detail, isWarning: warning)
        }
        if let waitingDetail {
            return QueueSummary(badge: waiting, detail: waitingDetail, isWarning: warning)
        }
        let detail = finished > 0 ? String(localized: "\(finished) übertragen") : String(localized: "Leer")
        return QueueSummary(badge: 0, detail: detail, isWarning: false)
    }
}

extension AppModel {
    var queueSummary: QueueSummary {
        let finished = uploads.items.filter { if case .done = $0.state { return true } else { return false } }.count
        return QueueSummary.make(state: transferState, run: uploads.isRunning ? uploads.runCounts : nil,
                                 finished: finished, hasDisc: disc != nil)
    }
}

/// Die Warteschlange im Detailbereich, wenn sie in der Seitenleiste gewählt ist.
struct QueuePage: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Group {
            if model.uploads.items.isEmpty {
                ContentUnavailableView {
                    Label("Keine Titel in der Warteschlange", systemImage: "tray")
                } description: {
                    Text("Ziehe Audiodateien hierher oder wähle „Titel hinzufügen …“ (⌘O). Sie warten hier, bis du „Übertragen“ wählst.")
                }
            } else {
                UploadQueueView(isPage: true)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .modifier(QueueDropTarget())
    }
}

/// Ins Fenster gezogene Audiodateien, Ordner und Titel aus der Musik-App kommen in die
/// Warteschlange, auch ohne Player oder Disc. Während des Ziehens zeigt `DropHighlight`, was
/// beim Loslassen passiert.
struct QueueDropTarget: ViewModifier {
    @Environment(AppModel.self) private var model
    @State private var isTargeted = false

    func body(content: Content) -> some View {
        content
            .onDrop(of: AudioDrop.acceptedTypes, isTargeted: $isTargeted) { providers in
                model.addDrop(providers)
                return true
            }
            .overlay {
                if isTargeted {
                    DropHighlight(mode: model.uploads.mode,
                                  startsTransfer: AppSettings.startUploadsImmediately && model.canUpload)
                }
            }
    }
}
