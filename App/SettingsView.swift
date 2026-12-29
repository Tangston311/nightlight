import SwiftUI

struct SettingsView: View {
    @Environment(Monitor.self) private var monitor
    @Environment(\.scenePhase) private var scenePhase
    @State private var notificationsAllowed = true
    @State private var alarmsAllowed = true
    @State private var showingSignIn = false
    @State private var confirmingSignOut = false

    var body: some View {
        @Bindable var monitor = monitor
        NavigationStack {
            Form {
                if !notificationsAllowed || !alarmsAllowed { permissions }

                Section("Display") {
                    TextField("Name to show (optional)", text: $monitor.settings.displayName)
                    Picker("Units", selection: $monitor.settings.unit) {
                        ForEach(GlucoseUnit.allCases) { Text($0.rawValue).tag($0) }
                    }
                }

                Section("Alerts") {
                    ForEach(AlertKind.allCases) { kind in
                        NavigationLink(value: kind) { LabeledContent(kind.title, value: summary(kind)) }
                    }
                }

                Section {
                    minutes("Lows", $monitor.settings.lowSnoozeMinutes, 5...60)
                    minutes("Highs", $monitor.settings.highSnoozeMinutes, 5...60)
                    NavigationLink { FamilyView() } label: {
                        LabeledContent("Share with another phone",
                                       value: FamilySync.shared.membership == nil ? "Off" : "On")
                    }
                } header: {
                    Text("Snooze")
                } footer: {
                    Text("Snoozing a low won't silence an urgent low, and snoozing a high won't silence a very high. A snooze ends early once glucose is back in range.")
                }

                Section {
                    Toggle("No-data warning", isOn: $monitor.settings.noDataEnabled)
                    minutes("After", $monitor.settings.noDataMinutes, 15...60)
                    Toggle("Keep checking in the background", isOn: $monitor.settings.keepAwake)
                } header: {
                    Text("Staying connected")
                } footer: {
                    Text("Background checking uses extra battery. Without it, iOS decides when the app may check, and alerts can be very late. Swiping the app away stops it.")
                }

                WidgetStatusSection()

                Section {
                    Button("Sign in again") { showingSignIn = true }
                    Button("Sign out and erase data", role: .destructive) { confirmingSignOut = true }
                } footer: {
                    Text("Nightlight is a home-built app and isn't made or endorsed by Dexcom. Keep Dexcom Follow installed with its alerts on, and confirm readings in the Dexcom app before treating.")
                }
            }
            .navigationTitle("Settings")
            .navigationDestination(for: AlertKind.self) { AlertSettingsView(kind: $0) }
            .sheet(isPresented: $showingSignIn) { SignInView() }
            .confirmationDialog("Sign out and erase the saved readings?",
                                isPresented: $confirmingSignOut, titleVisibility: .visible) {
                Button("Sign out and erase", role: .destructive) { monitor.signOut() }
            }
            .task(id: scenePhase) { await updatePermissions() }
        }
    }

    private var permissions: some View {
        Section {
            if !notificationsAllowed {
                Label("Notifications or their sounds are off", systemImage: "bell.slash.fill")
            }
            if !alarmsAllowed {
                Label("System alarms are off", systemImage: "alarm")
            }
            Button("Allow alerts") {
                Task {
                    _ = await Notifier.shared.requestPermission()
                    _ = await UrgentAlarm.requestPermission()
                    await updatePermissions()
                    if !(notificationsAllowed && alarmsAllowed),
                       let url = URL(string: UIApplication.openSettingsURLString) {
                        await UIApplication.shared.open(url)
                    }
                }
            }
        } header: {
            Text("Alerts can't reach you")
        }
    }

    private func updatePermissions() async {
        notificationsAllowed = await Notifier.shared.isAllowed()
        alarmsAllowed = UrgentAlarm.isAllowed
    }

    private func summary(_ kind: AlertKind) -> String {
        let settings = monitor.settings, unit = settings.unit
        return switch kind {
        case .urgentLow: unit.threshold(settings.urgentLow)
        case .low: settings.lowEnabled ? unit.threshold(settings.low) : "Off"
        case .high: settings.highEnabled ? unit.threshold(settings.high) : "Off"
        case .veryHigh: settings.veryHighEnabled ? unit.threshold(settings.veryHigh) : "Off"
        case .fallingFast: settings.fallingFastEnabled ? "On" : "Off"
        case .risingFast: settings.risingFastEnabled ? "On" : "Off"
        }
    }

    private func minutes(_ title: String, _ value: Binding<Int>, _ range: ClosedRange<Int>) -> some View {
        AmountRow(title, text: "\(value.wrappedValue) min", value: value, in: range, step: 5)
    }
}

/// Shows whether the app is awake and whether iOS is allowing widget updates.
private struct WidgetStatusSection: View {
    init() {}

    var body: some View {
        TimelineView(.periodic(from: .now, by: 15)) { _ in
            Section {
                row("App last checked", SharedStore.lastAppCheck)
                row("Widget last updated", SharedStore.widgetUpdates.last)
                LabeledContent("Updates in the last day",
                               value: "\(SharedStore.widgetUpdates.count), app asked for \(SharedStore.widgetRequests.count)")
                if let problem = SharedStore.widgetProblem {
                    LabeledContent("Widget's last problem", value: problem)
                }
            } header: {
                Text("Widget")
            } footer: {
                Text("iOS decides how often a widget may update. To lift that limit on this phone, open the Settings app, then Developer, and turn on WidgetKit Developer Mode.")
            }
        }
    }

    private func row(_ title: String, _ date: Date?) -> some View {
        LabeledContent(title, value: date?.formatted(date: .omitted, time: .shortened) ?? "Not yet")
    }
}
