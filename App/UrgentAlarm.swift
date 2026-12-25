import ActivityKit
import AlarmKit
import SwiftUI

nonisolated struct GlucoseAlarmMetadata: AlarmMetadata {}

/// A system alarm, like the Clock app's. It sounds through silent mode and Focus.
enum UrgentAlarm {
    /// One fixed ID, so a repeat replaces the previous alarm instead of stacking.
    private static let id = UUID(uuidString: "6F1C2C1E-6E0B-4C0B-9B6E-2A4C7D1F9A35")!

    static var isAllowed: Bool { AlarmManager.shared.authorizationState == .authorized }

    static func requestPermission() async -> Bool {
        (try? await AlarmManager.shared.requestAuthorization()) == .authorized
    }

    static func sound(title: String, after seconds: TimeInterval = 3) async {
        guard isAllowed else { return }
        stop()
        let alert = AlarmPresentation.Alert(title: LocalizedStringResource(stringLiteral: title),
                                            secondaryButton: nil,
                                            secondaryButtonBehavior: nil)
        let attributes = AlarmAttributes(presentation: AlarmPresentation(alert: alert),
                                         metadata: GlucoseAlarmMetadata(),
                                         tintColor: GlucoseZone.urgentLow.color)
        let configuration = AlarmManager.AlarmConfiguration<GlucoseAlarmMetadata>.alarm(
            schedule: .fixed(Date(timeIntervalSinceNow: seconds)),
            attributes: attributes)
        // The regular notification has already been sent, so a failure here isn't silent.
        _ = try? await AlarmManager.shared.schedule(id: id, configuration: configuration)
    }

    static func stop() {
        // Stop ends a sounding alarm and cancel removes a pending one.
        try? AlarmManager.shared.stop(id: id)
        try? AlarmManager.shared.cancel(id: id)
    }
}
