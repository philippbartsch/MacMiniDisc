// Mehrere Titel in einer Sitzung übertragen, wie Web MiniDisc Pro es tut: prepareUpload,
// upload je Titel, finalizeUpload (services/interfaces/netmd.ts), dazu die Prüfungen aus
// convertAndUpload (redux/actions.ts): freier Platz und Länge der Titelnamen.

import Foundation

/// Reicht der Platz auf der Disc für neue Titel?
public enum UploadSpace: Equatable, Sendable {
    case fits
    /// Es fehlen so viele Sekunden.
    case notEnoughTime(missing: TimeInterval)
    /// Eine MiniDisc fasst höchstens 255 Titel.
    case tooManyTracks(free: Int)

    public static let maxTracks = 255

    /// Prüft, ob Titel dieser Spielzeiten (in Sekunden) im Format `format` noch auf die Disc
    /// passen. LP2 braucht die Hälfte, LP4 ein Viertel der SP-Zeit; `missing` ist in SP-Zeit.
    public static func check(disc: Disc, durations: [TimeInterval], format: Wireformat = .pcm) -> UploadSpace {
        check(disc: disc, tracks: durations.map { ($0, format) })
    }

    /// Wie `check(disc:durations:format:)` für Titel in verschiedenen Formaten.
    public static func check(disc: Disc, tracks: [(duration: TimeInterval, format: Wireformat)]) -> UploadSpace {
        let freeTracks = max(0, maxTracks - disc.trackCount)
        if tracks.count > freeTracks { return .tooManyTracks(free: freeTracks) }
        // Auf ganze Sound Groups gerundet, wie bei der Übertragung.
        let needed = tracks.reduce(0) { $0 + $1.format.discSeconds(forDuration: $1.duration) }
        let left = disc.leftSeconds
        return needed <= left ? .fits : .notEnoughTime(missing: needed - left)
    }

    public var message: String? {
        switch self {
        case .fits:
            return nil
        case .notEnoughTime(let missing):
            let seconds = Int(missing.rounded(.up))
            let time = "\(seconds / 60):\(String(format: "%02d", seconds % 60))"
            return String(localized: "Auf der Disc fehlen \(time) Minuten Platz.", bundle: .module)
        case .tooManyTracks(let free):
            return String(localized: "Auf die Disc passen nur noch \(free) Titel (höchstens \(Self.maxTracks)).", bundle: .module)
        }
    }
}

/// Platz für Titelnamen, der beim Übertragen mehrerer Titel nach und nach verbraucht wird.
/// Wie in convertAndUpload werden zu lange Namen gekürzt, statt die Übertragung abzubrechen.
public struct TitleBudget: Sendable {
    /// Verbleibende Zeichen (Zellen × 7) für halbbreite und vollbreite Titel.
    public private(set) var halfWidth: Int
    public private(set) var fullWidth: Int

    public init(disc: Disc) {
        (halfWidth, fullWidth) = TitleLimits.remainingCharacters(for: disc)
    }

    public init(halfWidth: Int, fullWidth: Int) {
        self.halfWidth = halfWidth
        self.fullWidth = fullWidth
    }

    /// Kürzt die (bereinigten) Titel auf den verbleibenden Platz und zieht ihn ab.
    public mutating func fit(_ title: String, fullWidthTitle: String = "") -> (title: String, fullWidthTitle: String) {
        func fixLength(_ length: Int) -> Int { max(Int((Double(length) / 7).rounded(.up)) * 7, 7) }

        var half = TitleSanitizer.halfWidth(title)
        if half.count > TitleLimits.maxHalfWidthLength { half = String(half.prefix(TitleLimits.maxHalfWidthLength)) }
        while TitleSanitizer.halfWidthLength(half) > halfWidth, !half.isEmpty {
            half.removeLast()
        }
        halfWidth -= fixLength(TitleSanitizer.halfWidthLength(half))

        var full = fullWidthTitle.isEmpty ? "" : TitleSanitizer.fullWidth(fullWidthTitle)
        if !full.isEmpty {
            let limit = min(full.utf16.count * 2, fullWidth, TitleLimits.maxFullWidthLength * 2) / 2
            while full.utf16.count > limit, !full.isEmpty { full.removeLast() }
            fullWidth -= fixLength(full.utf16.count * 2)
        }
        halfWidth = max(halfWidth, 0)
        fullWidth = max(fullWidth, 0)
        return (half, full)
    }
}

