import CoreGraphics
import Foundation

/// Höhe der Übertragungsleiste unter der Titeltabelle. Die Leiste lässt sich am oberen Rand
/// ziehen; die App merkt sich dann die Höhe der Titelliste darin. Ohne gemerkte Höhe (Standard)
/// ist die Liste so hoch wie ihr Inhalt, höchstens `standard` – wie vor dem Ziehen.
enum TransferPanelHeight {
    /// Höchste Höhe der Liste im Standard.
    static let standard: CGFloat = 190
    /// Kleinste Höhe der Liste: der laufende Titel bleibt mit Fortschrittsbalken ganz sichtbar.
    static let minimum: CGFloat = 64
    /// Anteil am Bereich aus Disc-Kopf, Tabelle und Leiste, den die Leiste höchstens einnimmt.
    static let maximumShare: CGFloat = 0.75
    /// So viel Platz bleibt für Disc-Kopf, Tabellenkopf und ein paar Titel immer frei.
    static let reservedForTable: CGFloat = 220

    /// Größte Höhe der Liste. `available`: Höhe des ganzen Bereichs; `chrome`: Höhe der Leiste
    /// ohne die Liste (Kante und Kopfzeile).
    static func maximum(available: CGFloat, chrome: CGFloat) -> CGFloat {
        let panel = min(available * maximumShare, available - reservedForTable)
        return max(minimum, panel - chrome)
    }

    /// Höhe der Liste innerhalb von `minimum` und `maximum`.
    static func clamped(_ height: CGFloat, available: CGFloat, chrome: CGFloat) -> CGFloat {
        min(max(height, minimum), maximum(available: available, chrome: chrome))
    }

    /// Die gemerkte Höhe, `nil` für den Standard.
    static func stored(in defaults: UserDefaults = .standard) -> CGFloat? {
        let value = defaults.double(forKey: SettingsKey.transferPanelHeight)
        return value > 0 ? CGFloat(value) : nil
    }

    /// Merkt sich die Höhe; `nil` kehrt zum Standard zurück (Doppelklick auf die Kante).
    static func save(_ height: CGFloat?, to defaults: UserDefaults = .standard) {
        if let height, height > 0 {
            defaults.set(Double(height), forKey: SettingsKey.transferPanelHeight)
        } else {
            defaults.removeObject(forKey: SettingsKey.transferPanelHeight)
        }
    }
}
