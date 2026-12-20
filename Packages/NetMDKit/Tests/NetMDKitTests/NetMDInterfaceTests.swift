import Testing
@testable import NetMDKit

@Suite("NetMDInterface mit simuliertem Gerät")
struct NetMDInterfaceTests {
    private func makeInterface(_ respond: @escaping MockTransport.Responder) -> (NetMDInterface, MockTransport) {
        let transport = MockTransport(respond: respond)
        let device = NetMDDevice(transport: transport, model: NetMDDeviceCatalog.model(vendorID: 0x054c, productID: 0x0086))
        return (NetMDInterface(device: device), transport)
    }

    @Test func trackCount() async throws {
        let (interface, transport) = makeInterface { cmd in
            if command(cmd, startsWith: "1806 02101001") {
                return accepted("1806 02101001 3000 1000 1000 00000000 0006 0010000200 0c")
            }
            return accepted("1808 10 1001 00 00") // Descriptor öffnen/schließen
        }
        #expect(try await interface.getTrackCount() == 12)

        let sent = await transport.sentCommands
        #expect(sent.count == 3)
        #expect(sent.allSatisfy { $0.first == NetMDStatus.control.rawValue })
        #expect(sent[0] == [0x00] + (try formatQuery("1808 10 1001 01 00")))
        #expect(sent[2] == [0x00] + (try formatQuery("1808 10 1001 00 00")))
    }

    @Test func discCapacity() async throws {
        let (interface, _) = makeInterface { cmd in
            if command(cmd, startsWith: "1806 02101000 3080") {
                // belegt 0:10:00.000, gesamt 1:14:59.000, frei 1:04:59.000
                return accepted(
                    "1806 02101000 3080 0300 1000 001d0000 001b 0003 0017 8000"
                        + " 0005 0000 10 00 00"
                        + " 0005 0001 14 59 00"
                        + " 0005 0001 04 59 00"
                )
            }
            return accepted("")
        }
        let capacity = try await interface.getDiscCapacity()
        #expect(capacity.used == DiscTime(hours: 0, minutes: 10, seconds: 0, frames: 0))
        #expect(capacity.total == DiscTime(hours: 1, minutes: 14, seconds: 59, frames: 0))
        #expect(capacity.left == DiscTime(hours: 1, minutes: 4, seconds: 59, frames: 0))
    }

    @Test func rejectedReplyThrows() async {
        let (interface, _) = makeInterface { _ in [0x0a, 0x18, 0x06] }
        await #expect(throws: NetMDError.self) {
            _ = try await interface.sendQuery([0x18, 0x06])
        }
    }

    @Test func notImplementedReplyThrows() async {
        let (interface, _) = makeInterface { _ in [0x08] }
        await #expect(throws: NetMDError.self) {
            _ = try await interface.sendQuery([0x18, 0x06])
        }
    }

    @Test func discFlags() async throws {
        let (interface, _) = makeInterface { cmd in
            if command(cmd, startsWith: "1806 01101000") {
                return accepted("1806 01101000 1000 0001000b 10")
            }
            return accepted("")
        }
        let flags = try await interface.getDiscFlags()
        #expect(flags.contains(.writable))
        #expect(!flags.contains(.writeProtected))
    }
}

