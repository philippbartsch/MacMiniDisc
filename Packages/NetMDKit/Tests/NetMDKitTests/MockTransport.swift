@testable import NetMDKit

/// Simuliert ein NetMD-Gerät auf Ebene der USB-Transfers.
///
/// Für jeden gesendeten Befehl (Request 0x80) ruft der Mock `respond` auf und stellt die
/// Antwort bereit. Request 0x01 meldet deren Länge, Request 0x81 liefert sie aus.
actor MockTransport: USBTransport {
    typealias Responder = @Sendable (_ command: [UInt8]) -> [UInt8]
    /// Bekommt jeden Bulk-Transfer zum Gerät; eine zurückgegebene Antwort steht danach zum Lesen bereit.
    typealias BulkHandler = @Sendable (_ data: [UInt8]) -> [UInt8]?

    private let respond: Responder
    private let bulkOut: BulkHandler?
    private var pendingReply: [UInt8]?
    private(set) var sentCommands: [[UInt8]] = []
    private(set) var bulkWrites: [[UInt8]] = []
    private(set) var isClosed = false

    init(respond: @escaping Responder, bulkOut: BulkHandler? = nil) {
        self.respond = respond
        self.bulkOut = bulkOut
    }

    func controlTransferIn(request: UInt8, value: UInt16, index: UInt16, length: Int) async throws -> [UInt8] {
        switch request {
        case 0x01:
            return [0x00, 0x00, UInt8(pendingReply?.count ?? 0), 0x00]
        case 0x81:
            guard let reply = pendingReply else { throw NetMDError.emptyReply }
            pendingReply = nil
            return Array(reply.prefix(length))
        default:
            throw NetMDError.usb("Unerwarteter Request \(request)")
        }
    }

    func controlTransferOut(request: UInt8, value: UInt16, index: UInt16, data: [UInt8]) async throws {
        guard request == 0x80 else { throw NetMDError.usb("Unerwarteter Request \(request)") }
        sentCommands.append(data)
        pendingReply = respond(data)
    }

    func bulkTransferIn(endpoint: UInt8, length: Int) async throws -> [UInt8] {
        throw NetMDError.usb("Bulk im Mock nicht unterstützt")
    }

    func bulkTransferOut(endpoint: UInt8, data: [UInt8]) async throws {
        guard let bulkOut, endpoint == 0x02 else { throw NetMDError.usb("Bulk im Mock nicht unterstützt") }
        bulkWrites.append(data)
        if let reply = bulkOut(data) { pendingReply = reply }
    }

    func close() async {
        isClosed = true
    }
}

/// Beginnt das Kommando mit diesen Bytes (ohne Status-Byte)?
func command(_ command: [UInt8], startsWith hex: String) -> Bool {
    guard let prefix = try? formatQuery(hex) else { return false }
    return command.dropFirst().starts(with: prefix)
}

/// Antwort „accepted“ (0x09) mit den angegebenen Bytes.
func accepted(_ hex: String) -> [UInt8] {
    [0x09] + ((try? formatQuery(hex)) ?? [])
}
