import Charts
import SwiftUI

struct GlucoseChart: View {
    let readings: [GlucoseReading]
    let overlay: HistoryOverlay
    let settings: AlertSettings
    let hours: Int
    let now: Date
    let isWide: Bool
    @State private var selectedDate: Date?

    init(readings: [GlucoseReading], overlay: HistoryOverlay, settings: AlertSettings, hours: Int, now: Date,
         isWide: Bool = false) {
        self.readings = readings
        self.overlay = overlay
        self.settings = settings
        self.hours = hours
        self.now = now
        self.isWide = isWide
    }

    private var start: Date { now.addingTimeInterval(-Double(hours) * 3600) }
    /// A little room after the newest reading, so its dot isn't cut in half.
    private var end: Date { now.addingTimeInterval(Double(hours) * 90) }

    var body: some View {
        let unit = settings.unit
        let visible = readings.filter { $0.date >= start }
        let highest = max(Double(visible.map(\.value).max() ?? 0),
                          overlay.line.map(\.value).max() ?? 0,
                          overlay.bands.map(\.high).max() ?? 0)
        let top = min(max(Double(settings.high) + 40, highest + 20), 420)

        Chart {
            rangeMarks
            // Drawn first, so today always sits on top.
            bandMarks
            lineMarks
            readingMarks(visible)
            if let selected = nearest(in: visible) { selectionMarks(selected) }
        }
        .chartXScale(domain: start...end)
        .chartYScale(domain: unit.plot(40)...plot(top))
        .chartPlotStyle { $0.clipped() }
        .chartXSelection(value: $selectedDate)
        .chartXAxis {
            AxisMarks(values: .automatic(desiredCount: isWide ? 8 : 4)) { _ in
                AxisGridLine().foregroundStyle(.quaternary)
                AxisValueLabel(format: .dateTime.hour())
            }
        }
        .chartYAxis {
            AxisMarks(values: [settings.urgentLow, settings.low, settings.high].map(unit.plot)) { mark in
                AxisValueLabel {
                    if let value = mark.as(Double.self) {
                        Text(value, format: .number.precision(.fractionLength(unit == .mgdl ? 0 : 1)))
                    }
                }
            }
        }
        .accessibilityLabel("Glucose over the last \(hours) hours")
    }

    private func plot(_ mgdl: Double) -> Double { settings.unit == .mgdl ? mgdl : mgdl / 18 }

    private func nearest(in visible: [GlucoseReading]) -> GlucoseReading? {
        guard let selectedDate else { return nil }
        return visible.min {
            abs($0.date.timeIntervalSince(selectedDate)) < abs($1.date.timeIntervalSince(selectedDate))
        }
    }

    @ChartContentBuilder
    private var rangeMarks: some ChartContent {
        RectangleMark(xStart: .value("Start", start), xEnd: .value("End", end),
                      yStart: .value("Low", settings.unit.plot(settings.low)),
                      yEnd: .value("High", settings.unit.plot(settings.high)))
            .foregroundStyle(GlucoseZone.inRange.color.opacity(0.08))
        RuleMark(y: .value("Urgent low", settings.unit.plot(settings.urgentLow)))
            .foregroundStyle(GlucoseZone.urgentLow.color.opacity(0.6))
            .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 4]))
    }

    /// Week and month: shaded ranges, with half of all earlier readings in the darker one.
    @ChartContentBuilder
    private var bandMarks: some ChartContent {
        ForEach(overlay.bands) { band in
            AreaMark(x: .value("Time", band.date),
                     yStart: .value("10th", plot(band.low)), yEnd: .value("90th", plot(band.high)),
                     series: .value("Range", "outer-\(band.segment)"))
                .foregroundStyle(Color.gray.opacity(0.16))
                .interpolationMethod(.monotone)
        }
        ForEach(overlay.bands) { band in
            AreaMark(x: .value("Time", band.date),
                     yStart: .value("25th", plot(band.lowerMiddle)), yEnd: .value("75th", plot(band.upperMiddle)),
                     series: .value("Range", "inner-\(band.segment)"))
                .foregroundStyle(Color.gray.opacity(0.22))
                .interpolationMethod(.monotone)
        }
        ForEach(overlay.bands) { band in
            LineMark(x: .value("Time", band.date), y: .value("Median", plot(band.median)),
                     series: .value("Range", "median-\(band.segment)"))
                .foregroundStyle(Color.gray.opacity(0.6))
                .lineStyle(StrokeStyle(lineWidth: 1.5, dash: [3, 3]))
                .interpolationMethod(.monotone)
        }
    }

    /// Prior day: one pale line.
    @ChartContentBuilder
    private var lineMarks: some ChartContent {
        ForEach(overlay.line) { point in
            LineMark(x: .value("Time", point.date), y: .value("Prior day", plot(point.value)),
                     series: .value("Range", "day-\(point.segment)"))
                .foregroundStyle(Color.gray.opacity(0.45))
                .lineStyle(StrokeStyle(lineWidth: 3, lineCap: .round, lineJoin: .round))
        }
    }

    @ChartContentBuilder
    private func readingMarks(_ visible: [GlucoseReading]) -> some ChartContent {
        ForEach(visible) { reading in
            PointMark(x: .value("Time", reading.date), y: .value("Glucose", settings.unit.plot(reading.value)))
                .foregroundStyle(settings.zone(reading.value).color)
                .symbolSize((hours <= 6 ? 34 : 16) * (isWide ? 1.6 : 1))
        }
    }

    @ChartContentBuilder
    private func selectionMarks(_ selected: GlucoseReading) -> some ChartContent {
        RuleMark(x: .value("Selected", selected.date))
            .foregroundStyle(.secondary)
            .annotation(position: .top, overflowResolution: .init(x: .fit(to: .chart), y: .fit(to: .chart))) {
                VStack {
                    Text("\(settings.unit.string(selected.value)) \(settings.unit.rawValue)").bold()
                    Text(selected.date, style: .time).foregroundStyle(.secondary)
                }
                .font(.caption)
                .padding(8)
                .background(.regularMaterial, in: .rect(cornerRadius: 10))
            }
    }
}
