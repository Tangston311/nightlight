import Charts
import SwiftUI

struct GlucoseChart: View {
    let readings: [GlucoseReading]
    let settings: AlertSettings
    let hours: Int
    let now: Date
    @State private var selectedDate: Date?

    init(readings: [GlucoseReading], settings: AlertSettings, hours: Int, now: Date) {
        self.readings = readings
        self.settings = settings
        self.hours = hours
        self.now = now
    }

    private var start: Date { now.addingTimeInterval(-Double(hours) * 3600) }
    private var visible: [GlucoseReading] { readings.filter { $0.date >= start } }
    private var top: Int { max(300, (visible.map(\.value).max() ?? 0) + 20) }

    private var selected: GlucoseReading? {
        guard let selectedDate else { return nil }
        return visible.min {
            abs($0.date.timeIntervalSince(selectedDate)) < abs($1.date.timeIntervalSince(selectedDate))
        }
    }

    var body: some View {
        let unit = settings.unit
        Chart {
            RectangleMark(xStart: .value("Start", start), xEnd: .value("End", now),
                          yStart: .value("Low", unit.plot(settings.low)),
                          yEnd: .value("High", unit.plot(settings.high)))
                .foregroundStyle(GlucoseZone.inRange.color.opacity(0.12))

            RuleMark(y: .value("Urgent low", unit.plot(settings.urgentLow)))
                .foregroundStyle(GlucoseZone.urgentLow.color.opacity(0.6))
                .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 4]))

            ForEach(visible) { reading in
                PointMark(x: .value("Time", reading.date),
                          y: .value("Glucose", unit.plot(reading.value)))
                    .foregroundStyle(settings.zone(reading.value).color)
                    .symbolSize(hours <= 6 ? 32 : 14)
            }

            if let selected {
                RuleMark(x: .value("Selected", selected.date))
                    .foregroundStyle(.secondary)
                    .annotation(position: .top, overflowResolution: .init(x: .fit(to: .chart), y: .disabled)) {
                        VStack {
                            Text("\(unit.string(selected.value)) \(unit.rawValue)").bold()
                            Text(selected.date, style: .time).foregroundStyle(.secondary)
                        }
                        .font(.caption)
                        .padding(8)
                        .background(.regularMaterial, in: .rect(cornerRadius: 10))
                    }
            }
        }
        .chartXScale(domain: start...now)
        .chartYScale(domain: unit.plot(40)...unit.plot(top))
        .chartXSelection(value: $selectedDate)
        .chartYAxis {
            AxisMarks(values: [settings.urgentLow, settings.low, settings.high].map(unit.plot)) { mark in
                AxisGridLine()
                AxisValueLabel {
                    if let value = mark.as(Double.self) {
                        Text(value, format: .number.precision(.fractionLength(unit == .mgdl ? 0 : 1)))
                    }
                }
            }
        }
        .accessibilityLabel("Glucose over the last \(hours) hours")
    }
}
