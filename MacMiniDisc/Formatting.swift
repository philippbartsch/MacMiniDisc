import Foundation
import NetMDKit

/// Sekunden als „h:mm:ss“ oder „m:ss“.
func formatDuration(_ seconds: Double) -> String {
    let total = Int(seconds.rounded(.down))
    let hours = total / 3600
    let minutes = (total % 3600) / 60
    let secs = total % 60
    if hours > 0 {
        return String(format: "%d:%02d:%02d", hours, minutes, secs)
    }
    return String(format: "%d:%02d", minutes, secs)
}

/// Sekunden als „m:ss“ ohne Stunden, wie man Spielzeiten einer MiniDisc nennt: „80:00“,
/// in LP2 „160:00“. Für den Playlist-Composer.
func formatMinutes(_ seconds: Double) -> String {
    let total = Int(seconds.rounded(.down))
    return String(format: "%d:%02d", total / 60, total % 60)
}

/// Frames (512 pro Sekunde) als „m:ss“ ohne Stunden, siehe `formatMinutes(_:)`.
func formatMinutes(frames: Int) -> String {
    formatMinutes(Double(frames) / Double(framesPerSecond))
}

/// Frames (512 pro Sekunde) als „m:ss“ bzw. „h:mm:ss“.
func formatFrames(_ frames: Int) -> String {
    formatDuration(Double(frames) / Double(framesPerSecond))
}

func netMDLevelText(_ level: Int) -> String {
    switch level {
    case 0x20: return String(localized: "Level 1")
    case 0x50: return String(localized: "Level 2")
    case 0x70: return String(localized: "Level 3")
    default: return String(format: "0x%02x", level)
    }
}

extension DeviceState {
    var label: String {
        switch self {
        case .ready: return String(localized: "Bereit")
        // Eigene Schlüssel: „Wiedergabe“ und „Pause“ heißen auch Menü und Knopf, im Englischen
        // aber anders („Playing“/„Paused“ statt „Playback“/„Pause“).
        case .playing: return String(localized: "Gerätezustand: Wiedergabe", defaultValue: "Wiedergabe")
        case .paused: return String(localized: "Gerätezustand: Pause", defaultValue: "Pause")
        case .fastForward: return String(localized: "Vorspulen")
        case .rewind: return String(localized: "Zurückspulen")
        case .readingTOC: return String(localized: "Liest Inhaltsverzeichnis")
        case .writingTOC: return String(localized: "Schreibt Inhaltsverzeichnis")
        case .noDisc: return String(localized: "Keine Disc")
        case .discBlank: return String(localized: "Leere Disc")
        case .readyForTransfer: return String(localized: "Bereit für Übertragung")
        case .unknown: return String(localized: "Unbekannt")
        }
    }
}
