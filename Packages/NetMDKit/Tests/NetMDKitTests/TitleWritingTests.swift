import Foundation
import Testing
@testable import NetMDKit

@Suite("Titel bereinigen (utils.ts)")
struct TitleSanitizerTests {
    @Test func asciiStaysAsIs() {
        #expect(TitleSanitizer.halfWidth("Hello World 1-2; (Live) #3") == "Hello World 1-2; (Live) #3")
    }

    @Test func germanUmlautsAreSpelledOut() {
        #expect(TitleSanitizer.halfWidth("Grüße aus Köln") == "Gruesse aus Koeln")
    }

    @Test func accentsAndCyrillic() {
        #expect(TitleSanitizer.halfWidth("Café Señor") == "Cafe Senor")
        #expect(TitleSanitizer.halfWidth("Привет") == "Privet")
    }

    @Test func kanaBecomesHalfWidth() {
        #expect(TitleSanitizer.halfWidth("カタカナ") == "ｶﾀｶﾅ")
        #expect(TitleSanitizer.halfWidth("ガイド") == "ｶﾞｲﾄﾞ")
        #expect(TitleSanitizer.halfWidth("ひらがな") == "ﾋﾗｶﾞﾅ")
        // Kana mit getrenntem Dakuten (U+3099) wird zusammengefasst.
        #expect(TitleSanitizer.halfWidth("か\u{3099}") == "ｶﾞ")
        #expect(TitleSanitizer.halfWidth("は\u{309A}") == "ﾊﾟ")
    }

    @Test func lengthMismatchFallsBackToASCII() {
        // „Æ“ wird zu „AE“: zwei Bytes statt einem, also Rückfall auf ASCII für den ganzen Titel.
        #expect(TitleSanitizer.halfWidth("Æon ｶﾅ") == "AEon ")
        #expect(TitleSanitizer.halfWidth("Hi 🎵") == "Hi ")
        // „ヮ“ bleibt vollbreit; die Mehrbyte-Tabelle rechnet die zwei Bytes ein (wie netmd-js).
        #expect(TitleSanitizer.halfWidth("Aヮ") == "Aヮ")
    }

    @Test func fullWidth() {
        #expect(TitleSanitizer.fullWidth("Test 1") == "Ｔｅｓｔ\u{3000}１")
        #expect(TitleSanitizer.fullWidth("テスト") == "テスト")
        #expect(TitleSanitizer.fullWidth("ｶﾀｶﾅ") == "カタカナ")
    }

    @Test func halfWidthLengthCountsVoicedKanaTwice() {
        #expect(TitleSanitizer.halfWidthLength("ガイド") == 5)
        #expect(TitleSanitizer.halfWidthLength("Test") == 4)
    }

    @Test func encodeLikeJconv() {
        #expect(NetMDText.encodeSJIS("Aｱア") == [0x41, 0xb1, 0x83, 0x41])
        #expect(NetMDText.encodeSJIS("テスト") == [0x83, 0x65, 0x83, 0x58, 0x83, 0x67])
        // Unbekannte Zeichen werden zu „・“, je UTF-16-Einheit.
        #expect(NetMDText.encodeSJIS("🎵") == [0x81, 0x45, 0x81, 0x45])
    }

    @Test func sanitizedTitlesRoundTrip() {
        for title in ["Grüße aus Köln", "ガイド", "Café – Señor", "Mix 2024/12"] {
            let sanitized = TitleSanitizer.halfWidth(title)
            #expect(NetMDText.decodeSJIS(NetMDText.encodeSJIS(sanitized)) == sanitized)
            #expect(TitleSanitizer.halfWidth(sanitized) == sanitized, "nicht idempotent: \(title)")
        }
    }
}

@Suite("Disc-Titel mit Gruppen ersetzen")
struct RawDiscTitleTests {
    @Test func replacesTitleAndKeepsGroups() {
        #expect(rawDiscTitle(replacingTitleIn: "0;Alt//1-2;A//", with: "Neu", fullWidth: false) == "0;Neu//1-2;A//")
        #expect(rawDiscTitle(replacingTitleIn: "0;Alt//1-2;A//", with: "", fullWidth: false) == "1-2;A//")
    }

    @Test func addsTitleBeforeGroups() {
        #expect(rawDiscTitle(replacingTitleIn: "1-2;A//", with: "Neu", fullWidth: false) == "0;Neu//1-2;A//")
        #expect(rawDiscTitle(replacingTitleIn: "1-2;A//", with: "", fullWidth: false) == "1-2;A//")
    }

    @Test func plainTitle() {
        #expect(rawDiscTitle(replacingTitleIn: "Alt", with: "Neu", fullWidth: false) == "Neu")
        #expect(rawDiscTitle(replacingTitleIn: "", with: "Neu", fullWidth: false) == "Neu")
    }

    @Test func fullWidth() {
        #expect(rawDiscTitle(replacingTitleIn: "０；アルト／／１－２；Ａ／／", with: "ノイ", fullWidth: true) == "０；ノイ／／１－２；Ａ／／")
    }
}

