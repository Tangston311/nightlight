import AppIntents
import Charts
import SwiftUI
import WidgetKit

@main
struct NightlightWidgets: WidgetBundle {
    var body: some Widget { GlucoseWidget() }
}

struct GlucoseWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "glucose", provider: GlucoseProvider()) { entry in
            GlucoseWidgetView(entry: entry)
                // The system removes this background and supplies Liquid Glass when
                // the Home Screen is set to Clear or Tinted.
                .containerBackground(for: .widget) {
                    ZoneFade(zone: entry.isStale ? nil : entry.zone)
                }
        }
        .configurationDisplayName("Glucose")
        .description("The latest reading, its direction and recent hours.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge,
                            .accessoryCircular, .accessoryRectangular, .accessoryInline])
    }
}

struct RefreshIntent: AppIntent {
    static let title: LocalizedStringResource = "Refresh glucose"
    static let isDiscoverable = false
    // Finishing the intent makes WidgetKit ask for a new timeline.
    func perform() async throws -> some IntentResult { .result() }
}

// MARK: Data

struct GlucoseEntry: TimelineEntry {
    let date: Date
    let readings: [GlucoseReading]
    let settings: AlertSettings
    let needsSignIn: Bool

    var latest: GlucoseReading? { readings.last }
    var isStale: Bool { latest?.isStale(at: date) ?? true }
    var zone: GlucoseZone? { latest.map { settings.zone($0.value) } }
}

struct GlucoseProvider: TimelineProvider {
    func placeholder(in context: Context) -> GlucoseEntry { Self.sample }

    func getSnapshot(in context: Context, completion: @escaping (GlucoseEntry) -> Void) {
        completion(context.isPreview ? Self.sample : Self.entry(at: .now, SharedStore.loadRecent()))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<GlucoseEntry>) -> Void) {
        Task {
            var readings = SharedStore.loadRecent()
            // Ask Dexcom only if the app hasn't already saved a recent reading.
            if SharedStore.hasAccount, (readings.last?.age(at: .now) ?? .infinity) > 5 * 60 {
                do {
                    let fetched = try await GlucoseService.fetch(minutes: 6 * 60)
                    readings = readings.merged(with: fetched, keepingDays: 1)
                    SharedStore.widgetProblem = nil
                } catch {
                    SharedStore.widgetProblem = error.localizedDescription
                }
            }
            SharedStore.widgetUpdates.append(.now)

            let now = Date.now
            var entries = [Self.entry(at: now, readings)]
            // Turns the age red, then crosses out the number, at the right moments
            // even if iOS allows no further updates.
            if let latest = readings.last {
                for limit in [GlucoseReading.overdueAfter, GlucoseReading.staleAfter] {
                    let moment = latest.date.addingTimeInterval(limit + 1)
                    if moment > now { entries.append(Self.entry(at: moment, readings)) }
                }
            }
            completion(Timeline(entries: entries, policy: .after(Self.nextUpdate(now: now, latest: readings.last))))
        }
    }

    /// iOS limits updates per day. While the app is awake it asks for one with every
    /// reading, so the widget saves its own requests for when the app has stopped.
    private static func nextUpdate(now: Date, latest: GlucoseReading?) -> Date {
        if let check = SharedStore.lastAppCheck, now.timeIntervalSince(check) < 7 * 60 {
            return now.addingTimeInterval(15 * 60)
        }
        let expected = latest?.date.addingTimeInterval(5 * 60 + 20) ?? now
        return max(expected, now.addingTimeInterval(5 * 60))
    }

    private static func entry(at date: Date, _ readings: [GlucoseReading]) -> GlucoseEntry {
        let recent = readings.filter { $0.date > date.addingTimeInterval(-6 * 3600) }
        return GlucoseEntry(date: date,
                            readings: recent.isEmpty ? Array(readings.suffix(1)) : recent,
                            settings: SharedStore.settings,
                            needsSignIn: !SharedStore.hasAccount || SharedStore.signInProblem != nil)
    }

    private static var sample: GlucoseEntry {
        let now = Date.now
        let readings = (0..<36).map { step in
            GlucoseReading(value: 118 + Int(28 * sin(Double(step) / 6)), trend: .flat,
                           date: now.addingTimeInterval(Double(step - 35) * 300))
        }
        return GlucoseEntry(date: now, readings: readings, settings: AlertSettings(), needsSignIn: false)
    }
}

// MARK: Views

struct GlucoseWidgetView: View {
    @Environment(\.widgetFamily) private var family
    @Environment(\.widgetRenderingMode) private var renderingMode
    let entry: GlucoseEntry

    private var unit: GlucoseUnit { entry.settings.unit }
    private var zone: GlucoseZone? { entry.zone }

    /// Clear, Tinted and Lock Screen styles remove color, so the zone is always
    /// written out in words as well.
    private var zoneStyle: AnyShapeStyle {
        guard renderingMode == .fullColor, !entry.isStale, let zone else { return AnyShapeStyle(.primary) }
        return AnyShapeStyle(zone.color)
    }

    var body: some View {
        if entry.needsSignIn {
            Label("Open to sign in", systemImage: "person.crop.circle.badge.exclamationmark")
                .font(.caption)
        } else if let latest = entry.latest {
            switch family {
            case .accessoryInline: inline(latest)
            case .accessoryCircular: circular(latest)
            case .accessoryRectangular: rectangular(latest)
            case .systemMedium: medium(latest)
            case .systemLarge: large(latest)
            default: small(latest)
            }
        } else {
            Label("No readings yet", systemImage: "drop").font(.caption)
        }
    }

    // MARK: Home Screen

