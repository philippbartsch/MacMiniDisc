import NetMDKit
import SwiftUI

/// Was umbenannt werden soll, mit den bisherigen Titeln.
struct RenameRequest: Identifiable, Equatable {
    enum Target: Hashable {
        case disc
        case track(Int)
        /// Index in `Disc.layout.groups`.
        case group(Int)
        /// Ein Titel in der Warteschlange, vor der Übertragung.
        case queueItem(UUID)
    }

    let target: Target
    let title: String
    let fullWidthTitle: String

    var id: Target { target }

    var heading: String {
        switch target {
        case .disc: return String(localized: "Disc umbenennen")
        case .track(let index): return String(localized: "Titel \(index + 1) umbenennen")
        case .group: return String(localized: "Gruppe umbenennen")
        case .queueItem: return String(localized: "Titel vor der Übertragung umbenennen")
        }
    }
}

/// Dialog mit halb- und vollbreitem Titel. Zeigt, wie der Titel auf der Disc gespeichert wird,
/// und prüft, ob er noch ins Inhaltsverzeichnis passt.
struct RenameSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.undoManager) private var undoManager
    @Environment(\.dismiss) private var dismiss

    let request: RenameRequest
    @State private var title: String
    @State private var fullWidthTitle: String

    init(request: RenameRequest) {
        self.request = request
        _title = State(initialValue: request.title)
        _fullWidthTitle = State(initialValue: request.fullWidthTitle)
    }

    private var sanitizedTitle: String { TitleSanitizer.halfWidth(title) }
    private var sanitizedFullWidth: String { TitleSanitizer.fullWidth(fullWidthTitle) }
    private var fullWidthChanged: Bool { fullWidthTitle != request.fullWidthTitle }
    private var changed: Bool { title != request.title || fullWidthChanged }
    private var fits: Bool {
        model.titlesFit(request.target, title: sanitizedTitle, fullWidthTitle: fullWidthChanged ? sanitizedFullWidth : nil)
    }
    private var canSave: Bool {
        if case .queueItem(let id) = request.target {
            return model.uploads.items.first(where: { $0.id == id })?.canRename == true
        }
        return model.canEdit
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(request.heading)
                .font(.headline)

            PaperForm {
                Section {
                    PaperRows {
                        TextField("Titel", text: $title, prompt: Text("Ohne Titel"))
                            .onChange(of: title) { limit(&title, to: TitleLimits.maxHalfWidthLength) }
                        note(for: title, sanitized: sanitizedTitle, max: TitleLimits.maxHalfWidthLength)
                    }
                } header: {
                    Text("Titel")
                }

                Section {
                    PaperRows {
                        TextField("Vollbreiter Titel", text: $fullWidthTitle, prompt: Text("Kein vollbreiter Titel"))
                            .onChange(of: fullWidthTitle) { limit(&fullWidthTitle, to: TitleLimits.maxFullWidthLength) }
                        note(for: fullWidthTitle, sanitized: sanitizedFullWidth, max: TitleLimits.maxFullWidthLength)
                    }
                } header: {
                    Text("Vollbreiter Titel (Japanisch)")
                } footer: {
                    Text("Wird nur von Geräten angezeigt, die Kanji und Kana darstellen können.")
                        .foregroundStyle(.readableSecondary)
                }
            }
            .themedScrollBackground(.window)

            if !fits {
                Label("Auf der Disc ist für diese Titel kein Platz mehr.", systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.warningTint)
            }

            HStack {
                Spacer()
                Button("Abbrechen", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                    .untinted()
                Button("Umbenennen") { save() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(!changed || !fits || !canSave)
            }
        }
        .padding(20)
        .frame(width: 460)
        .themedBackground(.window)
    }

    @ViewBuilder
    private func note(for text: String, sanitized: String, max: Int) -> some View {
        HStack(alignment: .firstTextBaseline) {
            if !text.isEmpty && sanitized != text {
                Text("Wird gespeichert als „\(sanitized)“")
                    .help("MiniDiscs speichern nur ASCII und Kana. Andere Zeichen werden umgeschrieben.")
            }
            Spacer()
            Text("\(text.count)/\(max)")
                .monospacedDigit()
        }
        .font(.caption)
        .foregroundStyle(.readableSecondary)
    }

    private func limit(_ text: inout String, to max: Int) {
        if text.count > max { text = String(text.prefix(max)) }
    }

    private func save() {
        let fullWidth = fullWidthChanged ? fullWidthTitle : nil
        switch request.target {
        case .disc:
            model.renameDisc(title: title, fullWidthTitle: fullWidth, undoManager: undoManager)
        case .track(let index):
            model.renameTrack(index, title: title, fullWidthTitle: fullWidth, undoManager: undoManager)
        case .group(let index):
            model.renameGroup(index, title: title, fullWidthTitle: fullWidth, undoManager: undoManager)
        case .queueItem(let id):
            model.uploads.rename(id, title: title, fullWidthTitle: fullWidthTitle)
        }
        dismiss()
    }
}
