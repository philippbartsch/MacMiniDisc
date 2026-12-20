import Foundation
import NetMDKit

/// Rückfrage vor dem Löschen. Hält die Disc fest, wie sie beim Fragen aussah: Hat sie sich
/// bis zur Bestätigung geändert, löscht die App nichts.
struct DeleteRequest: Identifiable, Equatable {
    enum Kind: Equatable {
        case tracks(Set<Int>)
        case disc
    }

    let id = UUID()
    let kind: Kind
    let disc: Disc

    var title: String {
        switch kind {
        case .tracks(let tracks) where tracks.count == 1: return String(localized: "Titel \(tracks.first! + 1) löschen?")
        case .tracks(let tracks): return String(localized: "\(tracks.count) Titel löschen?")
        case .disc: return String(localized: "Ganze Disc löschen?")
        }
    }

    var message: String {
        let irreversible = String(localized: "Das lässt sich nicht rückgängig machen.")
        switch kind {
        case .tracks(let tracks):
            let names = disc.tracks
                .filter { tracks.contains($0.index) }
                .sorted { $0.index < $1.index }
                .map { track in
                    let name = track.title.isEmpty ? String(localized: "Ohne Titel") : track.title
                    return String(localized: "„\(name)“")
                }
            let first = names.prefix(4).joined(separator: ", ")
            let shown = names.count > 4 ? String(localized: "\(first) und \(names.count - 4) weitere") : first
            let deleted = names.count == 1
                ? String(localized: "\(shown) wird von der Disc gelöscht.")
                : String(localized: "\(shown) werden von der Disc gelöscht.")
            return deleted + " " + irreversible
        case .disc:
            let deleted = disc.title.isEmpty
                ? String(localized: "Alle \(disc.trackCount) Titel auf der Disc werden gelöscht, dazu der Disc-Titel und die Gruppen.")
                : String(localized: "Alle \(disc.trackCount) Titel auf „\(disc.title)“ werden gelöscht, dazu der Disc-Titel und die Gruppen.")
            return deleted + " " + irreversible
        }
    }

    var confirmLabel: String {
        if case .disc = kind { return String(localized: "Disc löschen") }
        return String(localized: "Löschen")
    }

    var activity: String {
        switch kind {
        case .tracks(let tracks) where tracks.count == 1: return String(localized: "Lösche Titel \(tracks.first! + 1) …")
        case .tracks(let tracks): return String(localized: "Lösche \(tracks.count) Titel …")
        case .disc: return String(localized: "Lösche die Disc …")
        }
    }
}

/// Zwischen Rückfrage und Löschen wurde die Disc gewechselt.
struct DiscChangedError: LocalizedError {
    var errorDescription: String? { String(localized: "Die Disc hat sich inzwischen geändert. Es wurde nichts gelöscht.") }
}
