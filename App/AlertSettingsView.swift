import SwiftUI
import UniformTypeIdentifiers

/// Everything about one alert: level, repeat, sound, voice and critical delivery.
struct AlertSettingsView: View {
    @Environment(Monitor.self) private var monitor
    @State private var preview = SoundPreview()
    @State private var criticalApproved = false
    @State private var testSent = false
    let kind: AlertKind

    init(kind: AlertKind) { self.kind = kind }

    var body: some View {
        @Bindable var monitor = monitor
        let style = Binding(get: { monitor.settings.style(kind) },
                            set: { monitor.settings.styles[kind] = $0 })
        Form {
            Section {
                switch kind {
                case .urgentLow:
                    level("At or below", $monitor.settings.urgentLow, 50...65)
                    LabeledContent("Repeat every", value: "5 min")
                case .low:
                    Toggle("Low alert", isOn: $monitor.settings.lowEnabled)
                    level("At or below", $monitor.settings.low, 66...120)
                    minutes("Repeat every", $monitor.settings.lowRepeatMinutes, 5...60)
                case .high:
                    Toggle("High alert", isOn: $monitor.settings.highEnabled)
                    level("At or above", $monitor.settings.high, 130...(monitor.settings.veryHigh - 10))
                    minutes("Repeat every", $monitor.settings.highRepeatMinutes, 15...240)
                case .veryHigh:
                    Toggle("Very high alert", isOn: $monitor.settings.veryHighEnabled)
                    level("At or above", $monitor.settings.veryHigh, (monitor.settings.high + 10)...400)
                    minutes("Repeat every", $monitor.settings.veryHighRepeatMinutes, 5...120)
                case .fallingFast:
                    Toggle("Falling fast alert", isOn: $monitor.settings.fallingFastEnabled)
                case .risingFast:
                    Toggle("Rising fast alert", isOn: $monitor.settings.risingFastEnabled)
                }
            } footer: {
                if kind == .urgentLow { Text("Urgent low is always on.") }
            }

            Section {
                NavigationLink {
                    SoundPickerView(selection: style.soundID, title: "\(kind.title) sound")
                } label: {
                    LabeledContent("Sound", value: AlertAudio.sound(style.wrappedValue.soundID)?.name ?? "Default")
                }
                Toggle("Read the glucose value aloud", isOn: style.speaks)
                Button("Play this alert", systemImage: "play.fill") {
                    Task { await preview.playAlert(kind, settings: monitor.settings) }
                }
            } footer: {
                Text("The voice says the reading twice after a short burst of the sound, even when the phone is locked.")
            }

            if kind.canBeCritical {
                Section {
                    Toggle("Critical alert", isOn: style.critical)
                } footer: {
                    Text(criticalApproved
                         ? "Sounds at full volume through silent mode and Focus."
                         : "Sounds through silent mode and Focus using a system alarm. Apple must approve this app before it can use true critical alerts.")
                }
            }

            Section {
                Button("Send a test in 8 seconds") {
                    testSent = true
                    Task { await monitor.test(kind) }
                }
            } footer: {
                Text(testSent ? "Lock the phone now." : "Lock the phone right after tapping, with silent mode on.")
            }
        }
        .navigationTitle(kind.title)
        .navigationBarTitleDisplayMode(.inline)
        .task { criticalApproved = await Notifier.shared.criticalAllowed() }
        .onDisappear { preview.stop() }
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

struct SoundPickerView: View {
    @Binding var selection: String
    let title: String
    @State private var preview = SoundPreview()
    @State private var custom = SharedStore.customSounds
    @State private var importing = false
    @State private var problem: String?

    init(selection: Binding<String>, title: String) {
        _selection = selection
        self.title = title
    }

    var body: some View {
        List {
            Section {
                ForEach(custom) { row($0) }
                    .onDelete { offsets in
                        for sound in offsets.map({ custom[$0] }) { AlertAudio.delete(sound) }
                        custom = SharedStore.customSounds
                    }
                Button("Add your own", systemImage: "plus") { importing = true }
            } header: {
                Text("Yours")
            } footer: {
                Text("Choose an audio file from Files. iOS allows alert sounds of up to 29 seconds, so longer files are shortened.")
            }
            ForEach([AlertSound.Intensity.gentle, .medium, .strong]) { intensity in
                Section(intensity.rawValue) {
                    ForEach(AlertSound.builtIn.filter { $0.intensity == intensity }) { row($0) }
                }
            }
        }
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .onDisappear { preview.stop() }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.audio]) { result in
            do {
                let sound = try AlertAudio.importSound(from: try result.get())
                custom = SharedStore.customSounds
                selection = sound.id
            } catch {
                problem = error.localizedDescription
            }
        }
        .alert("Couldn't add that sound", isPresented: Binding(get: { problem != nil }, set: { if !$0 { problem = nil } })) {
            Button("OK") {}
        } message: {
            Text(problem ?? "")
        }
    }

    private func row(_ sound: AlertSound) -> some View {
        HStack {
            Button {
                selection = sound.id
            } label: {
                HStack {
                    VStack(alignment: .leading) {
                        Text(sound.name)
                        Text("\(sound.seconds) sec").font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    if selection == sound.id {
                        Image(systemName: "checkmark").fontWeight(.semibold).foregroundStyle(.tint)
                    }
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(selection == sound.id ? .isSelected : [])
            Button(preview.playingID == sound.id ? "Stop" : "Play \(sound.name)",
                   systemImage: preview.playingID == sound.id ? "stop.fill" : "play.fill") {
                preview.toggle(sound)
            }
            .labelStyle(.iconOnly)
            .buttonStyle(.bordered)
            .buttonBorderShape(.circle)
        }
    }
}
