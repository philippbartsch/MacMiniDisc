import AppKit
import UserNotifications

/// Mitteilungen, wenn die Warteschlange fertig ist oder ein Fehler auftritt. Ist das Fenster
/// vorn, landen sie nur in der Mitteilungszentrale; das Fenster zeigt das Ergebnis ja schon.
@MainActor
final class Notifier: NSObject, UNUserNotificationCenterDelegate {
    static let shared = Notifier()

    var isEnabled: Bool {
        UserDefaults.standard.object(forKey: SettingsKey.notifications) as? Bool ?? true
    }

    func setUp() {
        UNUserNotificationCenter.current().delegate = self
    }

    /// Fragt beim ersten Mal nach der Erlaubnis, falls Mitteilungen eingeschaltet sind.
    func requestAuthorizationIfNeeded() async {
        guard isEnabled else { return }
        let center = UNUserNotificationCenter.current()
        guard await center.notificationSettings().authorizationStatus == .notDetermined else { return }
        do {
            let granted = try await center.requestAuthorization(options: [.alert, .sound])
            appLog.info("Mitteilungen erlaubt: \(granted, privacy: .public)")
        } catch {
            appLog.error("Mitteilungen: \(error.localizedDescription, privacy: .public)")
        }
    }

    func authorizationStatus() async -> UNAuthorizationStatus {
        await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
    }

    /// Meldet das Ende einer Übertragung. Hat der Nutzer selbst abgebrochen und ging nichts
    /// schief, bleibt es still.
    func uploadsFinished(_ summary: UploadQueue.RunSummary, error: Error?, discTitle: String?, stillWaiting: Int = 0) {
        let discName = discTitle.flatMap { $0.isEmpty ? nil : $0 }
        let done = summary.done.count
        let title: String
        // Ganze Sätze, damit sie sich übersetzen lassen.
        var sentences: [String]
        if let error {
            title = String(localized: "Übertragung abgebrochen")
            sentences = [error.localizedDescription]
            if done == 1 {
                sentences.append(discName.map { String(localized: "1 Titel ist auf „\($0)“.") }
                    ?? String(localized: "1 Titel ist auf die Disc."))
            } else if done > 1 {
                sentences.append(Self.tracksOnDisc(done, discName))
            }
        } else if !summary.failed.isEmpty {
            title = String(localized: "Übertragung mit Fehlern")
            let first = summary.failed.prefix(3).map { String(localized: "„\($0)“") }.joined(separator: ", ")
            let names = summary.failed.count > 3
                ? String(localized: "\(first) und \(summary.failed.count - 3) weitere") : first
            sentences = [String(localized: "\(done) Titel übertragen, nicht übertragen: \(names).")]
        } else if summary.cancelled > 0 || done == 0 {
            return
        } else {
            title = String(localized: "Übertragung fertig")
            if done == 1 {
                let track = summary.done[0]
                sentences = [discName.map { String(localized: "„\(track)“ ist auf „\($0)“.") }
                    ?? String(localized: "„\(track)“ ist auf die Disc.")]
            } else {
                sentences = [Self.tracksOnDisc(done, discName)]
            }
        }
        if stillWaiting > 0 {
            sentences.append(stillWaiting == 1
                ? String(localized: "1 wartet noch auf „Übertragen“.")
                : String(localized: "\(stillWaiting) warten noch auf „Übertragen“."))
        }
        post(title: title, body: sentences.joined(separator: " "))
    }

    /// „3 Titel sind auf ‚Name‘.“ oder „3 Titel sind auf die Disc.“ (mehr als ein Titel).
    private static func tracksOnDisc(_ count: Int, _ discName: String?) -> String {
        if let discName { return String(localized: "\(count) Titel sind auf „\(discName)“.") }
        return String(localized: "\(count) Titel sind auf die Disc.")
    }

    private func post(title: String, body: String) {
        guard isEnabled else { return }
        Task {
            let center = UNUserNotificationCenter.current()
            let status = await center.notificationSettings().authorizationStatus
            guard status == .authorized || status == .provisional else {
                appLog.info("Mitteilung nicht gezeigt (nicht erlaubt): \(title, privacy: .public)")
                return
            }
            let content = UNMutableNotificationContent()
            content.title = title
            content.body = body
            content.sound = .default
            do {
                try await center.add(UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil))
                appLog.info("Mitteilung: \(title, privacy: .public) – \(body, privacy: .public)")
            } catch {
                appLog.error("Mitteilung fehlgeschlagen: \(error.localizedDescription, privacy: .public)")
            }
        }
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        await MainActor.run { NSApp.isActive } ? [.list] : [.banner, .list, .sound]
    }
}
