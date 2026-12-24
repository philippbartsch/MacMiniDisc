import AppKit
import SwiftUI

/// Ein Eintrag im Dropdown der Symbolleiste.
struct DropdownOption<Value: Hashable>: Identifiable {
    let value: Value
    let title: String
    /// Klein und rechtsbündig neben dem Titel, z. B. die Bitrate.
    var detail: String?
    /// Hilfetext, wenn die Maus auf dem Eintrag ruht.
    var help: String?

    var id: Value { value }
}

/// Auswahlknopf im technischen Look mit eigenem, eckigem Dropdown. Das Systemmenü von macOS 26
/// hat große, runde Ecken und lässt sich aus SwiftUI nicht umgestalten; deshalb zeichnet die
/// App die Liste in einem eigenen randlosen Fenster unter dem Knopf.
struct ToolbarDropdown<Value: Hashable, Label: View>: View {
    @Binding var selection: Value
    let options: [DropdownOption<Value>]
    @ViewBuilder var label: () -> Label
    @State private var dropdown = DropdownController()

    var body: some View {
        Button {
            if dropdown.isOpen { dropdown.close() } else { open() }
        } label: {
            label()
        }
        .buttonStyle(ToolbarButtonStyle(isActive: dropdown.isOpen))
        .background(DropdownAnchor(controller: dropdown))
        .accessibilityValue(options.first { $0.value == selection }?.title ?? "")
        .onDisappear { dropdown.close() }
    }

    private func open() {
        let rows = options.map { DropdownRow(title: $0.title, detail: $0.detail, help: $0.help) }
        let values = options.map(\.value)
        let binding = $selection
        dropdown.open(rows: rows, selected: values.firstIndex(of: selection)) { index in
            binding.wrappedValue = values[index]
        }
    }
}

/// Zeile des Dropdowns, ohne den Wert dahinter.
struct DropdownRow {
    let title: String
    let detail: String?
    let help: String?
}

/// Was die Liste im Dropdown zeigt; ändert sich beim Zeigen mit Maus oder Pfeiltasten.
@MainActor @Observable
final class DropdownState {
    var rows: [DropdownRow] = []
    var selected: Int?
    var highlighted: Int?
    @ObservationIgnored var choose: (Int) -> Void = { _ in }
}

/// Öffnet und schließt ein eckiges Fenster unter einem Knopf der Symbolleiste: die Auswahlliste
/// eines `ToolbarDropdown` oder beliebigen Inhalt wie die Details zum Player.
@MainActor @Observable
final class DropdownController {
    private(set) var isOpen = false
    @ObservationIgnored weak var anchor: NSView?
    @ObservationIgnored private var panel: DropdownPanel?
    @ObservationIgnored private var monitors: [Any] = []
    @ObservationIgnored private var observers: [NSObjectProtocol] = []
    @ObservationIgnored private let state = DropdownState()

    func open(rows: [DropdownRow], selected: Int?, onSelect: @escaping (Int) -> Void) {
        guard !isOpen else { return }
        state.rows = rows
        state.selected = selected
        state.highlighted = nil
        state.choose = { [weak self] index in
            onSelect(index)
            self?.close()
        }
        let state = state
        present { anchorWidth in DropdownList(state: state, minWidth: anchorWidth) }
    }

    /// Beliebiger Inhalt im eckigen Fenster, z. B. Details. Knöpfe darin bekommen den technischen Look.
    func open<Content: View>(@ViewBuilder content: () -> Content) {
        guard !isOpen else { return }
        state.rows = []
        let view = content()
            .buttonStyle(ToolbarButtonStyle())
            .modifier(DropdownSurface())
        present { _ in view }
    }

    func toggle<Content: View>(@ViewBuilder content: () -> Content) {
        if isOpen { close() } else { open(content: content) }
    }

    private func present<Content: View>(_ makeContent: (_ anchorWidth: CGFloat) -> Content) {
        guard let anchor, let window = anchor.window else { return }
        let anchorRect = window.convertToScreen(anchor.convert(anchor.bounds, to: nil))
        let host = NSHostingView(rootView: makeContent(anchorRect.width).themedRoot())
        let size = host.fittingSize
        var origin = NSPoint(x: anchorRect.minX, y: anchorRect.minY - 4 - size.height)
        // Nicht über den rechten Fensterrand hinaus; breite Inhalte rücken nach links.
        origin.x = min(origin.x, window.frame.maxX - 6 - size.width)
        if let screen = window.screen?.visibleFrame {
            origin.x = min(max(origin.x, screen.minX), screen.maxX - size.width)
            origin.y = max(origin.y, screen.minY)
        }

        let panel = DropdownPanel(contentRect: NSRect(origin: origin, size: size))
        panel.contentView = host
        panel.onKey = { [weak self] event in self?.handleKey(event) ?? false }
        window.addChildWindow(panel, ordered: .above)
        panel.makeKeyAndOrderFront(nil)
        panel.invalidateShadow()
        self.panel = panel
        isOpen = true
        installMonitors(panel: panel, window: window)
    }

    func close() {
        guard isOpen else { return }
        isOpen = false
        monitors.forEach(NSEvent.removeMonitor)
        monitors = []
        observers.forEach(NotificationCenter.default.removeObserver)
        observers = []
        if let panel {
            panel.parent?.removeChildWindow(panel)
            panel.orderOut(nil)
        }
        panel = nil
        anchor?.window?.makeKey()
    }

