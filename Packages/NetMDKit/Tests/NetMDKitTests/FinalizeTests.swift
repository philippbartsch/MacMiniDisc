import Foundation
import Synchronization
import Testing
@testable import NetMDKit

@Suite("Inhaltsverzeichnis schreiben (Finalisieren)")
struct FinalizeTests {
    /// Antwort auf `getPlaybackStatus2` wie vom MZ-N707, mit dem Betriebszustand `state`.
    static func playbackStatus2(_ state: String) -> [UInt8] {
        accepted("1809 8001 0330 8802 0030 8805 0030 8806 00 1000 0008 0000 0006 8806 0002 \(state)")
    }

    /// Ein Player, der auf die Statusabfragen der Reihe nach mit `states` antwortet (der letzte
    /// Wert bleibt danach stehen).
    static func makeInterface(states: [String]) -> (NetMDInterface, MockTransport) {
        let polls = Mutex(0)
        let transport = MockTransport { cmd in
            let body = Array(cmd.dropFirst())
            if command(cmd, startsWith: "ff 0100") { return [0x09] + body }
            if body.starts(with: [0x18, 0x08]) { return [0x09] + body }
            if command(cmd, startsWith: "1809 8001 0330 8802 0030 8805 0030 8806") {
                let index = polls.withLock { count in
                    defer { count += 1 }
                    return min(count, states.count - 1)
                }
                return playbackStatus2(states[index])
            }
            return [0x08]
        }
        return (NetMDInterface(device: NetMDDevice(transport: transport, model: nil)), transport)
    }

    @Test func operatingStateWritingTOC() {
        #expect(DeviceState(operatingStatus: 0xff24) == .writingTOC)
        #expect(DeviceState(operatingStatus: 0xff23) == .readingTOC)
    }

    @Test func releaseThenWaitUntilWritten() async throws {
        let (interface, transport) = Self.makeInterface(states: ["c5ff", "ff24", "ff24", "c5ff"])
        let result = try await interface.writeTOC(pollInterval: .zero)
        #expect(result == .written)
        let sent = await transport.sentCommands.map { hex(Array($0.dropFirst())) }
        #expect(sent.first == hex("ff 0100 ffff ffff ffff ffff ffff ffff"))
        #expect(sent.filter { $0.hasPrefix(hex("1809 8001 0330")) }.count == 4)
    }

    @Test func nothingReportedWithinStartTimeout() async throws {
        let (interface, _) = Self.makeInterface(states: ["c5ff"])
        let result = try await interface.writeTOC(startTimeout: .milliseconds(30), pollInterval: .milliseconds(5))
        #expect(result == .notObserved)
    }

    @Test func writingTooLongThrows() async {
        let (interface, _) = Self.makeInterface(states: ["ff24"])
        await #expect(throws: NetMDError.self) {
            try await interface.writeTOC(finishTimeout: .milliseconds(30), pollInterval: .milliseconds(5))
        }
    }

    @Test func writingTOCKeepsDiscPresent() async throws {
        let (interface, _) = Self.makeInterface(states: ["ff24"])
        #expect(try await interface.getOperatingState() == .writingTOC)
    }
}
