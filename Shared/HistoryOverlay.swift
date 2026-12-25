import Foundation

enum OverlayPeriod: String, CaseIterable, Identifiable, Sendable {
    case off = "None"
    case day = "Prior day"
    case week = "Prior week"
    case month = "Prior month"

    var id: String { rawValue }

    var days: Int {
        switch self {
        case .off: 0
        case .day: 1
        case .week: 7
        case .month: 30
        }
    }
}

/// Earlier readings moved forward so the same time of day lines up with the graph.
struct HistoryOverlay: Equatable, Sendable {
    struct Point: Equatable, Identifiable, Sendable {
        let date: Date
        let value: Double
        /// Points in different segments aren't joined, so gaps stay visible.
        let segment: Int
        var id: Date { date }
    }

    struct Band: Equatable, Identifiable, Sendable {
        let date: Date
        let low: Double      // 10th percentile
        let lowerMiddle: Double   // 25th
        let median: Double
        let upperMiddle: Double   // 75th
        let high: Double     // 90th
        let segment: Int
        var id: Date { date }
    }

    var line: [Point] = []
    var bands: [Band] = []
    /// How many of the earlier days had readings.
    var daysFound = 0

    /// Fewer days than this can't make a meaningful range.
    static let minimumDays = 3
    private static let binSeconds = 1800.0

    var isEmpty: Bool { line.isEmpty && bands.isEmpty }

    init(_ readings: [GlucoseReading], period: OverlayPeriod,
         from start: Date, to end: Date, timeZone: TimeZone = .current) {
        guard period != .off else { return }

        // Work in wall-clock seconds, so 7 AM matches 7 AM across a clock change.
        func wall(_ date: Date) -> Double {
            date.timeIntervalSinceReferenceDate + Double(timeZone.secondsFromGMT(for: date))
        }
        let day = 86_400.0
        let endOffset = Double(timeZone.secondsFromGMT(for: end))
        let first = wall(start), last = wall(end)
        let margin = period == .day ? 0 : Self.binSeconds
        var moved: [(wall: Double, value: Double, day: Int)] = []

        for reading in readings {
            let time = wall(reading.date)
            let least = max(1, Int(((first - margin - time) / day).rounded(.up)))
            let most = min(period.days, Int(((last + margin - time) / day).rounded(.down)))
            guard least <= most else { continue }
            for shift in least...most {
                moved.append((time + Double(shift) * day, Double(reading.value), shift))
            }
        }
        // The margin only smooths the graph's edges, so it doesn't count as history.
        daysFound = Set(moved.filter { $0.wall >= first && $0.wall < last }.map(\.day)).count

        if period == .day {
            var segment = 0
            var previous: Double?
            for item in moved.sorted(by: { $0.wall < $1.wall }) {
                if let previous, item.wall - previous > 16 * 60 { segment += 1 }
                previous = item.wall
                line.append(Point(date: Date(timeIntervalSinceReferenceDate: item.wall - endOffset),
                                  value: item.value, segment: segment))
            }
            return
        }

        guard daysFound >= Self.minimumDays else { return }
        let bins = Dictionary(grouping: moved) { Int(($0.wall / Self.binSeconds).rounded(.down)) }
        var segment = 0
        var previous: Int?
        for bin in bins.keys.sorted() {
            guard let items = bins[bin], Set(items.map(\.day)).count >= Self.minimumDays else { continue }
            if let previous, bin != previous + 1 { segment += 1 }
            previous = bin
            let sorted = items.map(\.value).sorted()
            let center = (Double(bin) + 0.5) * Self.binSeconds - endOffset
            bands.append(Band(date: Date(timeIntervalSinceReferenceDate: center),
                              low: Self.percentile(0.10, of: sorted),
                              lowerMiddle: Self.percentile(0.25, of: sorted),
                              median: Self.percentile(0.50, of: sorted),
                              upperMiddle: Self.percentile(0.75, of: sorted),
                              high: Self.percentile(0.90, of: sorted),
                              segment: segment))
        }
    }

    static func percentile(_ fraction: Double, of sorted: [Double]) -> Double {
        guard let last = sorted.last else { return 0 }
        let position = fraction * Double(sorted.count - 1)
        let index = Int(position)
        guard index + 1 < sorted.count else { return last }
        return sorted[index] + (sorted[index + 1] - sorted[index]) * (position - Double(index))
    }
}
