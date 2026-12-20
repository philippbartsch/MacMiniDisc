import AppKit
import SwiftUI
import Testing
@testable import MacMiniDisc

@MainActor
@Suite("Einstellungsfenster")
struct SettingsViewTests {
    /// Höhe, die ein Reiter mit seinem Inhalt braucht, in Punkt.
    private func height(of view: some View) -> CGFloat {
        let host = NSHostingView(rootView: view.environment(AppModel()))
        host.layoutSubtreeIfNeeded()
        return host.fittingSize.height
    }

    @Test("Jeder Reiter ist deutlich kürzer als das alte Fenster mit allem auf einer Seite (1251 pt)")
    func compactTabs() {
        let heights = [
            "Allgemein": height(of: GeneralSettings()),
            "Darstellung": height(of: AppearanceSettings()),
            "Übertragen": height(of: TransferSettings()),
            "Lautstärke": height(of: LoudnessSettings()),
            "Audio-CD": height(of: AudioCDSettings()),
        ]
        for (tab, height) in heights {
            #expect(height > 100, "\(tab): \(height) pt")
            // mit der Leiste der Reiter (etwa 90 pt) höchstens rund die Hälfte des alten Fensters
            #expect(height <= 520, "\(tab): \(height) pt")
        }
    }

    @Test("Der gespeicherte Reiter wird erkannt, sonst gilt „Allgemein“")
    func storedTab() {
        #expect(SettingsTab(rawValue: "transfer") == .transfer)
        #expect(SettingsTab(rawValue: "lila") == nil)
        #expect(SettingsTab.allCases == [.general, .appearance, .transfer, .loudness, .audioCD])
    }
}
