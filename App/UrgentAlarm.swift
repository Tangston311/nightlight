import ActivityKit
import AlarmKit
import AppIntents
import SwiftUI

nonisolated struct GlucoseAlarmMetadata: AlarmMetadata {}

/// The Snooze button on the system alarm.
struct SnoozeAlarmIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Snooze glucose alarm"
    static let isDiscoverable = false

    @Parameter(title: "Alert") var kind: String

    init() { kind = AlertKind.urgentLow.rawValue }
    init(kind: AlertKind) { self.kind = kind.rawValue }

    func perform() async throws -> some IntentResult {
        if let kind = AlertKind(rawValue: kind) { await Monitor.shared.snooze(kind) }
        return .result()
    }
}

/// A system alarm, like the Clock app's. It sounds through silent mode and Focus,
/// and stands in for critical alerts until Apple approves those for this app.
enum UrgentAlarm {
    /// One fixed ID, so a repeat replaces the previous alarm instead of stacking.
    private static let id = UUID(uuidString: "6F1C2C1E-6E0B-4C0B-9B6E-2A4C7D1F9A35")!

    static var isAllowed: Bool { AlarmManager.shared.authorizationState == .authorized }

    static func requestPermission() async -> Bool {
        (try? await AlarmManager.shared.requestAuthorization()) == .authorized
    }

    static func sound(title: String, kind: AlertKind, fileName: String?,
                      snoozeMinutes: Int, isTest: Bool = false) async {
        guard isAllowed else { return }
        stop()
        let snooze = AlarmButton(text: LocalizedStringResource(stringLiteral: "Snooze \(snoozeMinutes) min"),
                                 textColor: .white, systemImageName: "moon.zzz.fill")
        // A test has no Snooze button, so it can't silence real alerts.
        let alert = AlarmPresentation.Alert(title: LocalizedStringResource(stringLiteral: title),
                                            secondaryButton: isTest ? nil : snooze,
                                            secondaryButtonBehavior: isTest ? nil : .custom)
        let attributes = AlarmAttributes(presentation: AlarmPresentation(alert: alert),
                                         metadata: GlucoseAlarmMetadata(),
                                         tintColor: kind.isLowSide ? GlucoseZone.urgentLow.color : GlucoseZone.veryHigh.color)
        let configuration = AlarmManager.AlarmConfiguration<GlucoseAlarmMetadata>.alarm(
            schedule: .fixed(Date(timeIntervalSinceNow: isTest ? 8 : 3)),
            attributes: attributes,
            secondaryIntent: isTest ? nil : SnoozeAlarmIntent(kind: kind),
            sound: fileName.map { .named($0) } ?? .default)
        // The regular notification has already been sent, so a failure here isn't silent.
        _ = try? await AlarmManager.shared.schedule(id: id, configuration: configuration)
    }

    static func stop() {
        // Stop ends a sounding alarm and cancel removes a pending one.
        try? AlarmManager.shared.stop(id: id)
        try? AlarmManager.shared.cancel(id: id)
    }
}
