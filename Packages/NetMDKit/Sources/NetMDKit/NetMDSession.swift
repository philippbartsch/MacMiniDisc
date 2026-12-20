// Serielle Warteschlange für alle Zugriffe auf ein Gerät.
// Entspricht `@asyncMutex` im NetMD-Dienst von Web MiniDisc Pro.

import Foundation

/// Führt Vorgänge strikt nacheinander aus, in der Reihenfolge ihres Eintreffens.
///
/// `NetMDInterface` ist ein Actor, aber Actors sind reentrant: Während eine Methode auf das Gerät
/// wartet, kann schon die nächste beginnen. Die Befehle zweier Aufrufer würden sich dann
/// verschränken, obwohl ein NetMD-Gerät immer nur eine Antwort bereithält. Ein Vorgang über diese
/// Warteschlange (z. B. „Disc einlesen“ oder „Titel umbenennen“) läuft dagegen am Stück.
public actor SerialQueue {
    private var isRunning = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    public init() {}

    /// Läuft gerade ein Vorgang oder wartet einer?
    public var isBusy: Bool { isRunning || !waiters.isEmpty }

    /// Anzahl wartender Vorgänge (für Tests).
    var waiterCount: Int { waiters.count }

    /// Wartet, bis alle vorher eingereihten Vorgänge fertig sind, und führt dann `operation` aus.
    /// Wurde die Aufgabe inzwischen abgebrochen, kommt `CancellationError`, ohne dass
    /// `operation` startet.
    public func run<T: Sendable>(_ operation: @Sendable () async throws -> T) async throws -> T {
        await acquire()
        defer { release() }
        try Task.checkCancellation()
        return try await operation()
    }

    /// Führt `operation` nur aus, wenn gerade nichts läuft oder wartet, sonst `nil`.
    /// Für Abfragen im Leerlauf, die andere Vorgänge nie aufhalten sollen.
    public func runIfIdle<T: Sendable>(_ operation: @Sendable () async throws -> T) async throws -> T? {
        guard !isBusy else { return nil }
        isRunning = true
        defer { release() }
        return try await operation()
    }

    private func acquire() async {
        guard isRunning else {
            isRunning = true
            return
        }
        // `release()` übergibt den Platz direkt, `isRunning` bleibt dabei `true`.
        await withCheckedContinuation { waiters.append($0) }
    }

    private func release() {
        if waiters.isEmpty {
            isRunning = false
        } else {
            waiters.removeFirst().resume()
        }
    }
}

/// Ein verbundenes Gerät mit Warteschlange. Alle Zugriffe der App laufen hierüber.
public final class NetMDSession: Sendable {
    public let interface: NetMDInterface
    private let queue = SerialQueue()

    public init(interface: NetMDInterface) {
        self.interface = interface
    }

    /// Führt einen Vorgang aus, sobald das Gerät frei ist.
    public func perform<T: Sendable>(_ operation: @Sendable (NetMDInterface) async throws -> T) async throws -> T {
        try await queue.run { try await operation(self.interface) }
    }

    /// Führt einen Vorgang nur aus, wenn das Gerät gerade frei ist, sonst `nil`.
    public func performIfIdle<T: Sendable>(_ operation: @Sendable (NetMDInterface) async throws -> T) async throws -> T? {
        try await queue.runIfIdle { try await operation(self.interface) }
    }

    /// Läuft gerade ein Vorgang oder wartet einer?
    public var isBusy: Bool {
        get async { await queue.isBusy }
    }

    public func close() async {
        await interface.device.close()
    }
}
