import AppKit
import SwiftUI

/// Das Über-Fenster: oben das App-Symbol mit Name, Version und Lizenzhinweis, darunter
/// die Credits als Tabelle mit Links.
///
/// Ein eigenes Fenster statt des Standardfensters von macOS: Dessen Credits-Feld ist nur wenige
/// Zeilen hoch und scrollt. Hier ist das Fenster breiter und so hoch wie sein Inhalt, alles steht
/// ohne Scrollbalken da.
enum AboutPanel {
    struct Credit: Identifiable {
        let name: String
        let url: String
        let note: String

        var id: String { name }
    }

    static let credits = [
        Credit(name: "netmd-js", url: "https://github.com/cybercase/netmd-js",
               note: String(localized: "Stefano Brilli und Mitwirkende, GPL-2.0. Das NetMD-Protokoll ist ein Swift-Port davon.")),
        Credit(name: "Web MiniDisc Pro", url: "https://github.com/asivery/webminidisc",
               note: String(localized: "asivery und Mitwirkende, GPL-2.0. Funktionale Vorlage.")),
        Credit(name: "linux-minidisc", url: "https://github.com/linux-minidisc/linux-minidisc",
               note: String(localized: "Grundlage von netmd-js.")),
        Credit(name: "atracdenc", url: "https://github.com/dcherednik/atracdenc",
               note: String(localized: "Daniil Cherednik und Mitwirkende, LGPL-2.1. ATRAC3-Encoder für LP2 und LP4, mit KISS FFT (BSD-3-Clause) und Tabellen aus FFmpeg (LGPL-2.1).")),
    ]

    static let license = String(localized: "MacMiniDisc ist freie Software unter der GNU General Public License, Version 2. Es gibt KEINERLEI GARANTIE. Der Quelltext von atracdenc liegt dem Projekt bei.")

    /// Breite des Fensterinhalts; die Höhe ergibt sich aus dem Inhalt.
    static let width: CGFloat = 520

    @MainActor private static var window: NSWindow?

    @MainActor
    static func show() {
        // Wie das Standardfenster: beim ersten Öffnen mittig, danach dort, wo es zuletzt stand.
        let window = self.window ?? {
            let window = makeWindow()
            window.center()
            return window
        }()
        self.window = window
        window.makeKeyAndOrderFront(nil)
        NSApp.activate()
    }

    @MainActor
    private static func makeWindow() -> NSWindow {
        let controller = NSHostingController(rootView: AboutView().themedRoot())
        controller.sizingOptions = .preferredContentSize
        let window = NSWindow(contentViewController: controller)
        // Wie das Standardfenster: Titelleiste ohne Titel, nur Schließen ist aktiv.
        window.styleMask = [.titled, .closable, .fullSizeContentView]
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.title = String(localized: "Über MacMiniDisc")
        window.isMovableByWindowBackground = true
        window.isReleasedWhenClosed = false
        return window
    }

    /// „Version 0.1.0 (20261213.122233)“ wie im Standardfenster: Version und Build-Nummer.
    static func versionText(bundle: Bundle = .main) -> String {
        let version = bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "–"
        let build = bundle.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "–"
        return String(localized: "Version \(version) (\(build))")
    }
}

private struct AboutView: View {
    /// Hell, Retro oder Dunkel, je nach Darstellung der App; das Symbol wechselt mit.
    @Environment(\.themeVariant) private var variant

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            header
            StripeDivider()
            credits
        }
        .padding(.horizontal, 24)
        .padding(.top, 4)
        .padding(.bottom, 22)
        .frame(width: AboutPanel.width, alignment: .leading)
        .themedBackground(.window)
    }

    private var header: some View {
        HStack(alignment: .center, spacing: 18) {
            Image(nsImage: icon)
                .resizable()
                .interpolation(.high)
                .frame(width: 88, height: 88)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(verbatim: "MacMiniDisc")
                    .font(.system(size: 20, weight: .bold))
                Text(AboutPanel.versionText())
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(.readableSecondary)
                    .textSelection(.enabled)
                Text(AboutPanel.license)
                    .font(.system(size: 11))
                    .foregroundStyle(.readableSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 6)
            }
        }
    }

    private var credits: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Dank an")
                .font(.system(size: 11, weight: .semibold))
            Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 16, verticalSpacing: 8) {
                ForEach(AboutPanel.credits) { credit in
                    GridRow {
                        Link(credit.name, destination: URL(string: credit.url)!)
                            .font(.system(size: 11, weight: .medium))
                            .themedLink()
                            .help(credit.url)
                        Text(credit.note)
                            .font(.system(size: 11))
                            .foregroundStyle(.readableSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
        }
    }

    /// Das Symbol passend zur Darstellung, unabhängig vom Symbol im Dock: in Hell Klarglas, in
    /// Retro das Retro-Symbol, in Dunkel Rauchglas aus dem Bundle.
    private var icon: NSImage {
        let image: NSImage? = switch variant {
        case .light: AppIconStyle.light.iconImage
        case .retro: AppIconStyle.retro.iconImage
        case .dark: nil
        }
        return image ?? NSWorkspace.shared.icon(forFile: Bundle.main.bundlePath)
    }
}