/// Eine offene Übertragungssitzung für einen oder mehrere Titel.
///
/// Ein begonnener Titel wird immer zu Ende übertragen: Das Gerät wartet nach der Ankündigung
/// (Befehl 28 mit Frames und Bytes) auf alle Daten und auf die Bestätigung; einen Befehl, der
/// das abbricht, kennt NetMD nicht. Abbrechen geht deshalb nur zwischen zwei Titeln (wie in
/// Web MiniDisc Pro).
public struct UploadSession: Sendable {
    public let interface: NetMDInterface
    private var session: MDSession?

    private init(interface: NetMDInterface, session: MDSession) {
        self.interface = interface
        self.session = session
    }

    /// Entspricht `prepareUpload`: Gerät vorbereiten und gesicherte Sitzung öffnen.
    public static func begin(on interface: NetMDInterface) async throws -> UploadSession {
        try await interface.prepareDownload()
        do {
            return UploadSession(interface: interface, session: try await MDSession.start(on: interface))
        } catch {
            // Die Sitzung kann schon offen sein (z. B. wenn das Gerät die Schlüssel ablehnt).
            await interface.endStaleSecureSession()
            try? await interface.release()
            throw error
        }
    }

    /// Entspricht `upload`: einen Titel übertragen, benennen und bestätigen. Läuft auch dann
    /// zu Ende, wenn die aufrufende Task abgebrochen wird.
    public func upload(
        _ track: MDTrack,
        progress: (@Sendable (_ written: Int, _ total: Int) -> Void)? = nil
    ) async throws -> DownloadResult {
        guard let session else { throw NetMDError.rejected("Die Übertragung ist schon beendet.") }
        return try await Task.detached {
            try await session.download(track, progress: progress)
        }.value
    }

    /// Entspricht `finalizeUpload`: Sitzung schließen und das Gerät freigeben.
    public mutating func end() async throws {
        guard var session else { return }
        self.session = nil
        try await session.close()
        try await interface.release()
    }

    /// Nach einem Fehler: Sitzung und Gerät so gut es geht freigeben.
    public mutating func abandon() async {
        guard var session else { return }
        self.session = nil
        try? await session.close()
        try? await interface.release()
    }
}

/// Ablauf einer Übertragung mehrerer Titel, wie `convertAndUpload` in Web MiniDisc Pro, aber
/// ohne feste Liste: Die Titel kommen nacheinander aus `next`, so dass sich während der
/// Übertragung weitere anhängen oder die übrigen abbrechen lassen.
public enum UploadBatch {
    /// Ein Titel, der übertragen werden soll.
    public struct Job: Sendable, Identifiable {
        public let id: UUID
        public var title: String
        public var fullWidthTitle: String
        /// Format der Daten, die `prepare` liefert: `pcm` für SP, `lp2` oder `lp4`.
        public var format: Wireformat

        public init(id: UUID = UUID(), title: String, fullWidthTitle: String = "", format: Wireformat = .pcm) {
            self.id = id
            self.title = title
            self.fullWidthTitle = fullWidthTitle
            self.format = format
        }
    }

    public enum Event: Sendable, Equatable {
        /// Audiodaten werden aufbereitet (dekodiert, für LP auch kodiert).
        case preparing(UUID)
        /// Anteil der übertragenen Bytes, 0…1.
        case transferring(UUID, fraction: Double)
        /// Alle Daten sind beim Gerät; es schreibt und bestätigt den Titel.
        case finishing(UUID)
        /// Fertig. `track` ist der neue Titel, wie er auf der Disc steht.
        case done(UUID, track: DiscTrack)
        /// Dieser Titel wurde nicht übertragen; die übrigen laufen weiter.
        case failed(UUID, message: String)
        /// Abgebrochen, bevor die Übertragung dieses Titels begann (beim Aufbereiten oder
        /// danach); danach endet die Übertragung.
        case cancelled(UUID)
    }

