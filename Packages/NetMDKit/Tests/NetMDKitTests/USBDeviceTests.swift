import Testing
@testable import NetMDKit

@Suite("USB-Gerät")
struct USBDeviceTests {
    private func device(location: UInt32?) -> NetMDUSBDevice {
        NetMDUSBDevice(registryID: 1, vendorID: 0x054c, productID: 0x00c6, model: nil,
                       usbProductName: "Net MD Walkman", locationID: location)
    }

    @Test("Hubs zwischen Mac und Player aus der locationID")
    func hubCount() {
        // Direkt am Anschluss 1 von Bus 0 (so hängt der MZ-N707 am Testrechner).
        #expect(device(location: 0x0010_0000).hubCount == 0)
        #expect(device(location: 0x0120_0000).hubCount == 0)
        // Über einen Hub an dessen Anschluss 3.
        #expect(device(location: 0x0013_0000).hubCount == 1)
        // Zwei Hubs hintereinander.
        #expect(device(location: 0x0214_2000).hubCount == 2)
        #expect(device(location: nil).hubCount == nil)
    }
}
