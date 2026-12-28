import Foundation

/// Direction arrows as Dexcom Share names them.
enum Trend: String, Codable, Sendable, CaseIterable {
    case unknown = "None"
    case doubleUp = "DoubleUp"
    case singleUp = "SingleUp"
    case fortyFiveUp = "FortyFiveUp"
    case flat = "Flat"
    case fortyFiveDown = "FortyFiveDown"
    case singleDown = "SingleDown"
    case doubleDown = "DoubleDown"
    case notComputable = "NotComputable"
    case rateOutOfRange = "RateOutOfRange"

    /// Older servers send a number instead of a name.
    init(code: Int) {
        let ordered: [Trend] = [.unknown, .doubleUp, .singleUp, .fortyFiveUp, .flat,
                                .fortyFiveDown, .singleDown, .doubleDown,
                                .notComputable, .rateOutOfRange]
        self = ordered.indices.contains(code) ? ordered[code] : .unknown
    }

    var symbolName: String? {
        switch self {
        case .doubleUp, .singleUp: "arrow.up"
        case .fortyFiveUp: "arrow.up.right"
        case .flat: "arrow.right"
        case .fortyFiveDown: "arrow.down.right"
        case .singleDown, .doubleDown: "arrow.down"
        case .unknown, .notComputable, .rateOutOfRange: nil
        }
    }

    var isDouble: Bool { self == .doubleUp || self == .doubleDown }
    var isFallingFast: Bool { self == .singleDown || self == .doubleDown }
    var isRisingFast: Bool { self == .singleUp || self == .doubleUp }

    var words: String {
        switch self {
        case .doubleUp: "rising very fast"
        case .singleUp: "rising fast"
        case .fortyFiveUp: "rising"
        case .flat: "steady"
        case .fortyFiveDown: "falling"
        case .singleDown: "falling fast"
        case .doubleDown: "falling very fast"
        case .unknown, .notComputable, .rateOutOfRange: "no trend"
        }
    }
}

struct GlucoseReading: Codable, Hashable, Identifiable, Sendable {
    /// Always mg/dL. Converted only for display.
    let value: Int
    let trend: Trend
    let date: Date

    var id: Date { date }

    func age(at now: Date) -> TimeInterval { max(0, now.timeIntervalSince(date)) }

    /// After this long, a number must never be presented as current.
    static let staleAfter: TimeInterval = 15 * 60

    /// Readings come every five minutes, so after six the next one is overdue.
    static let overdueAfter: TimeInterval = 6 * 60

    func isOverdue(at now: Date) -> Bool { age(at: now) > Self.overdueAfter }

    func isStale(at now: Date) -> Bool { age(at: now) > Self.staleAfter }
}

enum GlucoseUnit: String, Codable, CaseIterable, Identifiable, Sendable {
    case mgdl = "mg/dL"
    case mmol = "mmol/L"

    var id: String { rawValue }

    /// Dexcom sensors report 40 to 400. Outside that they say LOW or HIGH.
    func string(_ mgdl: Int) -> String {
        if mgdl < 40 { return "LOW" }
        if mgdl > 400 { return "HIGH" }
        return threshold(mgdl)
    }

    func threshold(_ mgdl: Int) -> String {
        switch self {
        case .mgdl: String(mgdl)
        case .mmol: String(format: "%.1f", Double(mgdl) / 18.0)
        }
    }

    func delta(_ mgdl: Int) -> String {
        let sign = mgdl > 0 ? "+" : (mgdl < 0 ? "−" : "±")
        switch self {
        case .mgdl: return sign + String(abs(mgdl))
        case .mmol: return sign + String(format: "%.1f", Double(abs(mgdl)) / 18.0)
        }
    }

    func plot(_ mgdl: Int) -> Double {
        self == .mgdl ? Double(mgdl) : Double(mgdl) / 18.0
    }
}

enum GlucoseZone: String, Sendable {
    case urgentLow = "Urgent low"
    case low = "Low"
    case inRange = "In range"
    case high = "High"
    case veryHigh = "Very high"
}

extension Array where Element == GlucoseReading {
    /// Oldest first, one entry per timestamp.
    func merged(with other: [GlucoseReading], keepingDays days: Int, now: Date = .now) -> [GlucoseReading] {
        let cutoff = now.addingTimeInterval(-Double(days) * 86_400)
        var byTime: [Date: GlucoseReading] = [:]
        for reading in self + other where reading.date >= cutoff {
            byTime[reading.date] = reading
        }
        return byTime.values.sorted { $0.date < $1.date }
    }

    /// Change since the previous reading, only when the two are truly consecutive.
    var latestDelta: Int? {
        guard count >= 2 else { return nil }
        let last = self[count - 1], previous = self[count - 2]
        guard last.date.timeIntervalSince(previous.date) < 7 * 60 else { return nil }
        return last.value - previous.value
    }
}