/// Abfragen gegen echte Antworten eines Sony MZ-N707 (aufgezeichnet am 11.12.2026,
/// eingelegte Disc mit 2 Titeln, 80 Minuten). Nur lesende Befehle.
@Suite("Aufzeichnung Sony MZ-N707")
struct RecordedMZN707Tests {
    /// Befehl (ohne Status-Byte) → Antwort (ohne Status-Byte 0x09).
    static let replies: [(command: String, reply: String)] = [
        // getNetMDLevel
        ("1809 00 ff00 0000 0000",
         "1809 00 1000 0036 0000 0034 0002 0002 0002 1000 1800 000d 000b 0110 0103 0120 0300 0210 0000"
             + " 194e 6574 4d44 10ff 0000 0001 4e65 7420 4d44 2057 616c 6b6d 616e"),
        // getStatus
        ("1809 8001 0230 8800 0030 8804 00 ff00 0000 0000",
         "1809 8001 0230 8800 0030 8804 00 1000 0009 0000 0007 8804 0003 40ff 40"),
        // getPlaybackStatus2: Der MZ-N707 lässt das letzte %? des Formats weg.
        ("1809 8001 0330 8802 0030 8805 0030 8806 00 ff00 0000 0000",
         "1809 8001 0330 8802 0030 8805 0030 8806 00 1000 0008 0000 0006 8806 0002 c5ff"),
        // getPosition
        ("1809 8001 0430 8802 0030 8805 0030 0003 0030 0002 00 ff00 0000 0000",
         "1809 8001 0430 8802 0030 8805 0030 0003 0030 0002 00 1000 000d 0000 000b 0002 0007 0000 0000 0000 00"),
        // getDiscFlags
        ("1806 01101000 ff00 0001000b", "1806 01101000 1000 0001000b 10"),
        // getDiscCapacity
        ("1806 02101000 3080 0300 ff00 00000000",
         "1806 02101000 3080 0300 1000 001d0000 001b 8003 0017 8000 0005 0000 0730 47 0005 0001 2059 08 0005 0001 1321 34"),
        // getTrackCount
        ("1806 02101001 3000 1000 ff00 00000000", "1806 02101001 3000 1000 1000 00080000 0006 0010000200 02"),

        // Meilenstein 2, aufgezeichnet mit listContent. Disc-Titel „Test Disc“, ohne Gruppen,
        // ohne vollbreite Titel.
        // getRawDiscTitle halbbreit: „Test Disc“ in einem Stück
        ("1806 02201801 0000 3000 0a00 ff00 00000000",
         "1806 02201801 0000 3000 0a00 1000 000f0000 000d000a 0009 546573742044697363"),
        // getRawDiscTitle vollbreit: leer (Gesamtlänge 0)
        ("1806 02201801 0001 3000 0a00 ff00 00000000",
         "1806 02201801 0001 3000 0a00 1000 00060000 0004000a 0000"),
        // Track 1: SP Stereo, 0:03:32+48, ungeschützt, „Unknown TitleTest“, kein vollbreiter Titel
        ("1806 02201001 0000 3080 0700 ff00 00000000",
         "1806 02201001 0000 3080 0700 1000 000a0000 0008 8007 0004 0110 90 00"),
        ("1806 02201001 0000 3000 0100 ff00 00000000",
         "1806 02201001 0000 3000 0100 1000 000c0000 000a 0001 0006 0000 00 03 32 48"),
        ("1806 01201001 0000 ff00 00010008", "1806 01201001 0000 10 00 00010008 00"),
        ("1806 022018 02 0000 3000 0a00 ff00 00000000",
         "1806 022018 02 0000 3000 0a00 1000 00170000 0015000a 0011 556e6b6e6f776e205469746c6554657374"),
        ("1806 022018 03 0000 3000 0a00 ff00 00000000",
         "1806 022018 03 0000 3000 0a00 1000 00060000 0004000a 0000"),
        // Track 2: SP Stereo, 0:03:57+84, ungeschützt,
        // „Cars   Drive - https://archive.org/details/Cars_Drive“, kein vollbreiter Titel
        ("1806 02201001 0001 3080 0700 ff00 00000000",
         "1806 02201001 0001 3080 0700 1000 000a0000 0008 8007 0004 0110 90 00"),
        ("1806 02201001 0001 3000 0100 ff00 00000000",
         "1806 02201001 0001 3000 0100 1000 000c0000 000a 0001 0006 0000 00 03 57 84"),
        ("1806 01201001 0001 ff00 00010008", "1806 01201001 0001 10 00 00010008 00"),
        ("1806 022018 02 0001 3000 0a00 ff00 00000000",
         "1806 022018 02 0001 3000 0a00 1000 003b0000 0039000a 0035"
             + " 436172732020204472697665202d2068747470733a2f2f617263686976652e6f72672f64657461696c732f436172735f4472697665"),
        ("1806 022018 03 0001 3000 0a00 ff00 00000000",
         "1806 022018 03 0001 3000 0a00 1000 00060000 0004000a 0000"),
    ]

    private func makeInterface() -> NetMDInterface {
        let table: [[UInt8]: [UInt8]] = Dictionary(uniqueKeysWithValues: Self.replies.map {
            ((try? formatQuery($0.command)) ?? [], accepted($0.reply))
        })
        let transport = MockTransport { cmd in
            let body = Array(cmd.dropFirst())
            if body.starts(with: [0x18, 0x08]) { return [0x09] + body } // Descriptor öffnen/schließen
            return table[body] ?? [0x08] // unbekannt → „not implemented“
        }
        let device = NetMDDevice(transport: transport, model: NetMDDeviceCatalog.model(vendorID: 0x054c, productID: 0x0086))
        return NetMDInterface(device: device)
    }

