import Foundation

enum AlertKind: String, Codable, CaseIterable, Sendable {
    case urgentLow, low, high, fallingFast, risingFast

    var title: String {
        switch self {
        case .urgentLow: "Urgent low"
        case .low: "Low"
        case .high: "High"
        case .fallingFast: "Falling fast"
        case .risingFast: "Rising fast"
        }
    }
}

struct AlertSettings: Codable, Equatable, Sendable {
    var displayName = ""
    var unit: GlucoseUnit = .mgdl

    // Starting points only. Set these with your care team. Stored as mg/dL.
    var urgentLow = 55
    var low = 70
    var high = 250

    // Urgent low has no off switch on purpose.
    var lowEnabled = true
    var highEnabled = true
    var fallingFastEnabled = true
    var risingFastEnabled = false

    var lowRepeatMinutes = 15
    var highRepeatMinutes = 60

    var noDataEnabled = true
    var noDataMinutes = 20

    // Break through silent mode and Focus using a system alarm.
    var alarmForUrgentLow = true
    var alarmForLow = false

    /// Keeps the app awake in the background so it can check every five minutes.
    var keepAwake = true

    func zone(_ value: Int) -> GlucoseZone {
        if value <= urgentLow { return .urgentLow }
        if value <= low { return .low }
        if value >= high { return .high }
        return .inRange
    }

    func repeatInterval(_ kind: AlertKind) -> TimeInterval {
        switch kind {
        case .urgentLow: 5 * 60
        case .low: Double(lowRepeatMinutes) * 60
        case .high: Double(highRepeatMinutes) * 60
        case .fallingFast, .risingFast: 30 * 60
        }
    }
}

struct AlertState: Codable, Equatable, Sendable {
    var lastFired: [AlertKind: Date] = [:]
    var snoozedUntil: [AlertKind: Date] = [:]

    mutating func clear(_ kind: AlertKind) {
        lastFired[kind] = nil
        snoozedUntil[kind] = nil
    }
}

/// Pure decision logic with no clocks, network or UI, so the tests can cover it.
enum AlertEngine {
    /// Conditions true right now, most serious first.
    static func active(_ reading: GlucoseReading, settings: AlertSettings) -> [AlertKind] {
        if reading.value <= settings.urgentLow { return [.urgentLow] }
        var kinds: [AlertKind] = []
        if settings.lowEnabled, reading.value <= settings.low { kinds.append(.low) }
        if settings.highEnabled, reading.value >= settings.high { kinds.append(.high) }
        if settings.fallingFastEnabled, reading.trend.isFallingFast { kinds.append(.fallingFast) }
        if settings.risingFastEnabled, reading.trend.isRisingFast { kinds.append(.risingFast) }
        return kinds
    }

    /// Returns the one alert to sound now, if any, and records it in `state`.
    static func evaluate(_ reading: GlucoseReading,
                         now: Date,
                         settings: AlertSettings,
                         state: inout AlertState) -> AlertKind? {
        // Old numbers never trigger glucose alerts. The no-data warning covers that case.
        guard !reading.isStale(at: now) else { return nil }

        // Forget past alerts and snoozes once glucose has clearly recovered, so the
        // next episode alerts at once. The margins stop chatter right at a threshold.
        if reading.value > settings.urgentLow + 5 { state.clear(.urgentLow) }
        if reading.value > settings.low + 5 { state.clear(.low) }
        if reading.value < settings.high - 10 { state.clear(.high) }
        if !reading.trend.isFallingFast { state.clear(.fallingFast) }
        if !reading.trend.isRisingFast { state.clear(.risingFast) }

        for kind in active(reading, settings: settings) {
            if let until = state.snoozedUntil[kind], until > now { continue }
            if let last = state.lastFired[kind],
               now.timeIntervalSince(last) < settings.repeatInterval(kind) { continue }
            state.lastFired[kind] = now
            return kind
        }
        return nil
    }

    /// Seconds until the next check. Dexcom publishes about every five minutes.
    static func nextCheck(after latest: GlucoseReading?, now: Date) -> TimeInterval {
        guard let latest else { return 60 }
        let untilExpected = latest.date.addingTimeInterval(5 * 60 + 15).timeIntervalSince(now)
        if untilExpected > 0 { return min(max(untilExpected, 10), 315) }
        return latest.age(at: now) < 30 * 60 ? 45 : 120
    }
}
