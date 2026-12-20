// USB-Zugriff über Apples IOUSBHost.framework.

import Foundation
import IOKit
import IOUSBHost

/// USB-Transport für ein NetMD-Gerät über IOUSBHost.
///
/// Die IOUSBHost-Aufrufe sind synchron. Sie laufen deshalb auf einer eigenen seriellen
/// Queue und werden nach außen als `async` angeboten.
public final class IOUSBHostTransport: USBTransport, @unchecked Sendable {
    private let workQueue = DispatchQueue(label: "MacMiniDisc.usb.io")
    private let interface: IOUSBHostInterface
    private let interfaceNumber: UInt16
    private var pipes: [UInt8: IOUSBHostPipe] = [:]
    private var closed = false

    /// Zeitlimit für einzelne Control-Transfers in Sekunden. WebUSB (netmd-js) kennt keines.
    /// Der MZ-N707 nimmt beim Öffnen der gesicherten Sitzung (enterSecureSession) mehrere
    /// Sekunden lang keine Control-Transfers an; 5 s waren dafür zu knapp.
    public var timeout: TimeInterval = 30
    /// Zeitlimit für Bulk-Transfers. Beim Übertragen in SP nimmt das Gerät die Daten nur so
    /// schnell an, wie es sie kodiert, und kann vor dem ersten Paket eine Weile brauchen.
    /// WebUSB (netmd-js) kennt gar kein Zeitlimit.
    public var bulkTimeout: TimeInterval = 60

    private init(interface: IOUSBHostInterface, interfaceNumber: UInt16) {
        self.interface = interface
        self.interfaceNumber = interfaceNumber
    }

    /// Öffnet das NetMD-Interface eines USB-Geräts.
    ///
    /// - Parameter registryID: Registry-ID des `IOUSBHostDevice` (siehe `USBDeviceMonitor`).
    public static func open(registryID: UInt64, interfaceNumber: UInt8 = 0) async throws -> IOUSBHostTransport {
        let deviceService = IOServiceGetMatchingService(kIOMainPortDefault, IORegistryEntryIDMatching(registryID))
        guard deviceService != IO_OBJECT_NULL else { throw NetMDError.deviceNotFound }
        defer { IOObjectRelease(deviceService) }

        var interfaceService = findInterface(of: deviceService, number: interfaceNumber)

        if interfaceService == nil {
            // Das Gerät ist noch nicht konfiguriert. netmd-js ruft selectConfiguration(1) auf;
            // hier öffnen wir das Gerät kurz, setzen Konfiguration 1 und warten auf das Interface.
            try configure(deviceService: deviceService)
            for _ in 0..<20 where interfaceService == nil {
                try await Task.sleep(for: .milliseconds(100))
                interfaceService = findInterface(of: deviceService, number: interfaceNumber)
            }
        }

        guard let interfaceService else { throw NetMDError.interfaceNotFound }
        defer { IOObjectRelease(interfaceService) }

        let callbackQueue = DispatchQueue(label: "MacMiniDisc.usb.interface")
        let interface: IOUSBHostInterface
        do {
            interface = try IOUSBHostInterface(
                __ioService: interfaceService,
                options: [],
                queue: callbackQueue,
                interestHandler: nil
            )
        } catch {
            // IOUSBHost meldet ein belegtes Gerät nur allgemein („Failed [super init]“). Hat schon ein
            // anderer Prozess das Interface geöffnet, hängt dessen User-Client in der IORegistry darunter.
            if let owner = userClientOwner(of: interfaceService) {
                throw NetMDError.deviceBusy(owner.processName)
            }
            throw NetMDError.usb(String(localized: "Interface konnte nicht geöffnet werden: \(error.localizedDescription)", bundle: .module))
        }
        return IOUSBHostTransport(interface: interface, interfaceNumber: UInt16(interfaceNumber))
    }

    // MARK: - USBTransport

    public func controlTransferIn(request: UInt8, value: UInt16, index: UInt16, length: Int) async throws -> [UInt8] {
        try await perform { [self] in
            let setup = IOUSBDeviceRequest(
                bmRequestType: 0xC1, // Gerät → Host, Vendor, Interface
                bRequest: request,
                wValue: value,
                wIndex: index,
                wLength: UInt16(length)
            )
            let buffer = NSMutableData(length: length) ?? NSMutableData()
            var transferred = 0
            try interface.__send(setup, data: buffer, bytesTransferred: &transferred, completionTimeout: timeout)
            return [UInt8]((buffer as Data).prefix(transferred))
        }
    }

    public func controlTransferOut(request: UInt8, value: UInt16, index: UInt16, data: [UInt8]) async throws {
        try await perform { [self] in
            let setup = IOUSBDeviceRequest(
                bmRequestType: 0x41, // Host → Gerät, Vendor, Interface
                bRequest: request,
                wValue: value,
                wIndex: index,
                wLength: UInt16(data.count)
            )
            let buffer = NSMutableData(bytes: data, length: data.count)
            var transferred = 0
            try interface.__send(setup, data: buffer, bytesTransferred: &transferred, completionTimeout: timeout)
        }
    }

