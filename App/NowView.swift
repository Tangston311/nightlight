import SwiftUI

struct NowView: View {
    @Environment(Monitor.self) private var monitor
    @Environment(\.horizontalSizeClass) private var horizontal
    @Environment(\.verticalSizeClass) private var vertical
    @State private var hours = 6

    var body: some View {
        NavigationStack {
            // Redraws every 15 seconds so an old reading can't keep looking new.
            TimelineView(.periodic(from: .now, by: 15)) { context in
                if horizontal == .regular && vertical == .regular {
                    unfolded(now: context.date)
                } else {
                    folded(now: context.date)
                }
            }
            .navigationTitle(monitor.settings.displayName.isEmpty ? "Nightlight" : monitor.settings.displayName)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Check now", systemImage: "arrow.clockwise") { monitor.checkNow() }
                }
            }
        }
    }

    /// Outer display, and any other iPhone.
    private func folded(now: Date) -> some View {
        ScrollView {
            VStack(spacing: 20) {
                StatusBanner()
                ReadingHero(now: now)
                AlertBanner(now: now)
                chart(now: now).frame(height: 280)
            }
            .padding()
        }
        .refreshable { _ = await monitor.refresh() }
    }

    /// Inner display. Two equal halves keep content off the fold.
    private func unfolded(now: Date) -> some View {
        HStack(spacing: 40) {
            VStack(spacing: 20) {
                StatusBanner()
                Spacer(minLength: 0)
                ReadingHero(now: now)
                AlertBanner(now: now)
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity)
            chart(now: now).frame(maxWidth: .infinity)
        }
        .padding()
    }

    private func chart(now: Date) -> some View {
        VStack(spacing: 12) {
            Picker("Time shown", selection: $hours) {
                ForEach([3, 6, 12, 24], id: \.self) { Text("\($0)h").tag($0) }
            }
            .pickerStyle(.segmented)
            GlucoseChart(readings: monitor.readings, settings: monitor.settings, hours: hours, now: now)
        }
    }
}

struct ReadingHero: View {
    @Environment(Monitor.self) private var monitor
    @ScaledMetric(relativeTo: .largeTitle) private var numberSize = 96.0
    let now: Date

    init(now: Date) { self.now = now }

    var body: some View {
        if let reading = monitor.latest {
            let stale = reading.isStale(at: now)
            let zone = monitor.settings.zone(reading.value)
            VStack(spacing: 6) {
                HStack(alignment: .center, spacing: 12) {
                    Text(monitor.settings.unit.string(reading.value))
                        .font(.system(size: numberSize, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .strikethrough(stale)
                        .contentTransition(.numericText())
                    if !stale {
                        TrendArrow(trend: reading.trend)
                            .font(.system(size: numberSize * 0.42, weight: .semibold))
                    }
                }
                .lineLimit(1)
                .minimumScaleFactor(0.4)
                .foregroundStyle(stale ? AnyShapeStyle(.secondary) : AnyShapeStyle(zone.color))

                Text(stale ? "Old reading, not current" : detail(reading, zone))
                    .font(.headline)
                Text("\(reading.date, style: .relative) ago")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity)
            .accessibilityElement(children: .combine)
        } else {
            ContentUnavailableView("No readings yet", systemImage: "drop",
                                   description: Text("The first reading appears here within a few minutes."))
        }
    }

    private func detail(_ reading: GlucoseReading, _ zone: GlucoseZone) -> String {
        var parts = [zone.rawValue, reading.trend.words]
        if let delta = monitor.readings.latestDelta {
            parts.append("\(monitor.settings.unit.delta(delta)) \(monitor.settings.unit.rawValue)")
        }
        return parts.joined(separator: " · ")
    }
}

/// Shows what is alerting now and lets you snooze it.
struct AlertBanner: View {
    @Environment(Monitor.self) private var monitor
    let now: Date

    var body: some View {
        if let kind = monitor.activeAlert {
            let until = monitor.alertState.snoozedUntil[kind].flatMap { $0 > now ? $0 : nil }
            HStack {
                Label(kind.title, systemImage: "bell.badge.fill").font(.headline)
                Spacer()
                if let until {
                    Text("Snoozed until \(until, style: .time)").font(.subheadline)
                } else {
                    Menu("Snooze") {
                        Button("15 minutes") { monitor.snooze(kind, minutes: 15) }
                        Button("30 minutes") { monitor.snooze(kind, minutes: 30) }
                        if kind != .urgentLow {
                            Button("1 hour") { monitor.snooze(kind, minutes: 60) }
                            Button("2 hours") { monitor.snooze(kind, minutes: 120) }
                        }
                    }
                }
            }
            .padding()
            .glassEffect(.regular.interactive(), in: .rect(cornerRadius: 24))
        }
    }
}

struct StatusBanner: View {
    @Environment(Monitor.self) private var monitor

    var body: some View {
        switch monitor.status {
        case .starting, .ok:
            EmptyView()
        case .noReadings:
            banner("Connected, but nothing has been shared in the last day.", "antenna.radiowaves.left.and.right.slash")
        case .retrying(let detail):
            banner("Can't reach Dexcom. Trying again. \(detail)", "wifi.exclamationmark")
        case .signInNeeded(let detail):
            banner("Checking has stopped. \(detail) Sign in again from Settings.", "exclamationmark.lock.fill")
        }
    }

    private func banner(_ text: String, _ symbol: String) -> some View {
        Label(text, systemImage: symbol)
            .font(.subheadline)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding()
            .background(GlucoseZone.high.color.opacity(0.2), in: .rect(cornerRadius: 20))
    }
}
