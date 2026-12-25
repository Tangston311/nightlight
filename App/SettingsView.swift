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

                Section {
                    level("Urgent low", $monitor.settings.urgentLow, 50...65)
                    Toggle("Sound a system alarm", isOn: $monitor.settings.alarmForUrgentLow)
                } header: {
                    Text("Urgent low")
                } footer: {
                    Text("Always on, and repeats every 5 minutes. The system alarm sounds through silent mode and Focus.")
                }

                Section {
                    Toggle("Low alert", isOn: $monitor.settings.lowEnabled)
                    level("At or below", $monitor.settings.low, 66...120)
                    minutes("Repeat every", $monitor.settings.lowRepeatMinutes, 5...60)
                    Toggle("Sound a system alarm", isOn: $monitor.settings.alarmForLow)
                } header: {
                    Text("Low")
                }

                Section {
                    Toggle("High alert", isOn: $monitor.settings.highEnabled)
                    level("At or above", $monitor.settings.high, 130...400)
                    minutes("Repeat every", $monitor.settings.highRepeatMinutes, 15...240)
                } header: {
                    Text("High")
                }

                Section("Changing quickly") {
                    Toggle("Falling fast", isOn: $monitor.settings.fallingFastEnabled)
                    Toggle("Rising fast", isOn: $monitor.settings.risingFastEnabled)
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

                Section {
                    Button("Test notification in 8 seconds") { Notifier.shared.postTest() }
                    Button("Test system alarm in 8 seconds") {
                        Task { await UrgentAlarm.sound(title: "Test alarm", after: 8) }
                    }
                } footer: {
                    Text("Lock the phone right after tapping. Try it with silent mode and your Sleep Focus on.")
                }

                Section {
                    Button("Sign in again") { showingSignIn = true }
                    Button("Sign out and erase data", role: .destructive) { confirmingSignOut = true }
                } footer: {
                    Text("Nightlight is a home-built app and isn't made or endorsed by Dexcom. Keep Dexcom Follow installed with its alerts on, and confirm readings in the Dexcom app before treating.")
                }
            }
            .navigationTitle("Settings")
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

    private func level(_ title: String, _ value: Binding<Int>, _ range: ClosedRange<Int>) -> some View {
        let unit = monitor.settings.unit
        return Stepper(value: value, in: range, step: unit == .mgdl ? 5 : 2) {
            LabeledContent(title, value: "\(unit.threshold(value.wrappedValue)) \(unit.rawValue)")
        }
    }

    private func minutes(_ title: String, _ value: Binding<Int>, _ range: ClosedRange<Int>) -> some View {
        Stepper(value: value, in: range, step: 5) {
            LabeledContent(title, value: "\(value.wrappedValue) min")
        }
    }
}
