import Foundation
import NetMDKit
import Testing
@testable import MacMiniDisc

@Suite("Freie Zeit je Aufnahmemodus")
struct FreeTimeTests {
    /// Wie die Test Disc: 1:20:59 gesamt, 1:09:08 und ein Frame frei.
    private let disc = Disc(title: "Test Disc", fullWidthTitle: "", writable: true, writeProtected: false,
                            usedFrames: (11 * 60 + 43) * 512, totalFrames: (80 * 60 + 59) * 512,
                            leftFrames: (69 * 60 + 8) * 512 + 1, trackCount: 3, groups: [])

    @Test("SP einfach, LP2 doppelt, LP4 vierfach")
    func factors() {
        #expect(FreeTime.factor(.sp) == 1)
        #expect(FreeTime.factor(.lp2) == 2)
        #expect(FreeTime.factor(.lp4) == 4)
        #expect(FreeTime.frames(disc, in: .lp2) == 2 * disc.leftFrames)
    }

    @Test("Texte für die Test Disc")
    func texts() {
        #expect(FreeTime.text(disc, in: .sp) == "1:09:08 frei in SP")
        #expect(FreeTime.text(disc, in: .lp2) == "2:18:16 frei in LP2")
        #expect(FreeTime.text(disc, in: .lp4) == "4:36:32 frei in LP4")
        #expect(FreeTime.help(disc).hasPrefix("Frei: SP 1:09:08 · LP2 2:18:16 · LP4 4:36:32."))
    }

    @Test("Was als frei angezeigt wird, passt auch: die Prüfung der Warteschlange rechnet gleich")
    func matchesSpaceCheck() {
        for mode in RecordingMode.allCases {
            let shown = Double(FreeTime.frames(disc, in: mode) / 512)
            #expect(UploadSpace.check(disc: disc, durations: [shown], format: mode.wireformat) == .fits, "\(mode)")
            #expect(UploadSpace.check(disc: disc, durations: [shown + 2], format: mode.wireformat) != .fits, "\(mode)")
            // Auf mehrere Titel verteilt ebenso.
            let parts = [Double](repeating: (shown - 1) / 4, count: 4)
            #expect(UploadSpace.check(disc: disc, durations: parts, format: mode.wireformat) == .fits, "\(mode)")
        }
    }
}