    /// Überträgt Titel, bis `next` `nil` liefert, und gibt das Gerät danach wieder frei.
    ///
    /// Während ein Titel übertragen wird, wird der nächste schon aufbereitet. Bei LP2/LP4, wo
    /// das Kodieren Zeit kostet, wartet das Gerät so kaum.
    ///
    /// - Parameters:
    ///   - disc: Inhalt der Disc vor der Übertragung (für Platz und Titelnamen).
    ///   - next: Der nächste Titel oder `nil`, wenn keiner mehr kommt (oder abgebrochen wurde).
    ///     Darf warten, bis einer kommt. Wird gefragt, sobald der vorige aufbereitet ist, also vor
    ///     dessen Übertragung; mit `nextIfReady` erst nach dessen Übertragung.
    ///   - nextIfReady: Der nächste Titel, aber nur, wenn er schon bereitsteht, ohne zu warten.
    ///     Mit Angabe fragt die Übertragung vor einem Titel nur hier nach dem nächsten; steht
    ///     noch keiner bereit, fragt sie `next` erst nach dessen Übertragung. So geht ein fertiger
    ///     Titel gleich auf die Disc, statt auf einen zu warten, der noch eingelesen wird.
    ///   - prepare: Liefert die Audiodaten im Format des Titels. Läuft in einer eigenen Task,
    ///     parallel zur Übertragung des vorigen Titels. Ein Fehler betrifft nur diesen Titel;
    ///     `CancellationError` beendet die Übertragung.
    ///   - events: Fortschritt für die Anzeige. Wird aus beliebigen Tasks aufgerufen.
    ///   - currentTitles: Der Name des Titels, direkt bevor er übertragen wird. So lässt er sich
    ///     noch ändern, während der Titel aufbereitet wird. Ohne Angabe gilt der Name des Jobs.
    ///   - shouldTransfer: Gefragt, sobald die Daten eines Titels bereitliegen und bevor seine
    ///     Übertragung beginnt. `false` bricht ab wie `CancellationError` beim Aufbereiten: Der
    ///     Titel wird nicht übertragen, die Übertragung endet. So überträgt ein Abbruch keinen
    ///     Titel mehr, der schon während des vorigen fertig aufbereitet wurde.
    /// - Returns: Die übertragenen Titel.
    /// - Throws: Fehler des Geräts. Gerät und Sitzung sind dann bereits freigegeben, ein Titel
    ///   in Vorbereitung ist abgebrochen.
    @discardableResult
    public static func run(
        on interface: NetMDInterface,
        disc: Disc,
        next: @Sendable () async -> Job?,
        nextIfReady: (@Sendable () async -> Job?)? = nil,
        prepare: @escaping @Sendable (Job) async throws -> Data,
        events: @escaping @Sendable (Event) -> Void,
        currentTitles: @Sendable (Job) async -> (title: String, fullWidthTitle: String) = { ($0.title, $0.fullWidthTitle) },
        shouldTransfer: @Sendable (Job) async -> Bool = { _ in true }
    ) async throws -> [DiscTrack] {
        var budget = TitleBudget(disc: disc)
        var leftSeconds = disc.leftSeconds
        var freeTracks = max(0, UploadSpace.maxTracks - disc.trackCount)
        var uploaded: [DiscTrack] = []
        var session = try await UploadSession.begin(on: interface)

        /// Holt den nächsten Titel und beginnt, ihn aufzubereiten. `waiting: false` fragt nur
        /// `nextIfReady`, wenn es angegeben ist.
        func startNext(waiting: Bool = true) async -> (job: Job, data: Task<Data, Error>)? {
            let job: Job?
            if !waiting, let nextIfReady {
                job = await nextIfReady()
            } else {
                job = await next()
            }
            guard let job else { return nil }
            events(.preparing(job.id))
            return (job, Task { try await prepare(job) })
        }

        /// Überträgt einen fertig aufbereiteten Titel, wenn Platz ist; sonst meldet es den Fehler
        /// dieses Titels.
        func transfer(_ job: Job, _ data: Data) async throws {
            let track = MDTrack(title: "", format: job.format, data: data)
            guard freeTracks > 0 else {
                events(.failed(job.id, message: UploadSpace.tooManyTracks(free: 0).message ?? ""))
                return
            }
            guard track.discSeconds <= leftSeconds else {
                let message = UploadSpace.notEnoughTime(missing: track.discSeconds - leftSeconds).message ?? ""
                events(.failed(job.id, message: message))
                return
            }

            let wanted = await currentTitles(job)
            let (title, fullWidthTitle) = budget.fit(wanted.title, fullWidthTitle: wanted.fullWidthTitle)
            let named = MDTrack(title: title, fullWidthTitle: fullWidthTitle, format: job.format, data: data)
            events(.transferring(job.id, fraction: 0))
            let id = job.id
            let result = try await session.upload(named) { written, total in
                if written >= total {
                    events(.finishing(id))
                } else {
                    events(.transferring(id, fraction: Double(written) / Double(total)))
                }
            }
            leftSeconds -= track.discSeconds
            freeTracks -= 1
            let discTrack = DiscTrack(
                index: result.track, title: title, fullWidthTitle: fullWidthTitle,
                duration: Int((track.duration * Double(framesPerSecond)).rounded()),
                encoding: job.format.trackEncoding, channels: .stereo, flags: .unprotected
            )
            uploaded.append(discTrack)
            events(.done(job.id, track: discTrack))
        }

        var pending = await startNext()
        do {
            while let (job, preparation) = pending {
                let data: Data
                do {
                    data = try await preparation.value
                } catch is CancellationError {
                    events(.cancelled(job.id))
                    pending = nil
                    break
                } catch {
                    events(.failed(job.id, message: error.localizedDescription))
                    pending = await startNext()
                    continue
                }
                // Abgebrochen, während der vorige Titel übertragen wurde: Die Daten liegen schon
                // bereit, werden aber nicht mehr übertragen.
                guard await shouldTransfer(job) else {
                    events(.cancelled(job.id))
                    pending = nil
                    break
                }
                // Den nächsten schon aufbereiten, während dieser übertragen wird. Mit `nextIfReady`
                // nur einen, der schon bereitsteht; auf einen, der erst noch kommt, wartet die
                // Übertragung erst nach diesem Titel.
                pending = await startNext(waiting: false)
                let askAfterwards = pending == nil && nextIfReady != nil
                try await transfer(job, data)
                if askAfterwards {
                    pending = await startNext()
                }
            }
            try await session.end()
        } catch {
            pending?.data.cancel()
            await session.abandon()
            throw error
        }
        return uploaded
    }
}

