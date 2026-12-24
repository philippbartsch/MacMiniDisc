import AppKit
import SwiftUI

extension View {
    /// Tabelle oder Liste, deren Auswahl in Retro petrol ist (ohne Fokus graubeige) statt in der
    /// Akzentfarbe des Mac. In Hell und Dunkel zeichnet sie das System.
    func themedSelection() -> some View {
        modifier(ThemedSelection())
    }
}

private struct ThemedSelection: ViewModifier {
    @Environment(\.themeVariant) private var variant

    func body(content: Content) -> some View {
        content.background { RetroSelection(isActive: variant == .retro) }
    }
}

/// Färbt die Auswahl der `NSTableView`, die hinter `Table` und `List` steckt.
///
/// Die Auswahl zeichnet jede Zeile (`NSTableRowView`) selbst, in der Akzentfarbe der App; `.tint`
/// wirkt darauf nicht, und der Asset-Katalog unterscheidet Hell und Retro nicht. Unter dem Inhalt
/// jeder Zeile liegt deshalb eine Fläche, die die Auswahl des Systems verdeckt. Auswahl, Fokus,
/// Maus, Tastatur und die helle Schrift der ausgewählten Zeilen bleiben beim System.
private struct RetroSelection: NSViewRepresentable {
    let isActive: Bool

    func makeNSView(context: Context) -> RetroSelectionView { RetroSelectionView() }

    func updateNSView(_ view: RetroSelectionView, context: Context) {
        view.isActive = isActive
        view.refreshSoon()
    }

    static func dismantleNSView(_ view: RetroSelectionView, coordinator: ()) { view.isActive = false }
}

/// Unsichtbar hinter der Tabelle; sucht sie und hält die Flächen ihrer Zeilen aktuell.
final class RetroSelectionView: NSView {
    var isActive = false {
        didSet { if isActive != oldValue { restart() } }
    }

    private weak var table: NSTableView?
    private var isRefreshPending = false
    private var observers: [NSObjectProtocol] = []

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        restart()
    }

    private func restart() {
        observers.forEach(NotificationCenter.default.removeObserver)
        observers = []
        table?.enumerateAvailableRowViews { row, _ in RowSelectionFill.existing(in: row)?.removeFromSuperview() }
        table = nil
        guard isActive, let window else { return }
        // Nach jedem Ereignis im Fenster: Beim Scrollen oder Neuladen kommen Zeilen dazu, ohne dass
        // AppKit es eigens meldet.
        observe(NSWindow.didUpdateNotification, of: window)
        refreshSoon()
    }

    /// Im nächsten Durchlauf, denn die Tabelle entsteht erst nach dieser Ansicht.
    func refreshSoon() {
        guard isActive, !isRefreshPending else { return }
        isRefreshPending = true
        DispatchQueue.main.async { [weak self] in
            self?.isRefreshPending = false
            self?.refresh()
        }
    }

    private func observe(_ name: Notification.Name, of object: AnyObject) {
        observers.append(NotificationCenter.default.addObserver(forName: name, object: object, queue: nil) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        })
    }

    private func refresh() {
        guard isActive else { return }
        if table?.window == nil || table?.window !== window {
            guard let found = findTable() else { return }
            table = found
            for name in [NSTableView.selectionDidChangeNotification, NSTableView.selectionIsChangingNotification,
                         NSView.frameDidChangeNotification] {
                observe(name, of: found)
            }
            if let clip = found.enclosingScrollView?.contentView {
                clip.postsBoundsChangedNotifications = true
                observe(NSView.boundsDidChangeNotification, of: clip)
            }
        }
        table?.enumerateAvailableRowViews { row, _ in
            (RowSelectionFill.existing(in: row) ?? RowSelectionFill(in: row, owner: self)).refresh()
        }
    }

    /// Die Tabelle, hinter der diese Ansicht liegt: die nächste im Fenster an derselben Stelle.
    private func findTable() -> NSTableView? {
        let place = convert(bounds, to: nil)
        var ancestor = superview
        while let view = ancestor {
            if let table = Self.tables(in: view).first(where: { $0.convert($0.visibleRect, to: nil).intersects(place) }) {
                return table
            }
            ancestor = view.superview
        }
        return nil
    }

    private static func tables(in view: NSView) -> [NSTableView] {
        if let table = view as? NSTableView { return [table] }
        return view.subviews.flatMap(tables)
    }
}

/// Auswahl einer Zeile in Retro. Sie deckt die ganze Zeile mit Papier ab und zeichnet darauf die
/// Form nach, die das System nimmt.
final class RowSelectionFill: NSView {
    /// Maße der Auswahl in einer eingerückten Tabelle (`NSTableView.Style.inset`), nachgemessen.
    private static let inset: CGFloat = 10
    private static let cornerRadius: CGFloat = 8

    private let shape = CALayer()
    private weak var owner: RetroSelectionView?
    private var observations: [NSKeyValueObservation] = []

    static func existing(in row: NSTableRowView) -> RowSelectionFill? {
        row.subviews.lazy.compactMap { $0 as? RowSelectionFill }.first
    }

    init(in row: NSTableRowView, owner: RetroSelectionView) {
        self.owner = owner
        super.init(frame: row.bounds)
        autoresizingMask = [.width, .height]
        wantsLayer = true
        layer?.backgroundColor = Theme.Surface.content.swatch(in: .retro)?.cgColor
        shape.cornerCurve = .continuous
        layer?.addSublayer(shape)
        row.addSubview(self, positioned: .below, relativeTo: nil)
        observations = [
            row.observe(\.isSelected) { [weak self] _, _ in MainActor.assumeIsolated { self?.rowChanged() } },
            row.observe(\.isEmphasized) { [weak self] _, _ in MainActor.assumeIsolated { self?.rowChanged() } },
        ]
    }

    /// Die Zeile selbst sofort, damit kein Blau aufblitzt; danach alle, denn auch die Ecken der
    /// Nachbarzeilen hängen von ihr ab.
    private func rowChanged() {
        refresh()
        owner?.refreshSoon()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("nicht vorgesehen") }

    override var isFlipped: Bool { true }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func layout() {
        super.layout()
        refresh()
    }

    func refresh() {
        guard let row = superview as? NSTableRowView, let table = row.superview as? NSTableView else { return }
        isHidden = !row.isSelected
        guard row.isSelected else { return }
        let isInset = table.effectiveStyle == .inset
        let index = table.row(for: row)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        shape.frame = bounds.insetBy(dx: isInset ? Self.inset : 0, dy: 0)
        shape.backgroundColor = (row.isEmphasized ? Theme.accent : Theme.inactiveSelection).cgColor
        // Ausgewählte Zeilen untereinander bilden einen Block; rund sind nur seine äußeren Ecken.
        shape.cornerRadius = isInset ? Self.cornerRadius : 0
        var corners: CACornerMask = []
        if !table.isRowSelected(index - 1) { corners.formUnion([.layerMinXMinYCorner, .layerMaxXMinYCorner]) }
        if !table.isRowSelected(index + 1) { corners.formUnion([.layerMinXMaxYCorner, .layerMaxXMaxYCorner]) }
        shape.maskedCorners = corners
        CATransaction.commit()
    }
}
