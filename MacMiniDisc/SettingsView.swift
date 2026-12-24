import AudioCD
import AudioPipeline
import SwiftUI

/// Schlüssel der Einstellungen in den UserDefaults.
enum SettingsKey {
    /// Aufnahmemodus für neue Titel (`RecordingMode`), auch in der Symbolleiste umschaltbar.
    static let recordingMode = "recordingMode"
    /// Woraus der Titelname entsteht (`TrackTitleTemplate`).
    static let titleTemplate = "titleTemplate"
    /// Vor dem Löschen von Titeln fragen. Vor dem Löschen der ganzen Disc fragt die App immer.
    static let confirmDeleteTracks = "confirmDeleteTracks"
    /// Mitteilung, wenn die Warteschlange fertig ist oder ein Fehler auftritt.
    static let notifications = "notifications"
    /// Neue Titel gleich übertragen statt auf „Übertragen“ zu warten.
    static let startUploadsImmediately = "startUploadsImmediately"
    /// Darstellung der App (`AppAppearance`): System, Hell, Retro oder Dunkel.
    static let appearance = "appearance"
    /// App-Symbol im Dock (`AppIconStyle`): dunkel, hell oder retro.
    static let appIcon = "appIcon"
    /// Zuletzt gewählter Reiter der Einstellungen (`SettingsTab`).
    static let settingsTab = "settingsTab"
    /// Lautstärke angleichen (`LoudnessMode`): aus, pro Titel oder pro Album.
    static let loudnessMode = "loudnessMode"
    /// Ziel-Lautheit in LUFS.
    static let loudnessTarget = "loudnessTarget"
    /// Höhe der Titelliste in der Übertragungsleiste unter der Tabelle (`TransferPanelHeight`).
    /// Fehlt der Wert, gilt die Standardhöhe.
    static let transferPanelHeight = "transferPanelHeight"
    /// Stil des Punktmatrix-Displays im Mini-Player (`MatrixDisplayStyle`), auch „Aus“.
    static let matrixDisplay = "matrixDisplay"
    /// Lautstärke der Audio-CD, wie der Regler im Mini-Player sie zeigt (0…1, Standard 1).
    static let cdVolume = "cdVolume"
    /// Audio-CD nach dem Einlesen auswerfen (Standard aus).
    static let cdEjectAfterImport = "cdEjectAfterImport"
    /// Namen und Cover einer Audio-CD bei MusicBrainz suchen (Standard an).
    static let cdLookUpMusicBrainz = "cdLookUpMusicBrainz"
    /// E-Mail-Adresse im User-Agent der Anfragen an MusicBrainz und das Cover Art Archive (Standard leer).
    static let musicBrainzContact = "musicBrainzContact"
    /// Aus dem Album einer Audio-CD den Disc-Titel (leere MiniDisc) oder eine Gruppe machen (Standard an).
    static let cdSetsDiscTitle = "cdSetsDiscTitle"
    /// Was in macOS „Beim Einlegen einer Musik-CD“ galt, bevor MacMiniDisc sich eingetragen hat
    /// (`CDAutoOpen`): `["value": …]`, leer, wenn nichts gesetzt war.
    static let cdAutoOpenPrevious = "cdAutoOpenPrevious"
    /// Die Kopie von MacMiniDisc, die MacMiniDisc dort eingetragen hat, als Pfad.
    static let cdAutoOpenApp = "cdAutoOpenApp"
}

extension TrackTitleTemplate {
    var label: String {
        switch self {
        case .artistTitle: return String(localized: "Interpret - Titel")
        case .title: return String(localized: "Nur Titel")
        case .fileName: return String(localized: "Dateiname")
        }
    }

    var example: String {
        switch self {
        case .artistTitle: return String(localized: "„Die Band - Das Lied“, ohne Interpret nur „Das Lied“")
        case .title: return String(localized: "„Das Lied“")
        case .fileName: return String(localized: "„01 Das Lied“ aus „01 Das Lied.mp3“")
        }
    }

    /// Die eingestellte Vorlage.
    static var current: TrackTitleTemplate {
        UserDefaults.standard.string(forKey: SettingsKey.titleTemplate).flatMap(TrackTitleTemplate.init) ?? .artistTitle
    }
}

enum AppSettings {
    static var startUploadsImmediately: Bool {
        UserDefaults.standard.bool(forKey: SettingsKey.startUploadsImmediately)
    }

    static var confirmDeleteTracks: Bool {
        UserDefaults.standard.object(forKey: SettingsKey.confirmDeleteTracks) as? Bool ?? true
    }

