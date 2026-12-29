import SwiftUI

struct NowView: View {
    @Environment(Monitor.self) private var monitor
    @Environment(\.horizontalSizeClass) private var horizontal
    @Environment(\.verticalSizeClass) private var vertical
    @AppStorage("graphHours") private var hours = 6
    @AppStorage("graphOverlay") private var overlay = OverlayPeriod.off

    init() {}

    var body: some View {
        NavigationStack {
            // Redraws every 15 seconds so an old reading can't keep looking new.
            TimelineView(.periodic(from: .now, by: 15)) { context in
                let now = context.date
                Group {
                    if horizontal == .regular && vertical == .regular { unfolded(now) } else { folded(now) }
                }
                .background { ZoneBackground(zone: currentZone(now)) }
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

    private func currentZone(_ now: Date) -> GlucoseZone? {
        monitor.latest.flatMap { $0.isStale(at: now) ? nil : monitor.settings.zone($0.value) }
    }

    /// Outer display, and any other iPhone. The graph takes whatever height is left,
    /// so everything fits without scrolling. Very large text or a phone on its side
    /// can still scroll.
    private func folded(_ now: Date) -> some View {
        GeometryReader { space in
            ScrollView {
                VStack(spacing: 18) {
                    StatusBanner()
                    ReadingHero(now: now)
                    GraphCard(hours: $hours, overlay: $overlay, now: now, height: nil)
                    DaySummary(now: now)
                }
                .padding(.horizontal)
                .padding(.bottom, 12)
                .frame(minHeight: space.size.height)
            }
            .refreshable { _ = await monitor.refresh() }
        }
        // Within thumb reach, just above the tab bar. The graph shrinks to make room.
        .safeAreaInset(edge: .bottom) { SnoozeControl(now: now).padding(.horizontal).padding(.bottom, 8) }
    }

    /// Inner display.
    private func unfolded(_ now: Date) -> some View {
        GeometryReader { space in
            if space.size.height > space.size.width {
                upright(now, height: space.size.height)
            } else {
                sideways(now)
            }
        }
    }

    /// Held upright: open space around the reading, then a shorter graph with the
    /// day's numbers beneath it.
    private func upright(_ now: Date, height: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 28) {
            StatusBanner()
            Spacer(minLength: 0)
            ReadingHero(now: now, alignment: .leading)
            Spacer(minLength: 0)
            GraphCard(hours: $hours, overlay: $overlay, now: now, height: height * 0.36, isWide: true)
            DaySummary(now: now)
            SnoozeControl(now: now)
        }
        .padding(.horizontal, 24)
        .padding(.bottom, 24)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    /// Held sideways: the reading at the top left, with the graph taking the full
    /// width and all the height that's left.
    private func sideways(_ now: Date) -> some View {
        VStack(alignment: .leading, spacing: 20) {
            StatusBanner()
            HStack(alignment: .center, spacing: 32) {
                ReadingHero(now: now, alignment: .leading)
                    .layoutPriority(1)
                VStack(spacing: 16) {
                    DaySummary(now: now)
                    SnoozeControl(now: now)
                }
                .frame(maxWidth: 380)
                .frame(maxWidth: .infinity, alignment: .trailing)
            }
            GraphCard(hours: $hours, overlay: $overlay, now: now, height: nil, isWide: true)
        }
        .padding(.horizontal)
        .padding(.bottom)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }
}

/// A soft wash of the current zone's color behind everything.
private struct ZoneBackground: View {
    @Environment(\.colorScheme) private var scheme
    let zone: GlucoseZone?

    init(zone: GlucoseZone?) { self.zone = zone }

    var body: some View {
        let tint = zone?.color ?? .gray
        let strength = scheme == .dark ? 0.34 : 0.26
        ZStack {
            Color(.systemBackground)
            MeshGradient(width: 3, height: 3,
                         points: [[0, 0], [0.5, 0], [1, 0], [0, 0.4], [0.6, 0.35], [1, 0.45], [0, 1], [0.5, 1], [1, 1]],
                         colors: [tint.opacity(strength), tint.opacity(strength * 0.7), tint.opacity(strength * 0.3),
                                  tint.opacity(strength * 0.5), tint.opacity(strength * 0.25), tint.opacity(strength * 0.4),
                                  .clear, .clear, .clear])
        }
        .ignoresSafeArea()
        .animation(.easeInOut(duration: 0.8), value: zone)
    }
}

struct ReadingHero: View {
    @Environment(Monitor.self) private var monitor
    @ScaledMetric(relativeTo: .largeTitle) private var numberSize = 112.0
    let now: Date
    let alignment: HorizontalAlignment

    init(now: Date, alignment: HorizontalAlignment = .center) {
        self.now = now
        self.alignment = alignment
    }

    var body: some View {
        if let reading = monitor.latest {
            let stale = reading.isStale(at: now)
            let zone = monitor.settings.zone(reading.value)
            VStack(alignment: alignment, spacing: 4) {
                HStack(spacing: 14) {
                    Text(monitor.settings.unit.string(reading.value))
                        .font(.system(size: numberSize, weight: .medium, design: .rounded))
                        .monospacedDigit()
                        .strikethrough(stale)
                        .contentTransition(.numericText(value: Double(reading.value)))
                        .animation(.snappy, value: reading.value)
                    if !stale, reading.trend.symbolName != nil {
                        TrendArrow(trend: reading.trend)
                            .font(.system(size: numberSize * 0.32, weight: .bold))
                            .foregroundStyle(zone.color)
                    }
                }
                .lineLimit(1)
                .minimumScaleFactor(0.4)
                .foregroundStyle(stale ? .secondary : .primary)

                Label(stale ? "Old reading, not current" : "\(zone.rawValue), \(reading.trend.words)",
                      systemImage: stale ? "clock.badge.exclamationmark" : "circle.fill")
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(stale ? AnyShapeStyle(.primary) : AnyShapeStyle(zone.color))
                Text("\(reading.date, style: .relative) ago")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: alignment == .center ? .infinity : nil)
            .padding(.top, alignment == .center ? 8 : 0)
            .accessibilityElement(children: .combine)
        } else {
            ContentUnavailableView("No readings yet", systemImage: "drop",
                                   description: Text("The first reading appears here within a few minutes."))
        }
    }
}

/// One tap silences the current alert for the length set in Settings.
struct SnoozeControl: View {
    @Environment(Monitor.self) private var monitor
    let now: Date

    init(now: Date) { self.now = now }

    /// Says plainly whether the other phones will be quiet too.
    private func sharingNote(_ kind: AlertKind) -> String? {
        guard FamilySync.shared.membership != nil else { return nil }
        if !kind.snoozeIsShared { return "This phone only. Urgent lows keep alerting other phones." }
        return switch FamilySync.shared.delivery {
        case .none: nil
        case .sending: "Sharing with other phones…"
        case .delivered: "Shared with other phones"
        case .failed: "Couldn't share. Other phones will still alert."
        }
    }

    var body: some View {
        if let latest = monitor.latest, !latest.isStale(at: now),
           let kind = AlertEngine.active(latest, settings: monitor.settings).first {
            VStack(spacing: 6) {
                if let end = monitor.alertState.snoozeEnd(kind, now: now) {
                    HStack {
                        Label {
                            Text("\(kind.isLowSide ? "Low" : "High") alerts snoozed, \(Text(end, style: .timer)) left")
                                .monospacedDigit()
                        } icon: {
                            Image(systemName: "moon.zzz.fill")
                        }
                        Spacer()
                        Button("End") { monitor.endSnooze(kind) }.fontWeight(.semibold)
                    }
                    .padding(.horizontal, 20)
                    .padding(.vertical, 14)
                    .glassEffect(.regular.interactive(), in: .capsule)
                    if let note = sharingNote(kind) {
                        Text(note).font(.caption).foregroundStyle(.secondary)
                    }
                } else if let theirs = monitor.partnerSnooze(kind, now: now) {
                    Label {
                        Text("Snoozed by \(theirs.name), \(Text(theirs.until, style: .timer)) left").monospacedDigit()
                    } icon: {
                        Image(systemName: "moon.zzz.fill")
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 20)
                    .padding(.vertical, 14)
                    .glassEffect(.regular, in: .capsule)
                } else {
                    Button { monitor.snooze(kind) } label: {
                        Label("Snooze \(monitor.settings.snoozeMinutes(kind)) min", systemImage: "moon.zzz.fill")
                            .font(.headline)
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.glassProminent)
                    .controlSize(.extraLarge)
                    .tint(monitor.settings.zone(latest.value).color)
                    .accessibilityHint("Silences \(kind.title.lowercased()) alerts")
                }
            }
            .sensoryFeedback(.success, trigger: monitor.alertState.snoozedUntil)
        }
    }
}

struct GraphCard: View {
    @Environment(Monitor.self) private var monitor
    @Binding var hours: Int
    @Binding var overlay: OverlayPeriod
    let now: Date
    let height: CGFloat?
    let isWide: Bool

    init(hours: Binding<Int>, overlay: Binding<OverlayPeriod>, now: Date, height: CGFloat?,
         isWide: Bool = false) {
        _hours = hours
        _overlay = overlay
        self.now = now
        self.height = height
        self.isWide = isWide
    }

    var body: some View {
        let start = now.addingTimeInterval(-Double(hours) * 3600)
        let history = HistoryOverlay(monitor.readings, period: overlay, from: start, to: now)
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                Picker("Time shown", selection: $hours) {
                    ForEach([3, 6, 12, 24], id: \.self) { Text("\($0)h").tag($0) }
                }
                .pickerStyle(.segmented)
                .frame(maxWidth: 420)
                Spacer(minLength: 0)
                Menu {
                    Picker("Compare with", selection: $overlay) {
                        ForEach(OverlayPeriod.allCases) { Text($0.rawValue).tag($0) }
                    }
                } label: {
                    Label("Compare", systemImage: "square.2.layers.3d")
                        .labelStyle(.iconOnly)
                        .foregroundStyle(overlay == .off ? AnyShapeStyle(.secondary) : AnyShapeStyle(.tint))
                }
                .buttonStyle(.glass)
            }
            GlucoseChart(readings: monitor.readings, overlay: history, settings: monitor.settings, hours: hours, now: now,
                         isWide: isWide)
                .frame(height: height)
                .frame(minHeight: height == nil ? 120 : nil, maxHeight: height == nil ? .infinity : nil)
            if overlay != .off { caption(history) }
        }
        .padding()
        .background(Color(.secondarySystemBackground).opacity(0.7), in: .rect(cornerRadius: 28))
        .onChange(of: overlay) { _, period in
            // Comparing days makes most sense across a whole one.
            if period != .off { withAnimation { hours = 24 } }
        }
    }

    private func caption(_ history: HistoryOverlay) -> some View {
        let text = switch overlay {
        case .off: ""
        case .day:
            history.isEmpty
                ? "No readings saved for the day before yet. This fills in after a day of use."
                : "Gray line: the same hours one day earlier."
        case .week, .month:
            history.isEmpty
                ? "Needs at least \(HistoryOverlay.minimumDays) earlier days. \(history.daysFound) saved so far."
                : "Gray: where most readings fell at each time, from \(history.daysFound) of the last \(overlay.days) days. The darker band holds the middle half."
        }
        return Text(text).font(.footnote).foregroundStyle(.secondary)
    }
}

/// Three quick numbers for the last day.
struct DaySummary: View {
    @Environment(Monitor.self) private var monitor
    let now: Date

    init(now: Date) { self.now = now }

    var body: some View {
        let day = monitor.readings.filter { $0.date > now.addingTimeInterval(-86_400) }
        let unit = monitor.settings.unit
        if let summary = TrendSummary(day, settings: monitor.settings) {
            HStack(alignment: .top) {
                item("Last change", monitor.readings.latestDelta.map(unit.delta) ?? "–")
                item("24h average", unit.threshold(summary.average))
                item("In range", summary.inRange.formatted(.percent.precision(.fractionLength(0))))
            }
        }
    }

    private func item(_ name: String, _ value: String) -> some View {
        VStack(spacing: 2) {
            Text(value).font(.system(.title2, design: .rounded, weight: .semibold)).monospacedDigit()
            Text(name).font(.caption).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }
}

struct StatusBanner: View {
    @Environment(Monitor.self) private var monitor

    init() {}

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