    /// Klick daneben, App-Wechsel oder ein anderes Fenster schließen die Liste. Ein Klick auf den
    /// eigenen Knopf schließt sie nur und öffnet sie nicht gleich wieder.
    private func installMonitors(panel: DropdownPanel, window: NSWindow) {
        let clicks: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown]
        if let local = NSEvent.addLocalMonitorForEvents(matching: clicks, handler: { [weak self] event in
            let swallow = MainActor.assumeIsolated { () -> Bool in
                guard let self, event.window !== self.panel else { return false }
                let onAnchor = self.anchor.map { anchor in
                    event.window === anchor.window
                        && anchor.convert(anchor.bounds, to: nil).contains(event.locationInWindow)
                } ?? false
                self.close()
                return onAnchor
            }
            return swallow ? nil : event
        }) {
            monitors.append(local)
        }
        if let global = NSEvent.addGlobalMonitorForEvents(matching: clicks, handler: { [weak self] _ in
            MainActor.assumeIsolated { self?.close() }
        }) {
            monitors.append(global)
        }
        let center = NotificationCenter.default
        observers.append(center.addObserver(forName: NSApplication.didResignActiveNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.close() }
        })
        observers.append(center.addObserver(forName: NSWindow.didResignKeyNotification, object: panel, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.close() }
        })
    }

    /// Pfeiltasten wählen, Return oder Leertaste übernimmt, Escape schließt.
    private func handleKey(_ event: NSEvent) -> Bool {
        if event.keyCode == 53 { // Escape
            close()
            return true
        }
        let count = state.rows.count
        guard count > 0 else { return false }
        switch event.keyCode {
        case 125: // Pfeil runter
            state.highlighted = state.highlighted.map { min($0 + 1, count - 1) } ?? state.selected ?? 0
        case 126: // Pfeil hoch
            state.highlighted = state.highlighted.map { max($0 - 1, 0) } ?? state.selected ?? count - 1
        case 36, 76, 49: // Return, Enter, Leertaste
            if let index = state.highlighted { state.choose(index) } else { close() }
        default:
            return false
        }
        return true
    }
}

/// Randloses Fenster für die Liste. Es wird zum Schlüsselfenster, damit es Tasten bekommt,
/// ohne die App zu aktivieren oder das Hauptfenster abzulösen.
final class DropdownPanel: NSPanel {
    var onKey: ((NSEvent) -> Bool)?

    init(contentRect: NSRect) {
        super.init(contentRect: contentRect, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        level = .popUpMenu
        isReleasedWhenClosed = false
        hidesOnDeactivate = true
        collectionBehavior = [.transient, .ignoresCycle]
        animationBehavior = .none
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown, onKey?(event) == true { return }
        super.sendEvent(event)
    }
}

/// Die Liste selbst: kleiner Radius, feiner Rahmen, Werte in fester Breite.
private struct DropdownList: View {
    let state: DropdownState
    let minWidth: CGFloat

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(state.rows.indices, id: \.self) { index in
                row(index)
            }
        }
        .padding(3)
        .frame(minWidth: minWidth, alignment: .leading)
        .fixedSize()
        .modifier(DropdownSurface())
    }

    private func row(_ index: Int) -> some View {
        let row = state.rows[index]
        let isHighlighted = state.highlighted == index
        let isSelected = state.selected == index
        return HStack(spacing: 7) {
            Image(systemName: "checkmark")
                .font(.system(size: 9, weight: .bold))
                .opacity(isSelected ? 1 : 0)
            Text(row.title)
                .font(.system(size: 12, weight: .semibold, design: .monospaced))
            Spacer(minLength: 18)
            if let detail = row.detail {
                Text(detail)
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(isHighlighted ? AnyShapeStyle(.white.opacity(0.85)) : AnyShapeStyle(.secondary))
            }
        }
        .foregroundStyle(isHighlighted ? AnyShapeStyle(.white) : AnyShapeStyle(.primary))
        .padding(.horizontal, 7)
        .frame(maxWidth: .infinity, minHeight: 24, alignment: .leading)
        .background(isHighlighted ? AnyShapeStyle(.themedAccent) : AnyShapeStyle(.clear), in: RoundedRectangle(cornerRadius: 2))
        .contentShape(Rectangle())
        .onHover { inside in
            if inside { state.highlighted = index } else if state.highlighted == index { state.highlighted = nil }
        }
        .onTapGesture { state.choose(index) }
        .help(row.help ?? "")
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction { state.choose(index) }
    }
}

/// Fläche des aufgeklappten Fensters: kleiner Radius, feiner Rahmen, keine Glaswirkung.
struct DropdownSurface: ViewModifier {
    @Environment(\.themeVariant) private var variant

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: ToolbarStyle.cornerRadius, style: .continuous)
        content
            .background(fill, in: shape)
            .overlay { shape.strokeBorder(ToolbarStyle.stroke(variant), lineWidth: 1) }
    }

    private var fill: AnyShapeStyle {
        switch variant {
        case .light: AnyShapeStyle(Color(white: 0.985))
        case .retro: AnyShapeStyle(SurfaceStyle(surface: .content))
        case .dark: AnyShapeStyle(Color(white: 0.17))
        }
    }
}

/// Unsichtbare Ansicht hinter dem Knopf, damit das Dropdown weiß, wo er auf dem Bildschirm liegt.
struct DropdownAnchor: NSViewRepresentable {
    let controller: DropdownController

    func makeNSView(context: Context) -> NSView {
        let view = PassThroughView()
        controller.anchor = view
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        controller.anchor = nsView
    }

    /// Lässt Klicks zum Knopf durch.
    private final class PassThroughView: NSView {
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }
}