    static var cdEjectAfterImport: Bool {
        UserDefaults.standard.bool(forKey: SettingsKey.cdEjectAfterImport)
    }

    static var cdLookUpMusicBrainz: Bool {
        UserDefaults.standard.object(forKey: SettingsKey.cdLookUpMusicBrainz) as? Bool ?? true
    }

    static var cdSetsDiscTitle: Bool {
        UserDefaults.standard.object(forKey: SettingsKey.cdSetsDiscTitle) as? Bool ?? true
    }

    static var musicBrainzContact: String {
        UserDefaults.standard.string(forKey: SettingsKey.musicBrainzContact) ?? ""
    }
}

/// Reiter des Einstellungsfensters; der zuletzt gewählte bleibt gespeichert.
enum SettingsTab: String, CaseIterable {
    case general
    case appearance
    case transfer
    case loudness
    case audioCD
}

/// Das Einstellungsfenster (⌘,), aufgeteilt in Reiter wie bei macOS üblich. Jeder Reiter ist so
/// hoch wie sein Inhalt; das Fenster passt sich beim Umschalten an.
struct SettingsView: View {
    @AppStorage(SettingsKey.settingsTab) private var tab: SettingsTab = .general

    var body: some View {
        TabView(selection: $tab) {
            Tab("Allgemein", systemImage: "gearshape", value: .general) {
                GeneralSettings()
            }
            Tab("Darstellung", systemImage: "paintpalette", value: .appearance) {
                AppearanceSettings()
            }
            Tab("Übertragen", systemImage: "opticaldisc", value: .transfer) {
                TransferSettings()
            }
            Tab("Lautstärke", systemImage: "speaker.wave.2", value: .loudness) {
                LoudnessSettings()
            }
            Tab("Audio-CD", systemImage: "opticaldiscdrive", value: .audioCD) {
                AudioCDSettings()
            }
        }
    }
}

/// Gemeinsamer Rahmen der Reiter: gruppiertes Formular, feste Breite, Höhe nach Inhalt.
private struct SettingsPane<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        PaperForm {
            content
        }
        .themedScrollBackground(.window)
        .scrollDisabled(true)
        .frame(width: 480)
        .fixedSize(horizontal: false, vertical: true)
        // Wie im Hauptfenster enden die Reiter oben in Retro mit den Farbstreifen. Sie liegen im
        // Abstand über dem ersten Abschnitt, die Höhe des Reiters bleibt gleich.
        .overlay(alignment: .top) {
            RetroOnly { StripeBand() }
        }
        .themedToolbarBackground(retroOnly: true)
    }
}

/// Erklärung unter einem Abschnitt.
private struct SettingsFooter: View {
    let text: Text

    init(_ text: Text) { self.text = text }

    var body: some View {
        text
            .font(.footnote)
            .foregroundStyle(.readableSecondary)
    }
}

/// Reiter „Allgemein“: Sprache, Rückfragen, Mitteilungen.
struct GeneralSettings: View {
    @Environment(AppModel.self) private var model
    @AppStorage(SettingsKey.confirmDeleteTracks) private var confirmDeleteTracks = true
    @AppStorage(SettingsKey.notifications) private var notifications = true
    @State private var notificationsDenied = false
    @State private var language = AppLanguage.current()

    var body: some View {
        SettingsPane {
            Section {
                PaperRows {
                    Picker("Sprache", selection: $language) {
                        ForEach(AppLanguage.allCases) { language in
                            Text(verbatim: language.label).tag(language)
                        }
                    }
                    .pickerStyle(.segmented)
                    if language.resolvedLocalization() != AppLanguage.running {
                        HStack {
                            Text(model.uploads.isRunning
                                 ? "Die neue Sprache gilt nach einem Neustart. Neu starten geht nach der Übertragung."
                                 : "Die neue Sprache gilt nach einem Neustart.")
                            Spacer()
                            Button("Jetzt neu starten") {
                                AppDelegate.shared?.relaunch()
                            }
                            .untinted()
                            .disabled(model.uploads.isRunning)
                        }
                    }
                }
            } footer: {
                SettingsFooter(Text("„System“ folgt der Sprache von macOS, auch der Einstellung für einzelne Apps unter „Systemeinstellungen > Allgemein > Sprache & Region“."))
            }
            .onChange(of: language) {
                language.save()
            }

            Section {
                PaperRows {
                    Toggle("Vor dem Löschen von Titeln fragen", isOn: $confirmDeleteTracks)
                }
            } header: {
                Text("Rückfragen")
            } footer: {
                SettingsFooter(Text("Vor dem Löschen der ganzen Disc fragt MacMiniDisc immer."))
            }

            Section {
                PaperRows {
                    Toggle("Mitteilung, wenn die Übertragung fertig ist oder ein Fehler auftritt", isOn: $notifications)
                    if notifications && notificationsDenied {
                        HStack {
                            Text("Mitteilungen sind in den Systemeinstellungen für MacMiniDisc ausgeschaltet.")
                                .font(.callout)
                                .foregroundStyle(.readableSecondary)
                            Spacer()
                            Button("Systemeinstellungen …") {
                                if let url = URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension") {
                                    NSWorkspace.shared.open(url)
                                }
                            }
                            .untinted()
                        }
                    }
                }
            } header: {
                Text("Mitteilungen")
            } footer: {
                SettingsFooter(Text("Während der Übertragung zeigt das Dock-Symbol den Fortschritt und die Anzahl der Titel, die noch fehlen."))
            }
        }
        .task(id: notifications) {
            if notifications { await Notifier.shared.requestAuthorizationIfNeeded() }
            notificationsDenied = await Notifier.shared.authorizationStatus() == .denied
        }
    }
}

