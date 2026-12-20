import SwiftUI

/// Menü „Disc“: Wiedergabe, die ausgewählten Titel und die Disc selbst in einem Menü, je ein
/// Abschnitt mit Überschrift. Bis Version 0.2 waren das drei Menüs: „Wiedergabe“, „Titel“ und
/// „Disc“. Die Kürzel sind dieselben geblieben.
struct DiscMenuCommands: Commands {
    let model: AppModel
    /// Aktionen für die Auswahl in der Titeltabelle; ohne Tabelle im Fokus `nil`.
    @FocusedValue(\.trackCommands) private var tracks

    var body: some Commands {
        CommandMenu("Disc") {
            Section("Wiedergabe") {
                // Wie der Mini-Player: MiniDisc oder Audio-CD, je nach `playbackSource`.
                Button(model.sourceIsPlaying ? "Pause" : "Abspielen") {
                    model.transportToggle()
                }
                .disabled(!model.canControlSource)

                Button("Stopp") {
                    model.transport(.stop)
                }
                .keyboardShortcut(".")
                .disabled(!model.canControlSource)

                Button("Nächster Titel") {
                    model.transport(.next)
                }
                .keyboardShortcut(.rightArrow, modifiers: [.command, .option])
                .disabled(!model.canControlSource)

                Button("Vorheriger Titel") {
                    model.transport(.previous)
                }
                .keyboardShortcut(.leftArrow, modifiers: [.command, .option])
                .disabled(!model.canControlSource)
            }

            Section("Ausgewählte Titel") {
                Button("Auswahl abspielen") { tracks?.play?() }
                    .disabled(tracks?.play == nil)
                Button("Titel umbenennen") { tracks?.rename?() }
                    .disabled(tracks?.rename == nil)
                Button("Nach oben verschieben") { tracks?.moveUp?() }
                    .keyboardShortcut(.upArrow, modifiers: [.command, .option])
                    .disabled(tracks?.moveUp == nil)
                Button("Nach unten verschieben") { tracks?.moveDown?() }
                    .keyboardShortcut(.downArrow, modifiers: [.command, .option])
                    .disabled(tracks?.moveDown == nil)
                Button(groupLabel) { tracks?.createGroup?() }
                    .keyboardShortcut("g")
                    .disabled(tracks?.createGroup == nil)
                Button("Gruppe auflösen") { tracks?.dissolveGroup?() }
                    .keyboardShortcut("g", modifiers: [.command, .shift])
                    .disabled(tracks?.dissolveGroup == nil)
                Button(deleteLabel) { tracks?.delete?() }
                    .keyboardShortcut(.delete, modifiers: .command)
                    .disabled(tracks?.delete == nil)
            }

            Section("Disc") {
                Button("Neu einlesen") {
                    model.refresh()
                }
                .keyboardShortcut("r")
                .disabled(!model.isConnected)

                MainWindowButton {
                    model.requestDiscRename()
                } label: {
                    Text("Disc umbenennen …")
                }
                .keyboardShortcut("r", modifiers: [.command, .shift])
                .disabled(!model.canEdit)

                Button("Übertragen") {
                    model.startTransfer()
                }
                .keyboardShortcut(.return, modifiers: .command)
                .disabled(!model.canStartTransfer)

                Button("Übertragung abbrechen") {
                    model.uploads.cancel()
                }
                .keyboardShortcut(".", modifiers: [.command, .option])
                .disabled(!model.uploads.isRunning || model.uploads.isCancelling)

                Button("Finalisieren") {
                    model.finalize()
                }
                .keyboardShortcut("s")
                .disabled(!model.canFinalize)

                MainWindowButton {
                    model.requestWipeDisc()
                } label: {
                    Text("Disc löschen …")
                }
                .disabled(!model.canEdit || model.disc?.trackCount == 0)
            }
        }
    }

    private var groupLabel: String {
        switch tracks?.trackCount ?? 0 {
        case 0, 1: String(localized: "Gruppe aus Auswahl erstellen")
        case let count: String(localized: "Gruppe aus \(count) Titeln erstellen")
        }
    }

    private var deleteLabel: String {
        switch tracks?.trackCount ?? 0 {
        case 0, 1: String(localized: "Titel löschen …")
        case let count: String(localized: "\(count) Titel löschen …")
        }
    }
}

/// „Seitenleiste ein-/ausblenden“ im Menü „Fenster“. Ein eigenes Menü „Darstellung“ hätte nur diesen
/// einen Eintrag; das leere Menü blendet `AppDelegate.applicationWillUpdate` aus.
struct SidebarMenuCommands: Commands {
    let model: AppModel

    var body: some Commands {
        CommandGroup(after: .windowSize) {
            Divider()
            Button(model.isSidebarHidden ? "Seitenleiste einblenden" : "Seitenleiste ausblenden") {
                withAnimation {
                    model.isSidebarHidden.toggle()
                }
            }
            .keyboardShortcut("s", modifiers: [.command, .control])
        }
    }
}
