import Foundation
import Testing
@testable import NetMDKit

@Suite("Disc-Titel ohne Gruppen")
struct DiscTitleFromRawTests {
    @Test func titleWithGroups() {
        #expect(discTitle(fromRaw: "0;Mein Mix//1-3;Seite A//", fullWidth: false) == "Mein Mix")
    }

    @Test func onlyGroups() {
        #expect(discTitle(fromRaw: "1-3;Seite A//", fullWidth: false) == "")
    }

    @Test func plainTitle() {
        #expect(discTitle(fromRaw: "Mein Mix", fullWidth: false) == "Mein Mix")
        #expect(discTitle(fromRaw: "", fullWidth: false) == "")
    }

    @Test func fullWidth() {
        #expect(discTitle(fromRaw: "０；ミックス／／１－２；Ａ／／", fullWidth: true) == "ミックス")
    }
}

@Suite("Titel- und Track-Abfragen mit simuliertem Gerät")
struct TitleQueryTests {
    private func makeInterface(_ respond: @escaping MockTransport.Responder) -> (NetMDInterface, MockTransport) {
        let transport = MockTransport { cmd in
            let body = Array(cmd.dropFirst())
            if body.starts(with: [0x18, 0x08]) { return [0x09] + body } // Descriptor öffnen/schließen
            return respond(cmd)
        }
        let device = NetMDDevice(transport: transport, model: nil)
        return (NetMDInterface(device: device), transport)
    }

    /// Simuliert das stückweise Lesen des Disc-Titels mit `chunk` Bytes pro Antwort.
    private func discTitleResponder(_ title: [UInt8], chunk: Int) -> MockTransport.Responder {
        { cmd in
            guard let request = try? scanQuery(Array(cmd.dropFirst()), "1806 02201801 00%b 3000 0a00 ff00 %w%w"),
                  let wchar = try? request.int(0), let remaining = try? request.int(1), let done = try? request.int(2)
            else { return [0x08] }
            let part = Array(title[done..<min(done + chunk, title.count)])
            if remaining == 0 {
                return [0x09] + ((try? formatQuery(
                    "1806 02201801 00%b 3000 0a00 1000 %w0000 0000000a %w %*",
                    .int(wchar), .int(part.count + 6), .int(title.count), .bytes(part)
                )) ?? [])
            }
            return [0x09] + ((try? formatQuery(
                "1806 02201801 00%b 3000 0a00 1000 %w0000 %*",
                .int(wchar), .int(part.count), .bytes(part)
            )) ?? [])
        }
    }

    @Test func discTitleInChunks() async throws {
        let raw = "0;Ein ziemlich langer Disc-Titel//1-2;Gruppe//"
        let (interface, transport) = makeInterface(discTitleResponder(Array(raw.utf8), chunk: 16))
        #expect(try await interface.getRawDiscTitle() == raw)
        #expect(try await interface.getDiscTitle() == "Ein ziemlich langer Disc-Titel")

        // Erste Abfrage mit remaining 0 / done 0, dann done 16 und 32.
        let titleRequests = await transport.sentCommands.filter { $0.dropFirst().starts(with: [0x18, 0x06]) }
        #expect(titleRequests.count == 6)
        #expect(Array(titleRequests[1].suffix(4)) == [0x00, raw.utf8.count - 16, 0x00, 16].map { UInt8($0) })
    }

    @Test func fullWidthCharacterSplitAcrossChunks() async throws {
        // „０；あ／／“ in Shift-JIS, Stückgröße 3 trennt die Zwei-Byte-Zeichen.
        let bytes: [UInt8] = [0x82, 0x4f, 0x81, 0x47, 0x82, 0xa0, 0x81, 0x5e, 0x81, 0x5e]
        let (interface, _) = makeInterface(discTitleResponder(bytes, chunk: 3))
        #expect(try await interface.getRawDiscTitle(fullWidth: true) == "０；あ／／")
        #expect(try await interface.getDiscTitle(fullWidth: true) == "あ")
    }

    @Test func emptyDiscTitle() async throws {
        let (interface, _) = makeInterface(discTitleResponder([], chunk: 16))
        #expect(try await interface.getDiscTitle() == "")
    }

    @Test func trackTitle() async throws {
        let (interface, transport) = makeInterface { cmd in
            guard command(cmd, startsWith: "1806 022018") else { return [0x08] }
            let wchar = cmd[6] // Status, 18 06 02 20 18, dann wchar
            let title = wchar == 3 ? NetMDTextTestData.fullWidthTitle : Array("Hallo Welt".utf8)
            return [0x09] + ((try? formatQuery(
                "1806 022018%b 0001 3000 0a00 1000 00000000 0000000a %x", .int(wchar), .bytes(title)
            )) ?? [])
        }
        #expect(try await interface.getTrackTitle(1) == "Hallo Welt")
        #expect(try await interface.getTrackTitle(1, fullWidth: true) == "あア")

        let sent = await transport.sentCommands
        // Halbbreit: Descriptor audioUTOC1TD (10 1802), vollbreit: audioUTOC4TD (10 1803).
        #expect(sent[0] == [0x00] + (try formatQuery("1808 10 1802 01 00")))
        #expect(sent[1] == [0x00] + (try formatQuery("1806 022018 02 0001 3000 0a00 ff00 00000000")))
        #expect(sent[3] == [0x00] + (try formatQuery("1808 10 1803 01 00")))
    }

    private func trackInfoResponder(_ info: String) -> MockTransport.Responder {
        { cmd in
            guard command(cmd, startsWith: "1806 02201001"),
                  let request = try? scanQuery(Array(cmd.dropFirst()), "1806 02201001 %w %w %w ff00 00000000"),
                  let track = try? request.int(0), let p1 = try? request.int(1), let p2 = try? request.int(2),
                  let payload = try? formatQuery(info)
            else { return [0x08] }
            return [0x09] + ((try? formatQuery(
                "1806 02201001 %w %w %w 1000 00000000 %x", .int(track), .int(p1), .int(p2), .bytes(payload)
            )) ?? [])
        }
    }

    @Test func trackLength() async throws {
        let (interface, _) = makeInterface(trackInfoResponder("0001 0006 0000 00 03 45 12"))
        #expect(try await interface.getTrackLength(0) == DiscTime(hours: 0, minutes: 3, seconds: 45, frames: 12))
    }

    @Test func trackEncoding() async throws {
        let (interface, _) = makeInterface(trackInfoResponder("8007 0004 0110 92 01"))
        let result = try await interface.getTrackEncoding(0)
        #expect(result.encoding == .lp2)
        #expect(result.channels == .mono)
        #expect(result.encoding.name == "LP2")
    }

    @Test func trackFlags() async throws {
        let (interface, _) = makeInterface { cmd in
            guard command(cmd, startsWith: "1806 01201001 0004") else { return [0x08] }
            return accepted("1806 01201001 0004 10 00 00010008 03")
        }
        #expect(try await interface.getTrackFlags(4).isProtected)
    }
}

enum NetMDTextTestData {
    /// „あア“ in Shift-JIS.
    static let fullWidthTitle: [UInt8] = [0x82, 0xa0, 0x83, 0x41]
}