/// Reiter „Darstellung“: Hell, Dunkel oder System, das App-Symbol und das Display im Mini-Player.
struct AppearanceSettings: View {
    @AppStorage(SettingsKey.appearance) private var appearance: AppAppearance = .system
    @AppStorage(SettingsKey.appIcon) private var appIcon: AppIconStyle = .dark
    @AppStorage(SettingsKey.matrixDisplay) private var matrixDisplay: MatrixDisplayStyle = .automatic
    @Environment(\.colorScheme) private var colorScheme
    /// Beginn der Vorschau; ab da läuft ihre Zeit.
    @State private var previewStart = Date()

    var body: some View {
        SettingsPane {
            Section {
                PaperRows {
                    Picker("Darstellung", selection: $appearance) {
                        ForEach(AppAppearance.allCases) { appearance in
                            Text(appearance.label).tag(appearance)
                        }
                    }
                    .pickerStyle(.segmented)
                }
            } footer: {
                SettingsFooter(Text("„System“ folgt der Einstellung in den Systemeinstellungen. Gilt für alle Fenster von MacMiniDisc."))
            }
            .onChange(of: appearance) {
                appearance.apply()
            }

            Section {
                PaperRows {
                    LabeledContent("App-Symbol") {
                        HStack(spacing: 12) {
                            ForEach(AppIconStyle.allCases) { style in
                                iconChoice(style)
                            }
                        }
                    }
                }
            } footer: {
                SettingsFooter(Text("Gilt sofort für das Symbol im Dock. Im Finder und im Dock, wenn MacMiniDisc nicht läuft, zeigt macOS immer das dunkle Symbol."))
            }
            .onChange(of: appIcon) {
                appIcon.apply()
            }

            Section {
                PaperRows {
                    Picker("Display im Mini-Player", selection: $matrixDisplay) {
                        ForEach(MatrixDisplayStyle.allCases) { style in
                            Text(style.label).tag(style)
                        }
                    }
                    .untinted()
                    if let look = matrixDisplay.look(for: colorScheme) {
                        LabeledContent("Vorschau") {
                            MatrixDisplay(input: .preview, statusDate: previewStart, look: look, tickLimit: .infinity)
                                .frame(width: 180)
                        }
                    }
                }
            } footer: {
                SettingsFooter(Text(displayFooter))
            }
        }
    }

    private var displayFooter: String {
        let menu = String(localized: "Der Stil lässt sich auch per Rechtsklick im Mini-Player wechseln.")
        guard matrixDisplay != .off else { return matrixDisplay.detail + " " + menu }
        return matrixDisplay.detail + " "
            + String(localized: "Ein Klick aufs Display wechselt zwischen Zeit, Restzeit und Disc-Titel.") + " " + menu
    }

    /// Vorschau eines App-Symbols; ein Klick wählt es aus.
    private func iconChoice(_ style: AppIconStyle) -> some View {
        Button {
            appIcon = style
        } label: {
            VStack(spacing: 4) {
                if let image = style.iconImage {
                    Image(nsImage: image)
                        .resizable()
                        .interpolation(.high)
                        .frame(width: 72, height: 72)
                }
                Text(style.label)
                    .font(.caption)
                    .foregroundStyle(appIcon == style ? AnyShapeStyle(.primary) : AnyShapeStyle(.readableSecondary))
            }
            .padding(6)
            .background(
                RoundedRectangle(cornerRadius: 12)
                    .strokeBorder(appIcon == style ? AnyShapeStyle(.tint) : AnyShapeStyle(.clear), lineWidth: 2)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text("App-Symbol \(style.label)"))
        .accessibilityAddTraits(appIcon == style ? .isSelected : [])
    }
}

/// Reiter „Übertragen“: Aufnahmemodus, Start der Übertragung, Titelname und Audio-CDs.
struct TransferSettings: View {
    @Environment(AppModel.self) private var model
    @AppStorage(SettingsKey.startUploadsImmediately) private var startImmediately = false
    @AppStorage(SettingsKey.titleTemplate) private var titleTemplate: TrackTitleTemplate = .artistTitle

