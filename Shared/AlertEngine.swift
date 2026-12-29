import Foundation

enum AlertKind: String, Codable, CaseIterable, Identifiable, Sendable, CodingKeyRepresentable {
    case urgentLow, low, high, veryHigh, fallingFast, risingFast

    var id: String { rawValue }

    var title: String {
        switch self {
        case .urgentLow: "Urgent low"
        case .low: "Low"
        case .high: "High"
        case .veryHigh: "Very high"
        case .fallingFast: "Falling fast"
        case .risingFast: "Rising fast"
        }
    }

    /// Low-side and high-side alerts have separate snooze lengths.
    var isLowSide: Bool { self == .urgentLow || self == .low || self == .fallingFast }

    /// What one snooze silences. A milder snooze never covers the more serious
    /// alert, so urgent low and very high still sound if things get worse.
    var silencedBySnooze: [AlertKind] {
        switch self {
        case .urgentLow: [.urgentLow, .low, .fallingFast]
        case .low: [.low, .fallingFast]
        case .veryHigh: [.veryHigh, .high, .risingFast]
        case .high: [.high, .risingFast]
        case .fallingFast: [.fallingFast]
        case .risingFast: [.risingFast]
        }
    }

    var canBeCritical: Bool { self == .urgentLow || self == .low || self == .veryHigh }
}

struct AlertStyle: Codable, Equatable, Sendable {
    var soundID: String
    var speaks = false
    /// Sound through silent mode and Focus.
    var critical = false

