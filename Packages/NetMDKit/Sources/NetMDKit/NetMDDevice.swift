// Port von netmd.ts aus netmd-js (GPL-2.0): Befehle senden und Antworten lesen
// über Vendor-Control-Transfers, Audiodaten über Bulk-Transfers.

import Foundation

/// Niedrigste Protokollebene: ein geöffnetes NetMD-Gerät.
public actor NetMDDevice {
    static let bulkWriteEndpoint: UInt8 = 0x02
    /// In netmd-js Endpoint 1 (WebUSB-Nummer); als USB-Adresse mit IN-Bit 0x81.
    static let bulkReadEndpoint: UInt8 = 0x81

    /// Start-Wartezeit, bevor erneut nach der Antwortlänge gefragt wird. Verdoppelt sich je Versuch.
    static let readReplyRetryInterval: Duration = .milliseconds(10)
    /// netmd-js wartet unbegrenzt. Hier ist nach etwa 40 Sekunden Schluss.
    static let maxReplyLengthAttempts = 13

    private let transport: USBTransport
    public nonisolated let model: NetMDDeviceModel?

    public init(transport: USBTransport, model: NetMDDeviceModel?) {
        self.transport = transport
        self.model = model
    }

    /// Entspricht `NetMD.init()`: liest eine eventuell noch anstehende Antwort.
    public func initialize() async throws {
        let length = try await getReplyLength()
        if length > 0 {
            _ = try await readReply()
        }
    }

    public func close() async {
        await transport.close()
    }

    /// Länge der anstehenden Antwort (0 = noch keine Antwort).
    func getReplyLength() async throws -> Int {
        let data = try await transport.controlTransferIn(request: 0x01, value: 0, index: 0, length: 4)
        return data.count > 2 ? Int(data[2]) : 0
    }

    public func sendCommand(_ command: [UInt8], factory: Bool = false) async throws {
        try await transport.controlTransferOut(request: factory ? 0xff : 0x80, value: 0, index: 0, data: command)
    }

    public func readReply(factory: Bool = false, overrideLength: Int? = nil) async throws -> [UInt8] {
        var length: Int
        if let overrideLength {
            length = overrideLength
        } else {
            length = try await getReplyLength()
            var attempt = 0
            while length == 0 {
                guard attempt < Self.maxReplyLengthAttempts else { throw NetMDError.replyTimeout }
                try await Task.sleep(for: Self.readReplyRetryInterval * (1 << attempt))
                length = try await getReplyLength()
                attempt += 1
            }
        }

        let reply = try await transport.controlTransferIn(
            request: factory ? 0xff : 0x81, value: 0, index: 0, length: length
        )
        _ = try await getReplyLength()
        return reply
    }

    public func readBulk(length: Int, chunkSize: Int = 0x10000, progress: (@Sendable (Int, Int) -> Void)? = nil) async throws -> [UInt8] {
        var result: [UInt8] = []
        result.reserveCapacity(length)
        while result.count < length {
            let chunk = try await transport.bulkTransferIn(
                endpoint: Self.bulkReadEndpoint, length: min(length - result.count, chunkSize)
            )
            guard !chunk.isEmpty else { throw NetMDError.emptyReply }
            result.append(contentsOf: chunk)
            progress?(length, result.count)
        }
        return result
    }

    public func writeBulk(_ data: [UInt8]) async throws {
        try await transport.bulkTransferOut(endpoint: Self.bulkWriteEndpoint, data: data)
    }
}