    var body: some View {
        @Bindable var uploads = model.uploads
        SettingsPane {
            Section {
                PaperRows {
                    Picker("Aufnahmemodus", selection: $uploads.mode) {
                        ForEach(RecordingMode.allCases) { mode in
                            Text(mode.label).tag(mode)
                        }
                    }
                    .pickerStyle(.segmented)
                    Text(uploads.mode.detail)
                        .font(.callout)
                        .foregroundStyle(.readableSecondary)
                    Toggle("Übertragung sofort starten", isOn: $startImmediately)
                }
            } header: {
                Text("Neue Titel")
            } footer: {
                SettingsFooter(Text(startImmediately
                     ? "Neue Titel gehen gleich auf die Disc, während einer Übertragung hinten dran. Ohne Player oder beschreibbare Disc warten sie in der Warteschlange. Der Modus gilt für Titel, die danach dazukommen; er lässt sich auch in der Symbolleiste umschalten."
                     : "Neue Titel warten in der Warteschlange, bis du „Übertragen“ wählst (⌘↩). LP-Titel werden dort schon kodiert. Der Modus gilt für Titel, die danach dazukommen; er lässt sich auch in der Symbolleiste umschalten."))
            }

            Section {
                PaperRows {
                    Picker("Titelname", selection: $titleTemplate) {
                        ForEach(TrackTitleTemplate.allCases, id: \.self) { template in
                            Text(template.label).tag(template)
                        }
                    }
                    .untinted()
                    Text("Beispiel: \(titleTemplate.example)")
                        .font(.callout)
                        .foregroundStyle(.readableSecondary)
                }
            } footer: {
                SettingsFooter(Text("Fehlt der Titel in der Datei, nimmt MacMiniDisc den Dateinamen. In der Warteschlange lässt sich der Name vor dem Übertragen noch ändern."))
            }

        }
    }
}

/// Reiter „Audio-CD“: MacMiniDisc beim Einlegen öffnen, Auswerfen nach dem Einlesen, Disc-Titel
/// bzw. Gruppe aus dem Album, Namen und Cover von MusicBrainz mit der Kontaktadresse. Ein eigener
/// Reiter, denn im Reiter „Übertragen“ wäre das Fenster zu hoch.
struct AudioCDSettings: View {
    @AppStorage(SettingsKey.cdEjectAfterImport) private var cdEjectAfterImport = false
    @AppStorage(SettingsKey.cdLookUpMusicBrainz) private var cdLookUpMusicBrainz = true
    @AppStorage(SettingsKey.cdSetsDiscTitle) private var cdSetsDiscTitle = true
    @AppStorage(SettingsKey.musicBrainzContact) private var musicBrainzContact = ""

