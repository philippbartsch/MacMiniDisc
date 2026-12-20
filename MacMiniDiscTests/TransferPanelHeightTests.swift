import Foundation
import Testing
@testable import MacMiniDisc

@Suite("Höhe der Übertragungsleiste")
struct TransferPanelHeightTests {
    @Test("Höchstens drei Viertel des Bereichs, und Disc-Kopf und Tabelle behalten Platz")
    func maximum() {
        // Großes Fenster: 75 % von 1000 = 750, abzüglich Kopfzeile der Leiste.
        #expect(TransferPanelHeight.maximum(available: 1000, chrome: 40) == 710)
        // Kleines Fenster: 500 − 220 = 280 ist weniger als 75 % (375).
        #expect(TransferPanelHeight.maximum(available: 500, chrome: 40) == 240)
        // Winzig: nie unter die Mindesthöhe.
        #expect(TransferPanelHeight.maximum(available: 200, chrome: 40) == TransferPanelHeight.minimum)
    }

    @Test("Ziehen bleibt zwischen Mindest- und Höchsthöhe")
    func clamped() {
        #expect(TransferPanelHeight.clamped(10, available: 1000, chrome: 40) == TransferPanelHeight.minimum)
        #expect(TransferPanelHeight.clamped(300, available: 1000, chrome: 40) == 300)
        #expect(TransferPanelHeight.clamped(5000, available: 1000, chrome: 40) == 710)
    }

    @Test("Gemerkte Höhe speichern, laden und per Doppelklick zurücksetzen")
    func storeAndReset() throws {
        let defaults = try #require(UserDefaults(suiteName: "TransferPanelHeightTests"))
        defaults.removePersistentDomain(forName: "TransferPanelHeightTests")
        defer { defaults.removePersistentDomain(forName: "TransferPanelHeightTests") }

        #expect(TransferPanelHeight.stored(in: defaults) == nil)
        TransferPanelHeight.save(320, to: defaults)
        #expect(TransferPanelHeight.stored(in: defaults) == 320)
        #expect(defaults.double(forKey: SettingsKey.transferPanelHeight) == 320)
        TransferPanelHeight.save(nil, to: defaults)
        #expect(TransferPanelHeight.stored(in: defaults) == nil)
        #expect(defaults.object(forKey: SettingsKey.transferPanelHeight) == nil)
    }
}