    public func bulkTransferIn(endpoint: UInt8, length: Int) async throws -> [UInt8] {
        try await perform { [self] in
            let pipe = try pipe(for: endpoint)
            let buffer = NSMutableData(length: length) ?? NSMutableData()
            var transferred = 0
            try pipe.__sendIORequest(with: buffer, bytesTransferred: &transferred, completionTimeout: bulkTimeout)
            return [UInt8]((buffer as Data).prefix(transferred))
        }
    }

    public func bulkTransferOut(endpoint: UInt8, data: [UInt8]) async throws {
        try await perform { [self] in
            let pipe = try pipe(for: endpoint)
            let buffer = NSMutableData(bytes: data, length: data.count)
            var transferred = 0
            try pipe.__sendIORequest(with: buffer, bytesTransferred: &transferred, completionTimeout: bulkTimeout)
        }
    }

    public func close() async {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            workQueue.async { [self] in
                if !closed {
                    closed = true
                    pipes.removeAll()
                    interface.destroy()
                }
                continuation.resume()
            }
        }
    }

    // MARK: - Hilfen

    private func perform<T: Sendable>(_ work: @escaping @Sendable () throws -> T) async throws -> T {
        try await withCheckedThrowingContinuation { continuation in
            workQueue.async { [self] in
                guard !closed else {
                    continuation.resume(throwing: NetMDError.disconnected)
                    return
                }
                do {
                    continuation.resume(returning: try work())
                } catch let error as NetMDError {
                    continuation.resume(throwing: error)
                } catch {
                    continuation.resume(throwing: NetMDError.usb(error.localizedDescription))
                }
            }
        }
    }

    /// Nur auf `workQueue` aufrufen.
    private func pipe(for endpoint: UInt8) throws -> IOUSBHostPipe {
        if let pipe = pipes[endpoint] { return pipe }
        let pipe = try interface.copyPipe(withAddress: Int(endpoint))
        pipes[endpoint] = pipe
        return pipe
    }

    private static func configure(deviceService: io_service_t) throws {
        do {
            let device = try IOUSBHostDevice(
                __ioService: deviceService,
                options: [],
                queue: nil,
                interestHandler: nil
            )
            defer { device.destroy() }
            try device.__configure(withValue: 1, matchInterfaces: true)
        } catch {
            throw NetMDError.usb(String(localized: "Gerät konnte nicht konfiguriert werden: \(error.localizedDescription)", bundle: .module))
        }
    }

    /// Sucht das `IOUSBHostInterface` mit der gegebenen Nummer unterhalb des Geräts.
    /// Der Aufrufer muss das Ergebnis mit `IOObjectRelease` freigeben.
    static func findInterface(of deviceService: io_service_t, number: UInt8) -> io_service_t? {
        var iterator: io_iterator_t = 0
        guard IORegistryEntryGetChildIterator(deviceService, kIOServicePlane, &iterator) == KERN_SUCCESS else {
            return nil
        }
        defer { IOObjectRelease(iterator) }

        while true {
            let child = IOIteratorNext(iterator)
            if child == IO_OBJECT_NULL { return nil }
            if IOObjectConformsTo(child, "IOUSBHostInterface") != 0,
               registryInteger(child, key: "bInterfaceNumber") == Int(number) {
                return child
            }
            IOObjectRelease(child)
        }
    }
}

/// Prozess, der ein IOKit-Objekt geöffnet hat, laut `IOUserClientCreator` („pid 83232, MacMiniDisc“).
struct UserClientOwner: Equatable {
    var pid: Int?
    var processName: String?

    init?(creator: String) {
        let parts = creator.split(separator: ",", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
        guard let first = parts.first, first.hasPrefix("pid ") else { return nil }
        pid = Int(first.dropFirst(4))
        processName = parts.count > 1 && !parts[1].isEmpty ? parts[1] : nil
    }
}

/// Sucht unter einem IOKit-Objekt einen User-Client und liefert dessen Besitzer.
func userClientOwner(of service: io_service_t) -> UserClientOwner? {
    var iterator: io_iterator_t = 0
    guard IORegistryEntryGetChildIterator(service, kIOServicePlane, &iterator) == KERN_SUCCESS else { return nil }
    defer { IOObjectRelease(iterator) }

    while true {
        let child = IOIteratorNext(iterator)
        if child == IO_OBJECT_NULL { return nil }
        defer { IOObjectRelease(child) }
        if let creator = registryString(child, key: "IOUserClientCreator"),
           let owner = UserClientOwner(creator: creator) {
            return owner
        }
    }
}

/// Liest eine Zahl aus der IORegistry.
func registryInteger(_ entry: io_registry_entry_t, key: String) -> Int? {
    guard let property = IORegistryEntryCreateCFProperty(entry, key as CFString, kCFAllocatorDefault, 0) else {
        return nil
    }
    return (property.takeRetainedValue() as? NSNumber)?.intValue
}

/// Liest einen Text aus der IORegistry.
func registryString(_ entry: io_registry_entry_t, key: String) -> String? {
    guard let property = IORegistryEntryCreateCFProperty(entry, key as CFString, kCFAllocatorDefault, 0) else {
        return nil
    }
    return property.takeRetainedValue() as? String
}
