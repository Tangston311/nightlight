import Foundation
import UserNotifications

/// Local notifications, including the no-data warning.
final class Notifier: NSObject, UNUserNotificationCenterDelegate {
    static let shared = Notifier()

    private let center = UNUserNotificationCenter.current()
    private let noDataIDs = ["no-data-1", "no-data-2", "no-data-3"]

    func install() {
        center.delegate = self
        updateSnoozeActions(SharedStore.settings)
    }

    /// The Snooze button on each notification shows the length chosen in Settings.
    func updateSnoozeActions(_ settings: AlertSettings) {
        func category(_ id: String, _ minutes: Int) -> UNNotificationCategory {
            let action = UNNotificationAction(identifier: "snooze", title: "Snooze \(minutes) minutes",
                                              icon: UNNotificationActionIcon(systemImageName: "moon.zzz.fill"))
            return UNNotificationCategory(identifier: id, actions: [action], intentIdentifiers: [])
        }
        center.setNotificationCategories([category("low-side", settings.lowSnoozeMinutes),
                                          category("high-side", settings.highSnoozeMinutes)])
    }

    func requestPermission() async -> Bool {
        let allowed = (try? await center.requestAuthorization(options: [.alert, .sound, .badge])) ?? false
        // Shows a second prompt only in builds that Apple has approved for critical alerts.
        _ = try? await center.requestAuthorization(options: [.alert, .sound, .badge, .criticalAlert])
        return allowed
    }

    func criticalAllowed() async -> Bool {
        await center.notificationSettings().criticalAlertSetting == .enabled
    }

    func isAllowed() async -> Bool {
        let settings = await center.notificationSettings()
        return settings.authorizationStatus == .authorized && settings.soundSetting == .enabled
    }

    func post(_ kind: AlertKind, reading: GlucoseReading, settings: AlertSettings,
              fileName: String?, critical: Bool, testDelay: TimeInterval? = nil) {
        let content = UNMutableNotificationContent()
        let person = settings.displayName.isEmpty ? "" : "\(settings.displayName): "
        content.title = "\(testDelay == nil ? "" : "Test: ")\(person)\(kind.title), \(settings.unit.string(reading.value))"
        content.body = "\(reading.trend.words.capitalized) at \(reading.date.formatted(date: .omitted, time: .shortened))."
        let name = fileName.map { UNNotificationSoundName($0) }
        if critical {
            content.sound = name.map { .criticalSoundNamed($0, withAudioVolume: 1) } ?? .defaultCritical
            content.interruptionLevel = .critical
        } else {
            content.sound = name.map { UNNotificationSound(named: $0) } ?? .default
            content.interruptionLevel = .timeSensitive
        }
        content.relevanceScore = kind == .urgentLow ? 1 : 0.8
        content.threadIdentifier = "glucose"
        content.categoryIdentifier = kind.isLowSide ? "low-side" : "high-side"
        // A test carries no kind, so snoozing it can't silence real alerts.
        if testDelay == nil { content.userInfo = ["kind": kind.rawValue] }
        let trigger = testDelay.map { UNTimeIntervalNotificationTrigger(timeInterval: $0, repeats: false) }
        // A new identifier each time, so a repeat always makes a sound.
        center.add(UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: trigger))
    }

    /// Removes glucose alerts already on screen, once they've been dealt with.
    func clearGlucoseAlerts() {
        Task {
            let ids = await center.deliveredNotifications()
                .filter { $0.request.content.threadIdentifier == "glucose" }
                .map(\.request.identifier)
            center.removeDeliveredNotifications(withIdentifiers: ids)
        }
    }

    func postSignInProblem() {
        let content = UNMutableNotificationContent()
        content.title = "Nightlight has stopped checking"
        content.body = "Dexcom rejected the saved sign-in. Open the app to fix it, and use Dexcom Follow until then."
        content.sound = .default
        content.interruptionLevel = .timeSensitive
        center.add(UNNotificationRequest(identifier: "sign-in", content: content, trigger: nil))
    }

    // MARK: No-data warning

    func armNoData(since date: Date, minutes: Int) {
        disarmNoData()
        for (id, extra) in zip(noDataIDs, [0, 30, 90]) {
            let total = minutes + extra
            let delay = date.addingTimeInterval(Double(total) * 60).timeIntervalSinceNow
            guard delay > 1 else { continue }
            let content = UNMutableNotificationContent()
            content.title = "No glucose data for \(total) minutes"
            content.body = "Alerts can't work without it. Check Dexcom Follow and the sharing phone."
            content.sound = .default
            content.interruptionLevel = .timeSensitive
            content.threadIdentifier = "no-data"
            let trigger = UNTimeIntervalNotificationTrigger(timeInterval: delay, repeats: false)
            center.add(UNNotificationRequest(identifier: id, content: content, trigger: trigger))
        }
    }

    func disarmNoData() {
        center.removePendingNotificationRequests(withIdentifiers: noDataIDs)
        center.removeDeliveredNotifications(withIdentifiers: noDataIDs)
    }

    // MARK: Delegate

    func userNotificationCenter(_ center: UNUserNotificationCenter,
                                willPresent notification: UNNotification,
                                withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .list, .sound])
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter,
                                didReceive response: UNNotificationResponse,
                                withCompletionHandler completionHandler: @escaping () -> Void) {
        let raw = response.notification.request.content.userInfo["kind"] as? String
        let kind = raw.flatMap(AlertKind.init(rawValue:))
        let action = response.actionIdentifier
        Task { @MainActor in
            if let kind {
                if action == "snooze" { Monitor.shared.snooze(kind) }
            }
            completionHandler()
        }
    }
}
