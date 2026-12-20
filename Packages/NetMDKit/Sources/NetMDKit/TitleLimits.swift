// Platz für Titel im Inhaltsverzeichnis (TOC) einer MiniDisc. Port von getCellsForTitle und
// getRemainingCharactersForTitles aus netmd-commands.ts (netmd-js, GPL-2.0) sowie der
// Eingabegrenzen aus dem Umbenennen-Dialog von Web MiniDisc Pro.
//
// Titel liegen im TOC in Zellen zu je 7 Bytes, insgesamt höchstens 255 Zellen für halbbreite
// und ebenso viele für vollbreite Titel (https://www.minidisc.org/md_toc.html).

import Foundation

public enum TitleLimits {
    /// Höchstlänge eines halbbreiten Titels bei der Eingabe (Web MiniDisc Pro).
    public static let maxHalfWidthLength = 120
    /// Höchstlänge eines vollbreiten Titels bei der Eingabe (Web MiniDisc Pro).
    public static let maxFullWidthLength = 105
    /// Zellen im TOC je Titelart.
    public static let cellLimit = 255
    static let bytesPerCell = 7

    /// Entspricht `charsToCells`.
    static func cells(_ length: Int) -> Int {
        (length + bytesPerCell - 1) / bytesPerCell
    }

    /// Entspricht `getCellsForTitle`: Zellen, die die Titel eines Tracks belegen.
    static func cells(for track: DiscTrack) -> (halfWidth: Int, fullWidth: Int) {
        // Manche Geräte setzen „LP: “ vor den Titel von LP-Tracks, auch wenn er leer ist.
        let encodingCorrection = track.encoding == .sp ? 0 : 1
        return (
            max(encodingCorrection, cells(TitleSanitizer.halfWidthLength(track.title))),
            max(encodingCorrection, cells(track.fullWidthTitle.utf16.count * 2))
        )
    }

    /// Belegte Zellen, wie `getRemainingCharactersForTitles` sie zählt.
    static func usedCells(for disc: Disc, includeGroups: Bool = true) -> (halfWidth: Int, fullWidth: Int) {
        // Schlechtester Fall: Disc-Titel samt „0;“ und „//“.
        var fullWidthTitle = disc.fullWidthTitle + "0;//"
        var halfWidthTitle = disc.title + "0;//"
        if includeGroups {
            for group in disc.groups where group.title != nil {
                let indices = group.tracks.map(\.index)
                guard let first = indices.min(), let last = indices.max() else { continue }
                // Wie im Original: Bei einem einzelnen Track ergibt `count - 1 !== 0 && …` in
                // JavaScript den Text „false“, und ein fehlender vollbreiter Name den Text „null“.
                // Das überschätzt die Länge leicht und bleibt hier so, damit die Grenzen gleich sind.
                let range = "\(first + 1)\(group.tracks.count - 1 != 0 ? "-\(last + 1)" : "false")//"
                fullWidthTitle += (group.fullWidthTitle ?? "null") + range
                halfWidthTitle += (group.title ?? "null") + range
            }
        }

        var half = cells(TitleSanitizer.halfWidthLength(halfWidthTitle))
        var full = cells(fullWidthTitle.utf16.count * 2)
        for track in disc.tracks {
            let used = cells(for: track)
            half += used.halfWidth
            full += used.fullWidth
        }
        return (half, full)
    }

    /// Entspricht `getRemainingCharactersForTitles`: noch freie Zeichen (in Bytes) für Titel.
    public static func remainingCharacters(for disc: Disc, includeGroups: Bool = true) -> (halfWidth: Int, fullWidth: Int) {
        let used = usedCells(for: disc, includeGroups: includeGroups)
        return (
            max(cellLimit - used.halfWidth, 0) * bytesPerCell,
            max(cellLimit - used.fullWidth, 0) * bytesPerCell
        )
    }

    /// Passen alle Titel der Disc ins TOC?
    public static func fits(_ disc: Disc) -> Bool {
        let used = usedCells(for: disc)
        return used.halfWidth <= cellLimit && used.fullWidth <= cellLimit
    }
}
