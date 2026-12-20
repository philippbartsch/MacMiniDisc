import NetMDKit
import SwiftUI

/// Wie die App gerade zum Player steht, kurz gefasst für Titelleiste, Statuspunkt und Popover.
enum PlayerLink: Equatable {
    /// Kein Player angeschlossen.
    case none
    case connecting
    /// Verbunden; `state` ist der Gerätestatus, z. B. „Bereit“ oder „Wiedergabe“.
    case ready(state: String)
    /// Verbunden, die App überträgt gerade Titel auf die Disc.
    case transferring
    /// Ein anderes Programm hat den Player geöffnet.
    case busy
    case failed

    var label: String {
        switch self {
        case .none: String(localized: "Kein MD-Gerät")
        case .connecting: String(localized: "Verbinde …")
        case .ready(let state): state
        case .transferring: String(localized: "Überträgt …")
        case .busy: String(localized: "Belegt")
        case .failed: String(localized: "Nicht verbunden")
        }
    }

    /// Farbe des Statuspunkts. Die Systemfarben sind in Hell und Dunkel gut zu erkennen.
    var color: Color {
        switch self {
        case .none: .gray
        case .connecting, .busy: .orange
        case .ready: .green
        case .transferring: .blue
        case .failed: .red
        }
    }
}

/// Titel oben links in der Symbolleiste: nur der Player, nie die Disc oder der App-Name. Den
/// Disc-Titel zeigen Seitenleiste und Kopf der Titelliste, den Zustand die Leuchtdiode dahinter.
enum ToolbarTitle {
    /// Name des Players; ohne Player „Kein MD-Gerät“.
    static func title(deviceName: String?) -> String {
        deviceName ?? String(localized: "Kein MD-Gerät")
    }

    /// „Sony MZ-N707 · Bereit“ für Hilfe und Bedienungshilfen; ohne Player „Kein MD-Gerät“.
    static func status(deviceName: String?, link: PlayerLink) -> String {
        guard let deviceName, link != .none else { return link.label }
        return "\(deviceName) · \(link.label)"
    }
}

extension AppModel {
    var playerLink: PlayerLink {
        guard selectedDevice != nil else { return .none }
        switch connection {
        case .idle: return .connecting
        case .connecting: return .connecting
        case .connected(let info): return uploads.isRunning ? .transferring : .ready(state: info.status.state.label)
        case .failed(let problem): return problem.kind == .deviceBusy ? .busy : .failed
        }
    }

    /// Name des gewählten Players; zwei gleiche bekommen eine Nummer wie im Auswahlmenü.
    var deviceTitleName: String? {
        selectedDevice.map { Self.menuName(of: $0, among: devices) }
    }

    var toolbarTitle: String {
        ToolbarTitle.title(deviceName: deviceTitleName)
    }

    var playerStatusText: String {
        ToolbarTitle.status(deviceName: deviceTitleName, link: playerLink)
    }

    /// Name für Auswahlmenüs; zwei gleiche Player bekommen eine Nummer.
    nonisolated static func menuName(of device: NetMDUSBDevice, among devices: [NetMDUSBDevice]) -> String {
        let twins = devices.filter { $0.displayName == device.displayName }
        guard twins.count > 1, let position = twins.firstIndex(of: device) else { return device.displayName }
        return "\(device.displayName) (\(position + 1))"
    }
}

/// Oben links in der Symbolleiste: der Name des Players (ohne Player „Kein MD-Gerät“), gleich dahinter
/// seine Statusanzeige, bei mehreren Playern die Auswahl und mit Audio-CD deren Statusanzeige.
/// Ersetzt den Fenstertitel.
struct DeviceTitle: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        HStack(spacing: 10) {
            Text(ToolbarDemo.isOn && model.selectedDevice == nil ? "Sony MZ-N707" : model.toolbarTitle)
                .font(.system(size: 15, weight: .bold))
                .lineLimit(1)
                .accessibilityAddTraits(.isHeader)
            PlayerStatusButton()
            if model.devices.count > 1 {
                PlayerPicker()
            }
            // Daneben die Audio-CD im Laufwerk des Mac, solange eine eingelegt ist.
            CDStatusButton()
        }
        // Etwas Luft zur Kante der Seitenleiste; ohne sie klebt der Name an der Trennlinie.
        .padding(.leading, 14)
        // Volle Breite für den Namen: Sonst kürzt macOS ihn, wenn er beim Wechsel länger wird.
        .fixedSize()
    }
}

/// Statusanzeige des Players hinter seinem Namen: Laufwerk-Symbol und eine Leuchtdiode in der Farbe
/// des Zustands, ohne Text. Den Zustand in Worten nennen Hilfe und Details; ein Klick zeigt die
/// Details in einem Popover darunter (halbtransparent, mit Pfeil zum Knopf).
struct PlayerStatusButton: View {
    @Environment(AppModel.self) private var model
    @State private var isShowingDetails = false