    @Test func netMDLevel() async throws {
        #expect(try await makeInterface().getNetMDLevel() == 0x20)
    }

    @Test func deviceStatus() async throws {
        let status = try await makeInterface().getDeviceStatus()
        #expect(status.discPresent)
        #expect(status.state == .ready)
        #expect(status.track == 0)
        #expect(status.time?.minute == 0 && status.time?.second == 0)
    }

    @Test func discSummary() async throws {
        let disc = try await makeInterface().getDiscSummary()
        #expect(disc.trackCount == 2)
        #expect(disc.writable)
        #expect(!disc.writeProtected)
        #expect(Int(disc.usedSeconds) == 7 * 60 + 30)
        #expect(Int(disc.totalSeconds) == 80 * 60 + 59)
        #expect(Int(disc.leftSeconds) == 73 * 60 + 21)
    }

    @Test func listContent() async throws {
        let disc = try await makeInterface().listContent()
        #expect(disc.title == "Test Disc")
        #expect(disc.fullWidthTitle == "")
        #expect(disc.trackCount == 2)
        #expect(disc.writable && !disc.writeProtected)
        #expect(disc.usedFrames == DiscTime(hours: 0, minutes: 7, seconds: 30, frames: 47).totalFrames)
        #expect(disc.totalFrames == DiscTime(hours: 1, minutes: 20, seconds: 59, frames: 8).totalFrames)
        #expect(disc.leftFrames == DiscTime(hours: 1, minutes: 13, seconds: 21, frames: 34).totalFrames)

        #expect(!disc.hasGroups)
        #expect(disc.groups.count == 1)
        #expect(disc.groups[0].title == nil)

        let tracks = disc.tracks
        #expect(tracks.map(\.index) == [0, 1])
        #expect(tracks.map(\.title) == ["Unknown TitleTest", "Cars   Drive - https://archive.org/details/Cars_Drive"])
        #expect(tracks.map(\.fullWidthTitle) == ["", ""])
        #expect(tracks.map(\.duration) == [
            DiscTime(hours: 0, minutes: 3, seconds: 32, frames: 48).totalFrames,
            DiscTime(hours: 0, minutes: 3, seconds: 57, frames: 84).totalFrames,
        ])
        #expect(tracks.allSatisfy { $0.encoding == .sp && $0.channels == .stereo && !$0.flags.isProtected })
    }
}

@Suite("Gerätekatalog")
struct DeviceCatalogTests {
    @Test func knowsMZN707() {
        #expect(NetMDDeviceCatalog.model(vendorID: 0x054c, productID: 0x0086)?.name == "Sony MZ-N707")
    }

    @Test func rejectsUnknownDevice() {
        #expect(!NetMDDeviceCatalog.isNetMD(vendorID: 0x05ac, productID: 0x1234))
    }
}

@Suite("Belegtes Gerät")
struct DeviceBusyTests {
    @Test func parsesUserClientCreator() {
        #expect(UserClientOwner(creator: "pid 83232, MacMiniDisc") == UserClientOwner(creator: "pid 83232, MacMiniDisc"))
        let owner = UserClientOwner(creator: "pid 83232, Google Chrome Helper")
        #expect(owner?.pid == 83232)
        #expect(owner?.processName == "Google Chrome Helper")
        #expect(UserClientOwner(creator: "pid 7")?.processName == nil)
        #expect(UserClientOwner(creator: "kernel") == nil)
    }

    @Test func messageNamesTheOwner() {
        // Unabhängig von der Sprache: Der Name steht in der Meldung, ohne Namen nicht; der
        // Hinweis auf Web MiniDisc steht in beiden.
        let named = NetMDError.deviceBusy("Google Chrome Helper").errorDescription ?? ""
        let unnamed = NetMDError.deviceBusy(nil).errorDescription ?? ""
        #expect(named.contains("Google Chrome Helper"))
        #expect(!unnamed.isEmpty && !unnamed.contains("Google Chrome Helper"))
        #expect(named.contains("Web MiniDisc") && unnamed.contains("Web MiniDisc"))
    }
}
