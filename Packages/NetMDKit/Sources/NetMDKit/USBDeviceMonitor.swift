// Erkennt NetMD-Geräte beim Anstecken und Abziehen (IOKit-Benachrichtigungen).

import Foundation
import IOKit

/// Ein angeschlossenes NetMD-Gerät, wie es die IORegistry meldet.
public struct NetMDUSBDevice: Sendable, Hashable, Identifiable {
    /// Registry-ID des `IOUSBHostDevice`. Damit öffnet `IOUSBHostTransport` das Gerät.
    public let registryID: UInt64
    public let vendorID: UInt16
    public let productID: UInt16
    public let model: NetMDDeviceModel?
    /// Produktname, den das Gerät selbst meldet.
    public let usbProductName: String?
    /// Platz im USB-Baum: oberstes Byte der Bus, darunter eine Ziffer (4 Bit) je Anschluss auf
    /// dem Weg vom Controller zum Gerät.
    public let locationID: UInt32?

    public init(registryID: UInt64, vendorID: UInt16, productID: UInt16, model: NetMDDeviceModel?,
                usbProductName: String?, locationID: UInt32? = nil) {
        self.registryID = registryID
        self.vendorID = vendorID
        self.productID = productID
        self.model = model
        self.usbProductName = usbProductName
        self.locationID = locationID
    }

    public var id: UInt64 { registryID }

    /// Wie viele USB-Hubs zwischen Mac und Gerät liegen (eingebaute Hubs mancher Macs, Docks und
    /// Mehrfach-Adapter zählen mit); `nil`, wenn unbekannt.
    public var hubCount: Int? {
        guard let locationID else { return nil }
        var ports = 0
        var rest = locationID & 0x00FF_FFFF
        while rest != 0 {
            if rest & 0x00F0_0000 != 0 { ports += 1 } else { break }
            rest = (rest << 4) & 0x00FF_FFFF
        }
        return max(ports - 1, 0)
    }

    public var displayName: String {
        model?.name ?? usbProductName ?? String(localized: "Unbekanntes NetMD-Gerät", bundle: .module)
    }

    public var usbID: String {
        String(format: "%04x:%04x", vendorID, productID)
    }
}

/// Beobachtet den USB-Bus und meldet die Liste der angeschlossenen NetMD-Geräte.
public final class USBDeviceMonitor: @unchecked Sendable {
    public typealias Handler = @Sendable ([NetMDUSBDevice]) -> Void

    private let queue = DispatchQueue(label: "MacMiniDisc.usb.monitor")
    private let handler: Handler
    private var notificationPort: IONotificationPortRef?
    private var addedIterator: io_iterator_t = 0
    private var removedIterator: io_iterator_t = 0
    private var devices: [UInt64: NetMDUSBDevice] = [:]
    private var started = false

    /// - Parameter handler: Wird bei jeder Änderung mit der vollständigen Geräteliste aufgerufen
    ///   (auf einer Hintergrund-Queue).
    public init(handler: @escaping Handler) {
        self.handler = handler
    }

    deinit {
        if addedIterator != 0 { IOObjectRelease(addedIterator) }
        if removedIterator != 0 { IOObjectRelease(removedIterator) }
        if let notificationPort { IONotificationPortDestroy(notificationPort) }
    }

    public func start() {
        queue.async { [self] in
            guard !started else { return }
            started = true
            setUp()
        }
    }

    private func setUp() {
        guard let port = IONotificationPortCreate(kIOMainPortDefault) else { return }
        notificationPort = port
        IONotificationPortSetDispatchQueue(port, queue)

        let context = Unmanaged.passUnretained(self).toOpaque()

        let addedCallback: IOServiceMatchingCallback = { context, iterator in
            guard let context else { return }
            Unmanaged<USBDeviceMonitor>.fromOpaque(context).takeUnretainedValue().handleAdded(iterator)
        }
        let removedCallback: IOServiceMatchingCallback = { context, iterator in
            guard let context else { return }
            Unmanaged<USBDeviceMonitor>.fromOpaque(context).takeUnretainedValue().handleRemoved(iterator)
        }

        IOServiceAddMatchingNotification(
            port, kIOFirstMatchNotification, IOServiceMatching("IOUSBHostDevice"),
            addedCallback, context, &addedIterator
        )
        IOServiceAddMatchingNotification(
            port, kIOTerminatedNotification, IOServiceMatching("IOUSBHostDevice"),
            removedCallback, context, &removedIterator
        )

        // Iteratoren einmal leeren: liefert bereits angeschlossene Geräte und aktiviert die Benachrichtigung.
        handleAdded(addedIterator)
        handleRemoved(removedIterator)
    }

    private func handleAdded(_ iterator: io_iterator_t) {
        var changed = false
        while true {
            let service = IOIteratorNext(iterator)
            if service == IO_OBJECT_NULL { break }
            defer { IOObjectRelease(service) }

            guard let vendor = registryInteger(service, key: "idVendor"),
                  let product = registryInteger(service, key: "idProduct") else { continue }
            let vendorID = UInt16(truncatingIfNeeded: vendor)
            let productID = UInt16(truncatingIfNeeded: product)
            guard let model = NetMDDeviceCatalog.model(vendorID: vendorID, productID: productID) else { continue }

            var registryID: UInt64 = 0
            IORegistryEntryGetRegistryEntryID(service, &registryID)

            devices[registryID] = NetMDUSBDevice(
                registryID: registryID,
                vendorID: vendorID,
                productID: productID,
                model: model,
                usbProductName: registryString(service, key: "USB Product Name")
                    ?? registryString(service, key: "kUSBProductString"),
                locationID: registryInteger(service, key: "locationID").map { UInt32(truncatingIfNeeded: $0) }
            )
            changed = true
        }
        if changed { notify() }
    }

    private func handleRemoved(_ iterator: io_iterator_t) {
        var changed = false
        while true {
            let service = IOIteratorNext(iterator)
            if service == IO_OBJECT_NULL { break }
            defer { IOObjectRelease(service) }

            var registryID: UInt64 = 0
            IORegistryEntryGetRegistryEntryID(service, &registryID)
            if devices.removeValue(forKey: registryID) != nil { changed = true }
        }
        if changed { notify() }
    }

    private func notify() {
        let list = devices.values.sorted { $0.registryID < $1.registryID }
        handler(list)
    }
}