    static func standard(_ kind: AlertKind) -> AlertStyle {
        switch kind {
        case .urgentLow: AlertStyle(soundID: "beacon", critical: true)
        case .low: AlertStyle(soundID: "signal")
        case .high: AlertStyle(soundID: "chimes")
        case .veryHigh: AlertStyle(soundID: "updraft")
        case .fallingFast: AlertStyle(soundID: "skylark")
        case .risingFast: AlertStyle(soundID: "lantern")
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
    var veryHigh = 300

    // Urgent low has no off switch on purpose.
    var lowEnabled = true
    var highEnabled = true
    var veryHighEnabled = true
    var fallingFastEnabled = true
    var risingFastEnabled = false

    var lowRepeatMinutes = 15
    var highRepeatMinutes = 60
    var veryHighRepeatMinutes = 30

    var lowSnoozeMinutes = 15
    var highSnoozeMinutes = 15

    var noDataEnabled = true
    var noDataMinutes = 20

    var styles: [AlertKind: AlertStyle] = [:]

    /// Keeps the app awake in the background so it can check every five minutes.
    var keepAwake = true

    func style(_ kind: AlertKind) -> AlertStyle { styles[kind] ?? .standard(kind) }

    func snoozeMinutes(_ kind: AlertKind) -> Int {
        kind.isLowSide ? lowSnoozeMinutes : highSnoozeMinutes
    }

    func zone(_ value: Int) -> GlucoseZone {
        if value <= urgentLow { return .urgentLow }
        if value <= low { return .low }
        if value >= veryHigh { return .veryHigh }
        if value >= high { return .high }
        return .inRange
    }

    func repeatInterval(_ kind: AlertKind) -> TimeInterval {
        switch kind {
        case .urgentLow: 5 * 60
        case .low: Double(lowRepeatMinutes) * 60
        case .high: Double(highRepeatMinutes) * 60
        case .veryHigh: Double(veryHighRepeatMinutes) * 60
        case .fallingFast, .risingFast: 30 * 60
        }
    }

    /// Fills in anything an older version didn't save, so an app update can never
    /// quietly reset the alert levels to their defaults.
    static func decoded(from data: Data) -> AlertSettings {
        let fallback = AlertSettings()
        guard let saved = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let base = try? JSONEncoder().encode(fallback),
              var merged = try? JSONSerialization.jsonObject(with: base) as? [String: Any]
        else { return fallback }
        merged.merge(saved) { _, saved in saved }
        guard let combined = try? JSONSerialization.data(withJSONObject: merged) else { return fallback }
        return (try? JSONDecoder().decode(AlertSettings.self, from: combined)) ?? fallback
    }
}

struct AlertState: Codable, Equatable, Sendable {
    var lastFired: [AlertKind: Date] = [:]
    var snoozedUntil: [AlertKind: Date] = [:]
    var snoozedAt: [AlertKind: Date] = [:]
    /// The last reading that was clearly back in range. Older snoozes no longer apply.
    var recoveredAt: [AlertKind: Date] = [:]

    mutating func clear(_ kind: AlertKind) {
        lastFired[kind] = nil
        snoozedUntil[kind] = nil
        snoozedAt[kind] = nil
    }

    mutating func recover(_ kind: AlertKind, at date: Date) {
        clear(kind)
        recoveredAt[kind] = date
    }

    func snoozeEnd(_ kind: AlertKind, now: Date) -> Date? {
        snoozedUntil[kind].flatMap { $0 > now ? $0 : nil }
    }
}

/// Pure decision logic with no clocks, network or UI, so the tests can cover it.
enum AlertEngine {
    /// Conditions true right now, most serious first.
    static func active(_ reading: GlucoseReading, settings: AlertSettings) -> [AlertKind] {
        if reading.value <= settings.urgentLow { return [.urgentLow] }
        if settings.veryHighEnabled, reading.value >= settings.veryHigh { return [.veryHigh] }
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
                         state: inout AlertState,
                         partners: [PartnerSnooze] = []) -> AlertKind? {
        // Old numbers never trigger glucose alerts. The no-data warning covers that case.
        guard !reading.isStale(at: now) else { return nil }

        // Forget past alerts and snoozes once glucose has clearly recovered, so the
        // next episode alerts at once. The margins stop chatter right at a threshold.
        if reading.value > settings.urgentLow + 5 { state.recover(.urgentLow, at: reading.date) }
        if reading.value > settings.low + 5 { state.recover(.low, at: reading.date) }
        if reading.value < settings.high - 10 { state.recover(.high, at: reading.date) }
        if reading.value < settings.veryHigh - 10 { state.recover(.veryHigh, at: reading.date) }
        if !reading.trend.isFallingFast { state.lastFired[.fallingFast] = nil }
        if !reading.trend.isRisingFast { state.lastFired[.risingFast] = nil }

        for kind in active(reading, settings: settings) {
            if state.snoozeEnd(kind, now: now) != nil { continue }
            if partnerSnooze(kind, in: partners, state: state, now: now) != nil { continue }
            if let last = state.lastFired[kind],
               now.timeIntervalSince(last) < settings.repeatInterval(kind) { continue }
            state.lastFired[kind] = now
            // Easing from urgent low to low, or very high to high, isn't news.
            if kind == .urgentLow { state.lastFired[.low] = now }
            if kind == .veryHigh { state.lastFired[.high] = now }
            return kind
        }
        return nil
    }

    static func snooze(_ kind: AlertKind, now: Date, settings: AlertSettings, state: inout AlertState) {
        let end = now.addingTimeInterval(Double(settings.snoozeMinutes(kind)) * 60)
        for silenced in kind.silencedBySnooze {
            state.snoozedUntil[silenced] = end
            state.snoozedAt[silenced] = now
            // If it's still active when the snooze ends, alert again straight away.
            state.lastFired[silenced] = nil
        }
    }

    static func endSnooze(_ kind: AlertKind, state: inout AlertState) {
        for silenced in kind.silencedBySnooze {
            state.snoozedUntil[silenced] = nil
            state.snoozedAt[silenced] = nil
        }
    }

    /// What the voice says. The number comes first so it's heard even half asleep.
    static func spokenText(_ kind: AlertKind, _ reading: GlucoseReading, unit: GlucoseUnit) -> String {
        let number = switch reading.value {
        case ..<40: "Glucose below \(unit.threshold(40))"
        case 401...: "Glucose above \(unit.threshold(400))"
        default: "Glucose \(unit.threshold(reading.value))"
        }
        let trend = reading.trend.symbolName == nil ? "" : " \(reading.trend.words.capitalized)."
        return "\(number). \(kind.title).\(trend)"
    }

    /// Seconds until the next check. Dexcom publishes about every five minutes.
    static func nextCheck(after latest: GlucoseReading?, now: Date) -> TimeInterval {
        guard let latest else { return 60 }
        let untilExpected = latest.date.addingTimeInterval(5 * 60 + 15).timeIntervalSince(now)
        if untilExpected > 0 { return min(max(untilExpected, 10), 315) }
        return latest.age(at: now) < 30 * 60 ? 45 : 120
    }
}
