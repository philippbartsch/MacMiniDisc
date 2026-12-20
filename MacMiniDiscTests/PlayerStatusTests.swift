import NetMDKit
import Testing
@testable import MacMiniDisc

@Suite("Player in der Symbolleiste")
struct PlayerStatusTests {
    private func player(_ id: UInt64, name: String = "Sony MZ-N707") -> NetMDUSBDevice {
        NetMDUSBDevice(registryID: id, vendorID: 0x054c, productID: 0x0086, model: nil, usbProductName: name)
    }

    @Test("Auswahl bei 0, 1 und 2 Playern: der bisherige bleibt, sonst der erste")
    func deviceSelection() {
        let a = player(1), b = player(2)
        #expect(AppModel.deviceSelection(keeping: nil, in: []) == nil)
        #expect(AppModel.deviceSelection(keeping: 1, in: []) == nil)
        #expect(AppModel.deviceSelection(keeping: nil, in: [a]) == 1)
        #expect(AppModel.deviceSelection(keeping: nil, in: [a, b]) == 1)
        #expect(AppModel.deviceSelection(keeping: 2, in: [a, b]) == 2)
        // Der gewählte wurde abgezogen: weiter mit dem anderen.
        #expect(AppModel.deviceSelection(keeping: 2, in: [a]) == 1)
    }

    @Test("Zwei gleiche Player bekommen im Menü eine Nummer")
    func menuNames() {
        let a = player(1), b = player(2), c = player(3, name: "Sharp IM-DR410")
        #expect(AppModel.menuName(of: a, among: [a]) == "Sony MZ-N707")
        #expect(AppModel.menuName(of: a, among: [a, b, c]) == "Sony MZ-N707 (1)")
        #expect(AppModel.menuName(of: b, among: [a, b, c]) == "Sony MZ-N707 (2)")
        #expect(AppModel.menuName(of: c, among: [a, b, c]) == "Sharp IM-DR410")
    }

    @Test("Titel oben links: nur der Player, ohne Player „Kein MD-Gerät“")
    func titles() {
        #expect(ToolbarTitle.title(deviceName: "Sony MZ-N707") == "Sony MZ-N707")
        #expect(ToolbarTitle.title(deviceName: "Sony MZ-N707 (2)") == "Sony MZ-N707 (2)")
        #expect(ToolbarTitle.title(deviceName: nil) == "Kein MD-Gerät")
    }

    @Test("Zustand in Worten für Hilfe und Bedienungshilfen")
    func statusLabels() {
        #expect(PlayerLink.ready(state: "Bereit").label == "Bereit")
        #expect(PlayerLink.none.label == "Kein MD-Gerät")
        #expect(PlayerLink.busy.label == "Belegt")
        #expect(PlayerLink.transferring.label == "Überträgt …")
    }

    @Test("Status für Hilfe und Bedienungshilfen: Player und Zustand, ohne Player „Kein MD-Gerät“")
    func statusTexts() {
        #expect(ToolbarTitle.status(deviceName: "Sony MZ-N707", link: .ready(state: "Bereit")) == "Sony MZ-N707 · Bereit")
        #expect(ToolbarTitle.status(deviceName: "Sony MZ-N707", link: .busy) == "Sony MZ-N707 · Belegt")
        #expect(ToolbarTitle.status(deviceName: "Sony MZ-N707", link: .transferring) == "Sony MZ-N707 · Überträgt …")
        #expect(ToolbarTitle.status(deviceName: "Sony MZ-N707", link: .connecting) == "Sony MZ-N707 · Verbinde …")
        #expect(ToolbarTitle.status(deviceName: nil, link: .none) == "Kein MD-Gerät")
    }
}
