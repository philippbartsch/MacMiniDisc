// Abstraktion des USB-Zugriffs. Die echte Umsetzung steht in IOUSBHostTransport.swift,
// für Tests gibt es MockTransport in den Tests.

/// Die USB-Operationen, die NetMD braucht.
///
/// Alle Control-Transfers sind Vendor-Requests an das Interface (bmRequestType 0x41 / 0xC1),
/// genau wie in netmd-js über WebUSB.
public protocol USBTransport: Sendable {
    /// Vendor-Control-Transfer vom Gerät zum Host.
    func controlTransferIn(request: UInt8, value: UInt16, index: UInt16, length: Int) async throws -> [UInt8]

    /// Vendor-Control-Transfer vom Host zum Gerät.
    func controlTransferOut(request: UInt8, value: UInt16, index: UInt16, data: [UInt8]) async throws

    /// Bulk-Transfer vom Gerät (Endpoint-Adresse mit gesetztem Bit 7, z. B. 0x81).
    func bulkTransferIn(endpoint: UInt8, length: Int) async throws -> [UInt8]

    /// Bulk-Transfer zum Gerät (z. B. Endpoint 0x02).
    func bulkTransferOut(endpoint: UInt8, data: [UInt8]) async throws

    /// Verbindung schließen. Danach ist der Transport nicht mehr nutzbar.
    func close() async
}