@Suite("Platz im Inhaltsverzeichnis")
struct TitleLimitsTests {
    private func disc(title: String, trackTitles: [String], encoding: TrackEncoding = .sp) -> Disc {
        let tracks = trackTitles.enumerated().map {
            DiscTrack(index: $0.offset, title: $0.element, fullWidthTitle: "", duration: 512,
                      encoding: encoding, channels: .stereo, flags: .unprotected)
        }
        return Disc(title: title, fullWidthTitle: "", writable: true, writeProtected: false,
                    usedFrames: 0, totalFrames: 0, leftFrames: 0, trackCount: tracks.count,
                    groups: [DiscGroup(index: 0, title: nil, fullWidthTitle: nil, tracks: tracks)])
    }

    @Test func remainingCharactersLikeNetMDJS() {
        // Werte wie auf der Test Disc: „Test Disc“, Titel mit 17 und 53 Zeichen.
        let d = disc(title: "Test Disc", trackTitles: [
            "Unknown TitleTest", "Cars   Drive - https://archive.org/details/Cars_Drive",
        ])
        // Disc: „Test Disc0;//“ = 13 → 2 Zellen, Tracks 3 + 8 Zellen → 13 belegt.
        #expect(TitleLimits.remainingCharacters(for: d) == (halfWidth: (255 - 13) * 7, fullWidth: (255 - 2) * 7))
        #expect(TitleLimits.fits(d))
    }

    @Test func lpTracksNeedOneCellEvenWithoutTitle() {
        let d = disc(title: "", trackTitles: ["", ""], encoding: .lp2)
        #expect(TitleLimits.remainingCharacters(for: d).halfWidth == (255 - 1 - 2) * 7)
    }

    @Test func tooLongTitlesDoNotFit() {
        let d = disc(title: String(repeating: "x", count: 1790), trackTitles: [])
        #expect(!TitleLimits.fits(d))
        #expect(TitleLimits.remainingCharacters(for: d).halfWidth == 0)
    }
}

@Suite("Titel schreiben: Befehlsbytes wie netmd-js")
struct TitleWriteCommandTests {
    static let base = SimulatedDisc(
        rawTitle: "Test Disc",
        rawFullWidthTitle: "",
        tracks: [
            .init(title: "Intro", fullWidthTitle: "", length: DiscTime(hours: 0, minutes: 1, seconds: 0, frames: 0)),
            .init(title: "Song", fullWidthTitle: "", length: DiscTime(hours: 0, minutes: 2, seconds: 0, frames: 0)),
        ]
    )

    /// Befehle ab dem ersten Deskriptor-Wechsel vor dem Schreiben.
    private func tail(_ commands: [[UInt8]], count: Int) -> [String] {
        commands.suffix(count).map(hex)
    }

    @Test func setTrackTitle() async throws {
        let disc = WritableDisc(Self.base)
        try await disc.interface().setTrackTitle(1, "Neu")
        // '1807 022018%b %w 3000 0a00 5000 %w 0000 %w %*' mit wchar 2, Track 1, neu 3, alt 4 („Song“)
        #expect(disc.commands.map(hex) == [
            hex("1808 101802 01 00"),
            hex("1806 022018 02 0001 3000 0a00 ff00 00000000"),
            hex("1808 101802 00 00"),
            hex("1808 101802 03 00"),
            hex("1807 022018 02 0001 3000 0a00 5000 0003 0000 0004 4e6575"),
            hex("1808 101802 00 00"),
        ])
        #expect(disc.disc.tracks[1].title == "Neu")
    }

    @Test func setFullWidthTrackTitle() async throws {
        let disc = WritableDisc(Self.base)
        try await disc.interface().setTrackTitle(0, "テスト", fullWidth: true)
        #expect(tail(disc.commands, count: 3) == [
            hex("1808 101803 03 00"),
            hex("1807 022018 03 0000 3000 0a00 5000 0006 0000 0000 836583588367"),
            hex("1808 101803 00 00"),
        ])
        #expect(disc.disc.tracks[0].fullWidthTitle == "テスト")
    }

    @Test func setDiscTitle() async throws {
        let disc = WritableDisc(Self.base)
        try await disc.interface().setDiscTitle("Neu")
        // '1807 02201801 00%b 3000 0a00 5000 %w 0000 %w %*' mit wchar 0, neu 3, alt 9 („Test Disc“)
        #expect(tail(disc.commands, count: 6) == [
            hex("1808 101801 00 00"),
            hex("1808 101801 03 00"),
            hex("1807 02201801 0000 3000 0a00 5000 0003 0000 0009 4e6575"),
            hex("1808 101801 00 00"),
            hex("1808 101801 01 00"),
            hex("1808 101801 00 00"),
        ])
        #expect(disc.disc.rawTitle == "Neu")
    }

    @Test func setDiscTitleOnSharpUsesUTOCDescriptor() async throws {
        let disc = WritableDisc(Self.base)
        try await disc.interface(vendorID: 0x04dd).setDiscTitle("Neu")
        #expect(tail(disc.commands, count: 3) == [
            hex("1808 101802 03 00"),
            hex("1807 02201801 0000 3000 0a00 5000 0003 0000 0009 4e6575"),
            hex("1808 101802 00 00"),
        ])
    }

    @Test func sameTitleIsNotWritten() async throws {
        let disc = WritableDisc(Self.base)
        let interface = disc.interface()
        try await interface.setTrackTitle(0, "Intro")
        try await interface.setDiscTitle("Test Disc")
        #expect(disc.writeCommands.isEmpty)
    }

    @Test func titleIsSanitizedBeforeWriting() async throws {
        let disc = WritableDisc(Self.base)
        try await disc.interface().renameTrack(0, title: "Grüße")
        #expect(disc.writeCommands.map(hex) == [
            hex("1807 022018 02 0000 3000 0a00 5000 0007 0000 0005") + hex(Array("Gruesse".utf8)),
        ])
        #expect(disc.disc.tracks[0].title == "Gruesse")
    }
}

