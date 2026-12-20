import Foundation
import NetMDKit
import Testing
@testable import MacMiniDisc

@Suite("Fehlerhilfe")
struct ErrorHelpTests {
    private func device(location: UInt32) -> NetMDUSBDevice {
        NetMDUSBDevice(registryID: 1, vendorID: 0x054c, productID: 0x00c6, model: nil,
                       usbProductName: "Net MD Walkman", locationID: location)
    }

    private func disc(writable: Bool = true, writeProtected: Bool = false) -> Disc {
        Disc(title: "Test Disc", fullWidthTitle: "", writable: writable, writeProtected: writeProtected,
             usedFrames: 0, totalFrames: 80 * 60 * 512, leftFrames: 80 * 60 * 512, trackCount: 0, groups: [])
    }

    @Test("Ein anderes Programm hat den Player: nennt es und bietet Neuverbinden an")
    func deviceBusy() {
        let problem = ErrorHelp.problem(for: NetMDError.deviceBusy("Google Chrome"))
        #expect(problem.kind == .deviceBusy)
        #expect(problem.message.contains("„Google Chrome“ hat den Player geöffnet"))
        #expect(problem.hints.contains { $0.contains("Web MiniDisc") })
        #expect(problem.offersReconnect)

        let unknown = ErrorHelp.problem(for: NetMDError.deviceBusy(nil))
        #expect(unknown.message.hasPrefix("Ein anderes Programm hat"))
    }

    @Test("Player antwortet nicht: USB neu einstecken, Hub-Hinweis", arguments: [
        NetMDError.replyTimeout, .emptyReply, .usb("0xe00002ed"),
    ])
    func notResponding(_ error: NetMDError) {
        let problem = ErrorHelp.problem(for: error)
        #expect(problem.kind == .notResponding)
        #expect(problem.title == "Der Player antwortet nicht")
        #expect(problem.hints.first?.contains("USB-Kabel") == true)
        #expect(problem.hints.contains { $0.contains("Hub") })
        #expect(problem.offersReconnect)
    }

    @Test("Hub-Hinweis wird genauer, wenn ein Hub dazwischen liegt")
    func hubHint() {
        let direct = ErrorHelp.problem(for: NetMDError.replyTimeout, device: device(location: 0x0010_0000))
        #expect(direct.hints.last?.hasPrefix("Hängt der Player an einem USB-Hub") == true)

        let behindHub = ErrorHelp.problem(for: NetMDError.deviceNotFound, device: device(location: 0x0013_0000))
        #expect(behindHub.kind == .deviceGone)
        #expect(behindHub.hints.last?.hasPrefix("Zwischen Mac und Player liegt ein USB-Hub") == true)
    }

    @Test("Schreibgeschützte und gepresste Discs")
    func notWritable() {
        let protected = ErrorHelp.notWritable(disc(writeProtected: true))
        #expect(protected.kind == .writeProtected)
        #expect(protected.hints.first?.contains("Schieber") == true)
        #expect(!protected.offersReconnect)

        let pressed = ErrorHelp.notWritable(disc(writable: false))
        #expect(pressed.kind == .notWritable)
        #expect(pressed.message.contains("gepresste"))
    }

    @Test("Disc voll: nennt was fehlt und schlägt LP2/LP4 vor")
    func discFull() {
        let problem = ErrorHelp.discFull("Auf der Disc fehlen 0:11 Minuten Platz.", titleCount: 3)
        #expect(problem.kind == .discFull)
        #expect(problem.message == "Die 3 Titel passen nicht mehr auf die Disc. Auf der Disc fehlen 0:11 Minuten Platz.")
        #expect(problem.hints.contains { $0.contains("LP2") })
        #expect(ErrorHelp.discFull("x", titleCount: 1).message.hasPrefix("Der Titel passt"))
    }

    @Test("Kontext steht vor der Meldung, Text enthält die Hinweise")
    func contextAndText() {
        let problem = ErrorHelp.problem(for: NetMDError.rejected("Titel schreiben"), context: "Die Übertragung wurde abgebrochen.")
        #expect(problem.kind == .rejected)
        #expect(problem.message.hasPrefix("Die Übertragung wurde abgebrochen. Vom Gerät abgelehnt"))
        #expect(problem.text.contains("\n\n• Drück am Player Stopp"))
        #expect(Problem.plain("Nur Text").text == "Nur Text")
    }

    @Test("Andere Fehler bleiben eine einfache Meldung")
    func otherErrors() {
        let problem = ErrorHelp.problem(for: CocoaError(.fileReadNoSuchFile))
        #expect(problem.kind == .other)
        #expect(problem.hints.isEmpty)
        #expect(ErrorHelp.problem(for: AudioPipelineErrorProxy.error).kind == .audioFile)
    }
}

import AudioPipeline
private enum AudioPipelineErrorProxy {
    static let error = AudioPipelineError.noAudioTrack
}

@MainActor
@Suite("Fehlerbericht")
struct ErrorReportTests {
    @Test("Abschnitte mit eingerückten Zeilen")
    func compose() {
        let text = ErrorReport.compose([
            .init(title: "A", lines: ["eins", "zwei"]),
            .init(title: "B", lines: ["drei"]),
        ])
        #expect(text == "A\n  eins\n  zwei\n\nB\n  drei\n")
    }

    @Test("Bericht nennt App, Player, Disc, Warteschlange und den letzten Fehler")
    func report() {
        let model = AppModel()
        model.problem = ErrorHelp.problem(for: NetMDError.replyTimeout)
        model.problem = nil
        let text = ErrorReport.make(model: model, logLines: ["12:00:00.000 Info [app] Testzeile"])
        #expect(text.hasPrefix("MacMiniDisc-Fehlerbericht\n"))
        #expect(text.contains("macOS: "))
        #expect(text.contains("Player\n  Kein NetMD-Gerät angeschlossen\n  Verbindung: keine"))
        #expect(text.contains("Disc\n  Inhalt: unbekannt"))
        #expect(text.contains("Übertragung sofort starten: "))
        #expect(text.contains("Letzter Fehler\n  Der Player antwortet nicht\n  Das Gerät antwortet nicht."))
        #expect(text.hasSuffix("Letzte Protokollzeilen\n  12:00:00.000 Info [app] Testzeile\n"))
    }

    @Test("Liest die eigenen Protokollzeilen zurück")
    func logLines() async throws {
        let marker = UUID().uuidString
        appLog.info("Fehlerbericht-Test \(marker, privacy: .public)")
        try await Task.sleep(for: .milliseconds(300))
        let lines = ErrorReport.recentLogLines(within: 60)
        #expect(lines.contains { $0.contains(marker) && $0.contains("Info [app]") })
    }
}
