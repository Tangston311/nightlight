import Foundation
import UserNotifications

/// Local notifications, including the no-data warning.
final class Notifier: NSObject, UNUserNotificationCenterDelegate {
    static let shared = Notifier()

    private let center = UNUserNotificationCenter.current()
    private let noDataIDs = ["no-data-1", "no-data-2", "no-data-3"]

    func install() {
        center.delegate = self
        let half = UNNotificationAction(identifier: "snooze-30", title: "Snooze 30 minutes")
        let hour = UNNotificationAction(identifier: "snooze-60", title: "Snooze 1 hour")
        center.setNotificationCategories([
            UNNotificationCategory(identifier: "urgent", actions: [half], intentIdentifiers: []),
            UNNotificationCategory(identifier: "glucose", actions: [half, hour], intentIdentifiers: []),
        ])
    }

    func requestPermission() async -> Bool {
        (try? await center.requestAuthorization(options: [.alert, .sound, .badge])) ?? false
    }

    func isAllowed() async -> Bool {
        let settings = await center.notificationSettings()
        return settings.authorizationStatus == .authorized && settings.soundSetting == .enabled
    }

    func post(_ kind: AlertKind, reading: GlucoseReading, settings: AlertSettings) {
        let content = UNMutableNotificationContent()
        let name = settings.displayName.isEmpty ? "" : "\(settings.displayName): "
        content.title = "\(name)\(kind.title), \(settings.unit.string(reading.value))"
        content.body = "\(reading.trend.words.capitalized) at \(reading.date.formatted(date: .omitted, time: .shortened))."
        content.sound = .default
        content.interruptionLevel = .timeSensitive
        content.relevanceScore = kind == .urgentLow ? 1 : 0.8
        content.threadIdentifier = "glucose"
        content.categoryIdentifier = kind == .urgentLow ? "urgent" : "glucose"
        content.userInfo = ["kind": kind.rawValue]
        // A new identifier each time, so a repeat always makes a sound.
        center.add(UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil))
    }

    func postSignInProblem() {
        let content = UNMutableNotificationContent()
        content.title = "Nightlight has stopped checking"
        content.body = "Dexcom rejected the saved sign-in. Open the app to fix it, and use Dexcom Follow until then."
        content.sound = .default
        content.interruptionLevel = .timeSensitive
        center.add(UNNotificationRequest(identifier: "sign-in", content: content, trigger: nil))
    }

    func postTest() {
        let content = UNMutableNotificationContent()
        content.title = "Test alert"
        content.body = "If you heard this with the phone locked, alerts can reach you."
        content.sound = .default
        content.interruptionLevel = .timeSensitive
        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: 8, repeats: false)
        center.add(UNNotificationRequest(identifier: "test", content: content, trigger: trigger))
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
                if action == "snooze-30" { Monitor.shared.snooze(kind, minutes: 30) }
                if action == "snooze-60" { Monitor.shared.snooze(kind, minutes: 60) }
            }
            completionHandler()
        }
    }
}