    private func small(_ latest: GlucoseReading) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 0) {
                value(latest, size: 42)
                Spacer(minLength: 4)
                refreshButton
            }
            HStack(spacing: 5) {
                if !entry.isStale, let zone { Text(zone.rawValue).foregroundStyle(zoneStyle) }
                age(latest)
            }
            .font(.caption.weight(.semibold))
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            WidgetChart(entry: entry, hours: 3, fullColor: renderingMode == .fullColor, showsLevels: false)
                .padding(.top, 8)
        }
    }

    private func medium(_ latest: GlucoseReading) -> some View {
        HStack(spacing: 16) {
            VStack(alignment: .leading, spacing: 2) {
                HStack {
                    statusLabel
                    Spacer(minLength: 0)
                    refreshButton
                }
                Spacer(minLength: 0)
                value(latest, size: 46)
                age(latest)
            }
            .frame(width: 124, alignment: .leading)
            WidgetChart(entry: entry, hours: 3, fullColor: renderingMode == .fullColor)
        }
    }

    private func large(_ latest: GlucoseReading) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 2) {
                    statusLabel
                    value(latest, size: 60)
                    age(latest)
                }
                Spacer()
                refreshButton
            }
            WidgetChart(entry: entry, hours: 6, fullColor: renderingMode == .fullColor)
        }
    }

    /// iOS always allows an update that comes from a tap.
    private var refreshButton: some View {
        Button(intent: RefreshIntent()) {
            Image(systemName: "arrow.clockwise")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.secondary)
                .frame(width: 30, height: 30, alignment: .topTrailing)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Refresh")
    }

    private var statusLabel: some View {
        Text(entry.isStale ? "Old reading" : (zone?.rawValue ?? ""))
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(zoneStyle)
            .lineLimit(1)
            .minimumScaleFactor(0.7)
    }

    private func value(_ latest: GlucoseReading, size: CGFloat) -> some View {
        HStack(spacing: 4) {
            Text(unit.string(latest.value))
                .font(.system(size: size, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .strikethrough(entry.isStale)
            if !entry.isStale {
                TrendArrow(trend: latest.trend)
                    .font(.system(size: size * 0.42, weight: .semibold))
                    .foregroundStyle(zoneStyle)
            }
        }
        .lineLimit(1)
        .minimumScaleFactor(0.5)
        .foregroundStyle(entry.isStale ? .secondary : .primary)
        .widgetAccentable()
    }

    /// Minutes since the reading. iOS keeps this counting between widget updates.
    private func age(_ latest: GlucoseReading) -> some View {
        let overdue = latest.isOverdue(at: entry.date)
        return HStack(spacing: 3) {
            // Clear and Tinted styles have no red, so there's a symbol too.
            if overdue { Image(systemName: "exclamationmark.circle.fill") }
            Text(.currentDate, format: .offset(to: latest.date, allowedFields: [.hour, .minute],
                                               maxFieldCount: 1, sign: .never))
        }
        .font(.caption.weight(.semibold))
        .foregroundStyle(overdue ? AnyShapeStyle(.red) : AnyShapeStyle(.secondary))
        .lineLimit(1)
        .minimumScaleFactor(0.7)
    }

    // MARK: Lock Screen

    @ViewBuilder
    private func inline(_ latest: GlucoseReading) -> some View {
        if entry.isStale {
            Text("No recent glucose data")
        } else {
            Text("\(unit.string(latest.value)), \(latest.trend.words)")
        }
    }

    private func circular(_ latest: GlucoseReading) -> some View {
        ZStack {
            AccessoryWidgetBackground()
            VStack(spacing: 0) {
                if entry.isStale {
                    Image(systemName: "wifi.slash")
                    Text("Old").font(.caption2)
                } else {
                    TrendArrow(trend: latest.trend).font(.caption.bold())
                    Text(unit.string(latest.value))
                        .font(.system(.title3, design: .rounded, weight: .bold))
                        .minimumScaleFactor(0.6)
                }
            }
            .widgetAccentable()
        }
    }

    private func rectangular(_ latest: GlucoseReading) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            statusLabel
            value(latest, size: 26)
            age(latest)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct WidgetChart: View {
    let entry: GlucoseEntry
    let hours: Int
    let fullColor: Bool
    var showsLevels = true

    var body: some View {
        let unit = entry.settings.unit
        let start = entry.date.addingTimeInterval(-Double(hours) * 3600)
        let visible = entry.readings.filter { $0.date >= start }
        let top = max(entry.settings.high + 30, (visible.map(\.value).max() ?? 0) + 20)

        Chart {
            RectangleMark(xStart: .value("Start", start), xEnd: .value("End", entry.date.addingTimeInterval(Double(hours) * 120)),
                          yStart: .value("Low", unit.plot(entry.settings.low)),
                          yEnd: .value("High", unit.plot(entry.settings.high)))
                .foregroundStyle(fullColor ? GlucoseZone.inRange.color.opacity(0.14) : Color.primary.opacity(0.12))
            ForEach(visible) { reading in
                PointMark(x: .value("Time", reading.date), y: .value("Glucose", unit.plot(reading.value)))
                    .symbolSize(hours <= 3 ? 16 : 12)
                    .foregroundStyle(fullColor ? entry.settings.zone(reading.value).color : Color.primary)
            }
        }
        .chartXScale(domain: start...entry.date.addingTimeInterval(Double(hours) * 120))
        .chartYScale(domain: unit.plot(40)...unit.plot(top))
        .chartXAxis(.hidden)
        .chartYAxis {
            if showsLevels {
                AxisMarks(values: [entry.settings.low, entry.settings.high].map(unit.plot)) { _ in
                    AxisValueLabel()
                }
            }
        }
        .widgetAccentable()
        .accessibilityLabel("Glucose over the last \(hours) hours")
    }
}