    var body: some View {
        let link = ToolbarDemo.isOn ? .ready(state: String(localized: "Bereit")) : model.playerLink
        Button {
            isShowingDetails.toggle()
        } label: {
            HStack(spacing: 7) {
                Image(systemName: "opticaldiscdrive")
                    .font(.system(size: 13))
                StatusLED(color: link.color, isLit: link != .none)
            }
        }
        .buttonStyle(ToolbarButtonStyle(isActive: isShowingDetails))
        .help(model.selectedDevice == nil ? "Kein Player angeschlossen" : "\(model.playerStatusText) – Details zum Player")
        .accessibilityLabel("Player")
        .accessibilityValue(link.label)
        .popover(isPresented: $isShowingDetails, arrowEdge: .bottom) {
            PlayerDetails()
                .environment(model)
        }
        #if DEBUG
        // Testhilfe für Bildschirmfotos: Details ohne Mausklick öffnen und schließen.
        .onReceive(DistributedNotificationCenter.default().publisher(for: Notification.Name("MacMiniDisc.debug.playerDetails"))) { _ in
            isShowingDetails.toggle()
        }
        #endif
    }
}

/// Leuchtdiode: leuchtend mit etwas Schein, aus als leerer Ring.
struct StatusLED: View {
    let color: Color
    let isLit: Bool

    var body: some View {
        Group {
            if isLit {
                Circle()
                    .fill(color)
                    .overlay { Circle().strokeBorder(.black.opacity(0.25), lineWidth: 0.5) }
                    .shadow(color: color.opacity(0.9), radius: 3)
            } else {
                Circle().strokeBorder(.secondary, lineWidth: 1)
            }
        }
        .frame(width: 7, height: 7)
        .accessibilityHidden(true)
    }
}

/// Auswahl, wenn mehr als ein Player angeschlossen ist.
struct PlayerPicker: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        ToolbarDropdown(
            selection: $model.selectedDeviceID,
            options: model.devices.map { device in
                DropdownOption(value: Optional(device.id), title: AppModel.menuName(of: device, among: model.devices))
            }
        ) {
            Label("Player wählen", systemImage: "arrow.triangle.swap")
                .labelStyle(.iconOnly)
        }
        .help("Es sind \(model.devices.count) Player angeschlossen. MacMiniDisc verwendet einen davon.")
    }
}

/// Details zum Player, die früher in der Seitenleiste standen, und was sonst hilft.
struct PlayerDetails: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let link = model.playerLink
        VStack(alignment: .leading, spacing: 12) {
            if let device = model.selectedDevice {
                HStack(spacing: 10) {
                    Image(systemName: "opticaldiscdrive")
                        .font(.title)
                        .foregroundStyle(.readableSecondary)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(device.displayName)
                            .font(.headline)
                        HStack(spacing: 6) {
                            Circle().fill(link.color).frame(width: 8, height: 8)
                            Text(link.label)
                                .foregroundStyle(.readableSecondary)
                        }
                    }
                }

                Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 5) {
                    if let level = model.deviceInfo?.netMDLevel {
                        row("NetMD", netMDLevelText(level))
                    }
                    row(String(localized: "USB-ID"), device.usbID)
                    if let name = device.usbProductName, name != device.displayName {
                        row(String(localized: "USB-Name"), name)
                    }
                    row(String(localized: "Anschluss"), connectionText(device))
                    if let disc = model.disc {
                        row(String(localized: "Disc"), discText(disc))
                    }
                }
                .font(.callout)

                if let hubs = device.hubCount, hubs > 0 {
                    Text(ErrorHelp.hubHint(device))
                        .font(.caption)
                        .foregroundStyle(.readableSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                if case .failed(let problem) = model.connection {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(problem.title).fontWeight(.semibold)
                        Text(problem.message)
                            .foregroundStyle(.readableSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .font(.callout)
                }

                HStack {
                    Button("Erneut verbinden") { model.reconnect() }
                        .disabled(link == .connecting)
                    Button("Neu einlesen") { model.refresh() }
                        .disabled(!model.isConnected || model.isRefreshing)
                        .help("Gerätestatus und Disc neu einlesen (⌘R)")
                }
            } else {
                Label("Kein NetMD-Player angeschlossen", systemImage: "cable.connector")
                    .font(.headline)
                Text("Schließe einen Player per USB an. MacMiniDisc verbindet sich dann von selbst.")
                    .foregroundStyle(.readableSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(16)
        .frame(width: 320, alignment: .leading)
    }

    private func row(_ label: String, _ value: String) -> some View {
        GridRow {
            Text(label).foregroundStyle(.readableSecondary)
            Text(value).textSelection(.enabled)
        }
    }

    private func connectionText(_ device: NetMDUSBDevice) -> String {
        switch device.hubCount {
        case nil: String(localized: "unbekannt")
        case 0: String(localized: "direkt am Mac")
        case 1: String(localized: "über einen USB-Hub")
        case let hubs?: String(localized: "über \(hubs) USB-Hubs")
        }
    }

    private func discText(_ disc: Disc) -> String {
        let title = disc.title.isEmpty ? String(localized: "Ohne Titel") : String(localized: "„\(disc.title)“")
        if disc.writeProtected { return String(localized: "\(title), schreibgeschützt") }
        if !disc.writable { return String(localized: "\(title), nicht beschreibbar") }
        return title
    }
}