    var body: some View {
        SettingsPane {
            Section {
                PaperRows {
                    CDAutoOpenRows()
                    Toggle("Nach dem Einlesen auswerfen", isOn: $cdEjectAfterImport)
                    Toggle("Disc-Titel bzw. Gruppe aus dem Album setzen", isOn: $cdSetsDiscTitle)
                }
            } header: {
                Text("Audio-CD")
            } footer: {
                SettingsFooter(Text("Eine eingelegte CD zeigt MacMiniDisc nur an; in die Warteschlange kommt sie erst mit „In die Warteschlange“ oder „Einlesen und übertragen“. Auf eine leere MiniDisc kommt „Interpret - Album“ als Disc-Titel, sonst stehen die Titel in einer Gruppe mit dem Albumnamen."))
            }

            Section {
                PaperRows {
                    Toggle("Namen und Cover suchen", isOn: $cdLookUpMusicBrainz)
                    TextField("E-Mail-Adresse", text: $musicBrainzContact, prompt: Text(verbatim: "name@example.org"))
                        .disabled(!cdLookUpMusicBrainz)
                    if cdLookUpMusicBrainz && !musicBrainzContact.contains("@") {
                        Label("Ohne E-Mail-Adresse kann MusicBrainz die Anfragen bremsen.", systemImage: "exclamationmark.triangle")
                            .font(.callout)
                            .foregroundStyle(.readableSecondary)
                    }
                }
            } header: {
                Text(verbatim: "MusicBrainz")
            } footer: {
                SettingsFooter(Text("Zuerst gilt der CD-Text auf der CD; die übrigen Namen und das Cover kommen aus der freien Datenbank MusicBrainz und ihrem Cover Art Archive. Gesendet werden nur eine Kennung der CD, die Längen der Titel und die E-Mail-Adresse, die MusicBrainz als Kontakt verlangt. Gefundenes merkt sich MacMiniDisc für das nächste Mal. Auf der CD-Seite lassen sich alle Namen ändern."))
            }
        }
    }
}

/// „Beim Einlegen einer Audio-CD MacMiniDisc öffnen“, darunter was macOS gerade beim Einlegen tut
/// bzw. was Ausschalten wiederherstellt. Die Einstellung selbst gehört zu macOS (Systemeinstellungen
/// > CDs & DVDs); `CDAutoOpen` ändert sie dort. Öffnet macOS eine andere Kopie von MacMiniDisc,
/// kommt eine Zeile mit „Diese Kopie nehmen“ dazu. Ohne eigenen Abschnitt: Der Reiter bliebe
/// sonst nicht kompakt.
private struct CDAutoOpenRows: View {
    private let autoOpen = CDAutoOpen.shared

    var body: some View {
        Toggle(isOn: Binding {
            autoOpen.isOn
        } set: { isOn in
            if isOn { autoOpen.enable() } else { autoOpen.disable() }
        }) {
            Text("Beim Einlegen einer Audio-CD MacMiniDisc öffnen")
            Text(subtitle)
        }
        .help("Ändert in macOS die Einstellung „Beim Einlegen einer Musik-CD“ unter Systemeinstellungen > CDs & DVDs. Ausschalten stellt wieder her, was vorher galt.")
        .onAppear { autoOpen.refresh() }
        if let other = autoOpen.otherCopy {
            HStack {
                Text("macOS öffnet eine andere Kopie: \(CDInsertAction.appName(other))")
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .foregroundStyle(.readableSecondary)
                    .help(other.path(percentEncoded: false))
                Spacer()
                Button("Diese Kopie nehmen") { autoOpen.enable() }
                    .untinted()
                    .help("Beim Einlegen diese Kopie von MacMiniDisc öffnen: \(autoOpen.app.path(percentEncoded: false))")
            }
            .font(.callout)
        }
    }

    /// Ausgeschaltet, was macOS jetzt tut; eingeschaltet, was Ausschalten wiederherstellt.
    private var subtitle: String {
        if autoOpen.isOn {
            return String(localized: "Ausschalten stellt „\(autoOpen.restoredAction.label)“ wieder her.")
        }
        return String(localized: "Jetzt in macOS: „\(autoOpen.action.label)“")
    }
}

/// Reiter „Lautstärke“: Lautstärke beim Übertragen angleichen und Ziel-Lautheit.
struct LoudnessSettings: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var uploads = model.uploads
        SettingsPane {
            Section {
                PaperRows {
                    Picker("Angleichen", selection: $uploads.loudnessMode) {
                        ForEach(LoudnessMode.allCases) { mode in
                            Text(mode.label).tag(mode)
                        }
                    }
                    .pickerStyle(.segmented)
                    Text(uploads.loudnessMode.detail)
                        .font(.callout)
                        .foregroundStyle(.readableSecondary)
                    LabeledContent("Ziel-Lautheit") {
                        HStack(spacing: 8) {
                            Slider(value: $uploads.loudnessTarget, in: LoudnessPlanner.targetRange, step: 1)
                                .frame(width: 170)
                                .labelsHidden()
                                .accessibilityLabel("Ziel-Lautheit")
                            Text("\(LoudnessLabel.number(uploads.loudnessTarget)) LUFS")
                                .monospacedDigit()
                                .frame(width: 80, alignment: .trailing)
                        }
                    }
                    .disabled(uploads.loudnessMode == .off)
                }
            } header: {
                Text("Lautstärke beim Übertragen")
            } footer: {
                SettingsFooter(Text("Gemessen wird die gefühlte Lautheit (EBU R128). Leiser machen geht immer; lauter nur bis −1 dBTP, ein Begrenzer fängt höchstens 4 dB Spitzen ab. Standard −16 LUFS. Die Dateien bleiben unverändert."))
            }
        }
    }
}

#Preview {
    SettingsView()
        .environment(AppModel())
}
