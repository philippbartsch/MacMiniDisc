import AppKit
import SwiftUI
import Testing
@testable import MacMiniDisc

@MainActor
@Suite("Einstellungsfenster")
struct SettingsViewTests {
    /// Höhe, die ein Reiter mit seinem Inhalt braucht, in Punkt.
    private func height(of view: some View, usesRetro: Bool) -> CGFloat {
        let host = NSHostingView(rootView: view.environment(AppModel()).environment(\.usesRetroTheme, usesRetro))
        host.appearance = NSAppearance(named: .aqua)
        host.layoutSubtreeIfNeeded()
        return host.fittingSize.height
    }

    @Test("Jeder Reiter ist deutlich kürzer als das alte Fenster mit allem auf einer Seite (1251 pt), auch in Retro",
          arguments: [false, true])
    func compactTabs(usesRetro: Bool) {
        let heights = [
            "Allgemein": height(of: GeneralSettings(), usesRetro: usesRetro),
            "Darstellung": height(of: AppearanceSettings(), usesRetro: usesRetro),
            "Übertragen": height(of: TransferSettings(), usesRetro: usesRetro),
            "Lautstärke": height(of: LoudnessSettings(), usesRetro: usesRetro),
            "Audio-CD": height(of: AudioCDSettings(), usesRetro: usesRetro),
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
