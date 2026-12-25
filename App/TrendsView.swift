import Charts
import SwiftUI

struct TrendSummary {
    struct Hour: Identifiable {
        let hour: Int
        let average: Int
        var id: Int { hour }
    }

    let count: Int
    let average: Int
    let low: Double
    let inRange: Double
    let high: Double
    let hours: [Hour]

    init?(_ readings: [GlucoseReading], settings: AlertSettings, calendar: Calendar = .current) {
        guard !readings.isEmpty else { return nil }
        let total = Double(readings.count)
        count = readings.count
        average = Int((Double(readings.map(\.value).reduce(0, +)) / total).rounded())
        low = Double(readings.filter { $0.value <= settings.low }.count) / total
        high = Double(readings.filter { $0.value >= settings.high }.count) / total
        inRange = max(0, 1 - low - high)
        hours = Dictionary(grouping: readings) { calendar.component(.hour, from: $0.date) }
            .map { Hour(hour: $0.key, average: $0.value.map(\.value).reduce(0, +) / $0.value.count) }
            .sorted { $0.hour < $1.hour }
    }
}

struct TrendsView: View {
    @Environment(Monitor.self) private var monitor
    @State private var days = 7

    private var readings: [GlucoseReading] {
        let start = Date.now.addingTimeInterval(-Double(days) * 86_400)
        return monitor.readings.filter { $0.date >= start }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 28) {
                    Picker("Period", selection: $days) {
                        Text("24 hours").tag(1)
                        Text("7 days").tag(7)
                        Text("14 days").tag(14)
                    }
                    .pickerStyle(.segmented)

                    if let summary = TrendSummary(readings, settings: monitor.settings) {
                        content(summary)
                    } else {
                        ContentUnavailableView("No readings yet", systemImage: "chart.xyaxis.line")
                    }
                }
                .padding()
                .frame(maxWidth: 720)
                .frame(maxWidth: .infinity)
            }
            .navigationTitle("Trends")
        }
    }

    @ViewBuilder
    private func content(_ summary: TrendSummary) -> some View {
        let unit = monitor.settings.unit

        VStack(alignment: .leading, spacing: 4) {
            Text("\(unit.threshold(summary.average)) \(unit.rawValue)")
                .font(.system(.largeTitle, design: .rounded, weight: .semibold))
            Text("Average glucose").foregroundStyle(.secondary)
        }

        VStack(alignment: .leading, spacing: 10) {
            Text("Time in your alert range").font(.headline)
            Chart {
                BarMark(x: .value("Share", summary.low)).foregroundStyle(GlucoseZone.low.color)
                BarMark(x: .value("Share", summary.inRange)).foregroundStyle(GlucoseZone.inRange.color)
                BarMark(x: .value("Share", summary.high)).foregroundStyle(GlucoseZone.high.color)
            }
            .chartXScale(domain: 0...1)
            .chartXAxis(.hidden)
            .frame(height: 36)
            .clipShape(.rect(cornerRadius: 10))
            .accessibilityHidden(true)
            HStack {
                share("Low", summary.low, .low)
                Spacer()
                share("In range", summary.inRange, .inRange)
                Spacer()
                share("High", summary.high, .high)
            }
        }

        VStack(alignment: .leading, spacing: 10) {
            Text("Average by hour of day").font(.headline)
            Chart(summary.hours) { hour in
                BarMark(x: .value("Hour", Double(hour.hour)), y: .value("Average", unit.plot(hour.average)), width: 8)
                    .foregroundStyle(monitor.settings.zone(hour.average).color)
                    .cornerRadius(4)
            }
            .chartXScale(domain: -0.5...23.5)
            .chartXAxis {
                AxisMarks(values: [0.0, 6.0, 12.0, 18.0]) { mark in
                    AxisGridLine()
                    AxisValueLabel {
                        Text(["12a", "6a", "12p", "6p"][min(mark.index, 3)])
                    }
                }
            }
            .frame(height: 200)
        }

        Text("Based on \(summary.count) readings saved on this phone. History starts from the day before you signed in and is kept for \(SharedStore.historyDays) days. The range uses your low and high alert levels, so it may differ from Dexcom Clarity.")
            .font(.footnote)
            .foregroundStyle(.secondary)
    }

    private func share(_ name: String, _ value: Double, _ zone: GlucoseZone) -> some View {
        VStack(alignment: .leading) {
            Text(value, format: .percent.precision(.fractionLength(0))).font(.title3.bold())
            Label(name, systemImage: "circle.fill")
                .font(.caption)
                .foregroundStyle(zone.color)
        }
        .accessibilityElement(children: .combine)
    }
}
