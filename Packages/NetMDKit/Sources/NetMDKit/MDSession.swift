// Port von MDSession sowie prepareDownload und download aus netmd-interface.ts und
// netmd-commands.ts (netmd-js, GPL-2.0).

import Foundation

/// Eine gesicherte Sitzung für Übertragungen zum Gerät (`MDSession`).
public struct MDSession: Sendable {
    public let interface: NetMDInterface
    /// Sitzungsschlüssel (8 Bytes), solange die Sitzung offen ist.
    public private(set) var sessionKey: [UInt8]?

    private init(interface: NetMDInterface, sessionKey: [UInt8]) {
        self.interface = interface
        self.sessionKey = sessionKey
    }

    /// Entspricht `MDSession.init`: gesicherte Sitzung öffnen, EKB schicken und den
    /// Sitzungsschlüssel aus Root-Key und den beiden Nonces per Retail-MAC bilden.
    /// - Parameter hostNonce: nur für Tests; sonst zufällig.
    public static func start(on interface: NetMDInterface, hostNonce: [UInt8]? = nil) async throws -> MDSession {
        try await interface.enterSecureSession()
        let leafID = try await interface.getLeafID()
        let model = interface.device.model
        let ekb = ekb(forLeafID: leafID, vendorID: model?.vendorID ?? 0, productID: model?.productID ?? 0)
        try await interface.sendKeyData(ekbID: ekb.ekbID, chain: ekb.chain, depth: ekb.depth, signature: ekb.signature)
        let host = hostNonce ?? (0..<8).map { _ in UInt8.random(in: 0...255) }
        let deviceNonce = try await interface.sessionKeyExchange(hostNonce: host)
        let key = try NetMDCrypto.retailMAC(key: ekb.rootKey, host + deviceNonce)
        return MDSession(interface: interface, sessionKey: key)
    }

    /// Entspricht `downloadTrack`: Track übertragen, Titel setzen, Track bestätigen.
    /// - Parameters:
    ///   - discFormat: Format auf der Disc; ohne Angabe das zum Wireformat passende.
    ///   - rawKey: Datenschlüssel, nur für Tests.
    public func download(
        _ track: MDTrack,
        discFormat: DiscFormat? = nil,
        rawKey: [UInt8]? = nil,
        progress: (@Sendable (_ written: Int, _ total: Int) -> Void)? = nil
    ) async throws -> DownloadResult {
        guard let sessionKey else { throw NetMDError.rejected("Sitzung ist nicht geöffnet") }
        try await interface.setupDownload(contentID: MDTrack.contentID, kek: MDTrack.kek, sessionKey: sessionKey)
        let result = try await interface.sendTrack(
            wireformat: track.format,
            discFormat: discFormat ?? track.format.discFormat,
            frames: track.frameCount,
            packets: try track.packets(rawKey: rawKey),
            sessionKey: sessionKey,
            progress: progress
        )
        try await interface.setTrackTitle(result.track, track.title)
        if !track.fullWidthTitle.isEmpty {
            try await interface.setTrackTitle(result.track, track.fullWidthTitle, fullWidth: true)
        }
        try await interface.commitTrack(result.track, sessionKey: sessionKey)
        return result
    }

    /// Entspricht `MDSession.close`: Sitzungsschlüssel vergessen (Fehler egal), Sitzung verlassen.
    public mutating func close() async throws {
        if sessionKey != nil {
            try? await interface.sessionKeyForget()
            sessionKey = nil
        }
        try await interface.leaveSecureSession()
    }
}

extension NetMDInterface {
    /// Entspricht `prepareDownload`: warten, bis das Gerät bereit ist, eine alte Sitzung
    /// beenden, das Gerät reservieren und den Schutz neuer Tracks abschalten.
    ///
    /// Abweichend von netmd-js wird eine laufende Wiedergabe vorher angehalten und höchstens
    /// `timeout` lang gewartet; netmd-js wartet sonst endlos.
    /// Beendet eine Übertragungssitzung, die noch offen sein könnte, etwa nach einem Fehler oder
    /// wenn ein anderes Programm abgestürzt ist. Dieselben Befehle, mit denen netmd-js in
    /// prepareDownload aufräumt; lehnt das Gerät sie ab, war keine Sitzung offen.
    public func endStaleSecureSession() async {
        try? await sessionKeyForget()
        try? await leaveSecureSession()
    }

    public func prepareDownload(timeout: Duration = .seconds(30)) async throws {
        let clock = ContinuousClock()
        let deadline = clock.now + timeout
        while true {
            let state = try await getDeviceStatus().state
            if state == .ready || state == .discBlank { break }
            if state == .playing || state == .paused || state == .fastForward || state == .rewind {
                await stop()
            }
            guard clock.now < deadline else {
                throw NetMDError.rejected(String(localized: "Das Gerät ist nicht bereit (\(state.rawValue)).", bundle: .module))
            }
            try await Task.sleep(for: .milliseconds(200))
        }
        do {
            try await sessionKeyForget()
            try await leaveSecureSession()
        } catch {
            // Keine alte Sitzung offen.
        }
        try await acquire()
        do {
            try await disableNewTrackProtection(1)
        } catch {
            // Auf Sharp-Geräten geht das ohnehin nicht.
        }
    }

    /// Entspricht `download` in netmd-commands.ts: ein Titel in einer eigenen Sitzung.
    public func download(
        _ track: MDTrack,
        progress: (@Sendable (_ written: Int, _ total: Int) -> Void)? = nil
    ) async throws -> DownloadResult {
        try await prepareDownload()
        var session = try await MDSession.start(on: self)
        let result = try await session.download(track, progress: progress)
        try await session.close()
        try await release()
        return result
    }
}
