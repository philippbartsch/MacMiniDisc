import AppKit
import Observation
import SwiftUI

/// Zeigt im Dock-Symbol den Fortschritt der Übertragung und als Kennzeichen die Anzahl der
/// Titel, die noch übertragen werden.
@MainActor
final class DockTileController {
    private let uploads: UploadQueue
    private let view = DockProgressView()
    /// Zuletzt gezeigter Fortschritt in Promille, damit das Dock nicht bei jeder kleinen
    /// Änderung neu zeichnet.
    private var shownPermille: Int?
    private var shownBadge: String?

    init(uploads: UploadQueue) {
        self.uploads = uploads
        observe()
    }

    private func observe() {
        withObservationTracking {
            update()
        } onChange: { [weak self] in
            Task { @MainActor in self?.observe() }
        }
    }

    private func update() {
        let tile = NSApp.dockTile
        let remaining = uploads.remainingCount
        let badge = uploads.isRunning && remaining > 0 ? "\(remaining)" : nil
        if badge != shownBadge {
            tile.badgeLabel = badge
            shownBadge = badge
        }

        let permille = uploads.isRunning ? Int(uploads.overallProgress * 1000) : nil
        guard permille != shownPermille else { return }
        shownPermille = permille
        if let permille {
            view.progress = Double(permille) / 1000
            if tile.contentView !== view { tile.contentView = view }
        } else {
            tile.contentView = nil
        }
        tile.display()
    }
}

/// App-Icon mit einem Fortschrittsbalken unten, wie der Finder beim Kopieren.
final class DockProgressView: NSView {
    var progress: Double = 0

    override func draw(_ dirtyRect: NSRect) {
        NSApp.applicationIconImage?.draw(in: bounds)

        let inset = bounds.width * 0.14
        let height = bounds.height * 0.11
        let track = NSRect(x: inset, y: bounds.height * 0.1, width: bounds.width - 2 * inset, height: height)
        let radius = height / 2

        let background = NSBezierPath(roundedRect: track, xRadius: radius, yRadius: radius)
        NSColor.black.withAlphaComponent(0.6).setFill()
        background.fill()

        let inner = track.insetBy(dx: height * 0.14, dy: height * 0.14)
        let width = max(inner.height, inner.width * min(max(progress, 0), 1))
        let fill = NSBezierPath(
            roundedRect: NSRect(x: inner.minX, y: inner.minY, width: width, height: inner.height),
            xRadius: inner.height / 2, yRadius: inner.height / 2
        )
        // In Retro das Orange von „Übertragen“. Hier gibt es keine SwiftUI-Umgebung, deshalb die
        // gespeicherte Einstellung.
        let isRetro = AppAppearance.current().usesRetroTheme
        (isRetro ? NSColor(Theme.transferKey.top.color) : .controlAccentColor).setFill()
        fill.fill()

        NSColor.white.withAlphaComponent(0.85).setStroke()
        background.lineWidth = max(1, height * 0.08)
        background.stroke()
    }
}