@Suite("Disc umbenennen mit Gruppen")
struct RenameDiscTests {
    static let grouped = SimulatedDisc(
        rawTitle: "0;Mein Mix//1-2;Seite A//",
        rawFullWidthTitle: "０；マイミックス／／１－２；サイドＡ／／",
        tracks: [
            .init(title: "Intro", fullWidthTitle: "", length: DiscTime(hours: 0, minutes: 1, seconds: 0, frames: 0)),
            .init(title: "Song", fullWidthTitle: "", length: DiscTime(hours: 0, minutes: 2, seconds: 0, frames: 0)),
        ]
    )

    @Test func keepsGroups() async throws {
        let disc = WritableDisc(Self.grouped)
        try await disc.interface().renameDisc("Neuer Mix", fullWidthTitle: "ノイ")
        #expect(disc.disc.rawTitle == "0;Neuer Mix//1-2;Seite A//")
        #expect(disc.disc.rawFullWidthTitle == "０；ノイ／／１－２；サイドＡ／／")
        let content = try await disc.interface().listContent()
        #expect(content.title == "Neuer Mix")
        #expect(content.fullWidthTitle == "ノイ")
        #expect(content.groups.map(\.title) == ["Seite A"])
    }

    @Test func doubleSlashIsDefused() async throws {
        let disc = WritableDisc(Self.grouped)
        try await disc.interface().renameDisc("A//B")
        #expect(disc.disc.rawTitle == "0;A /B//1-2;Seite A//")
    }

    @Test func fullWidthUnchangedWhenNil() async throws {
        let disc = WritableDisc(Self.grouped)
        try await disc.interface().renameDisc("X")
        #expect(disc.disc.rawFullWidthTitle == Self.grouped.rawFullWidthTitle)
        #expect(disc.writeCommands.count == 1)
    }
}

@Suite("Aufzeichnung Sony MZ-N707: Titel schreiben")
struct RecordedTitleWriteTests {
    /// Die Test Disc, wie sie vor dem Schreibtest am 11.12.2026 auf dem MZ-N707 lag.
    static let testDisc = SimulatedDisc(
        rawTitle: "Test Disc",
        rawFullWidthTitle: "",
        tracks: [
            .init(title: "Unknown TitleTest", fullWidthTitle: "", length: DiscTime(hours: 0, minutes: 3, seconds: 32, frames: 48)),
            .init(title: "Cars   Drive - https://archive.org/details/Cars_Drive", fullWidthTitle: "",
                  length: DiscTime(hours: 0, minutes: 3, seconds: 57, frames: 84)),
        ]
    )

    /// Diese Schreibbefehle hat der MZ-N707 alle mit „accepted“ beantwortet.
    static let recordedWrites = [
        "180702201802000030000a0050000010000000114d61634d696e69446973632054657374",
        "180702201802000030000a005000001100000010556e6b6e6f776e205469746c6554657374",
        "180702201803000130000a005000000600000000836583588367",
        "180702201803000130000a005000000000000006",
        "180702201801000130000a005000000e00000000836583588367836683428358834e",
        "180702201801000030000a005000000d00000009546573742044697363204d4d44",
        "180702201801000130000a00500000000000000e",
        "180702201801000030000a00500000090000000d546573742044697363",
    ]

    @Test func sameBytesAsOnTheDevice() async throws {
        let disc = WritableDisc(Self.testDisc)
        let interface = disc.interface()
        try await interface.renameTrack(0, title: "MacMiniDisc Test")
        try await interface.renameTrack(0, title: "Unknown TitleTest")
        try await interface.setTrackTitle(1, "テスト", fullWidth: true)
        try await interface.setTrackTitle(1, "", fullWidth: true)
        try await interface.renameDisc("Test Disc MMD", fullWidthTitle: "テストディスク")
        try await interface.renameDisc("Test Disc", fullWidthTitle: "")
        #expect(disc.writeCommands.map(hex) == Self.recordedWrites)
        #expect(disc.disc.rawTitle == "Test Disc")
        #expect(disc.disc.rawFullWidthTitle == "")
    }
}