extension Wireformat {
    /// Format, in dem das Gerät den Titel ablegt und meldet.
    public var trackEncoding: TrackEncoding {
        switch discFormat {
        case .lp2: return .lp2
        case .lp4: return .lp4
        case .spMono, .spStereo: return .sp
        }
    }
}

extension DiscTrack {
    /// Belegter Platz auf der Disc in Frames SP-Zeit: LP2 braucht die Hälfte, LP4 ein Viertel
    /// der Spielzeit.
    public var discFrames: Int {
        switch encoding {
        case .lp2: return (duration + 1) / 2
        case .lp4: return (duration + 3) / 4
        default: return duration
        }
    }
}

extension Disc {
    /// Die Disc mit einem neu übertragenen Titel am Ende (ohne Gruppe), bevor sie neu
    /// eingelesen ist. Die Zeiten sind geschätzt; das Gerät rundet den Platz noch auf.
    public func appendingTrack(_ track: DiscTrack) -> Disc {
        var disc = self
        var appended = track
        appended.index = trackCount
        disc.groups.append(DiscGroup(index: disc.groups.count, title: nil, fullWidthTitle: nil, tracks: [appended]))
        disc.trackCount += 1
        // Wie der MZ-N707: Die belegte Zeit ist die Summe der Spielzeiten, die freie Zeit wird in
        // SP gezählt (ein LP2-Titel mit 45 s: belegt +45 s, frei etwa −23 s).
        disc.usedFrames += track.duration
        disc.leftFrames = max(0, disc.leftFrames - track.discFrames)
        return disc.withLayout(layout)
    }
}
