import SwiftUI

struct SignInView: View {
    @Environment(Monitor.self) private var monitor
    @Environment(\.dismiss) private var dismiss
    @State private var username = ""
    @State private var password = ""
    @State private var region = ShareCredentials.Region.us
    @State private var working = false
    @State private var problem: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Email, +1 phone number or username", text: $username)
                        .textContentType(.username)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    SecureField("Password", text: $password)
                        .textContentType(.password)
                    Picker("Region", selection: $region) {
                        ForEach(ShareCredentials.Region.allCases) { Text($0.rawValue).tag($0) }
                    }
                } header: {
                    Text("Sharing account")
                } footer: {
                    Text("Use the Dexcom account signed in on the phone that wears the sensor, not your Follow account. Share must be on with at least one follower. The password is kept in this phone's Keychain and sent only to Dexcom.")
                }

                if let problem {
                    Label(problem, systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(GlucoseZone.urgentLow.color)
                }

                Section {
                    Button(action: signIn) {
                        if working {
                            ProgressView().frame(maxWidth: .infinity)
                        } else {
                            Text("Start following").frame(maxWidth: .infinity)
                        }
                    }
                    .buttonStyle(.glassProminent)
                    .listRowBackground(Color.clear)
                    .disabled(working || username.isEmpty || password.isEmpty)
                } footer: {
                    Text("This is a second screen, not a replacement for Dexcom Follow. Keep Follow's alerts on.")
                }
            }
            .navigationTitle("Nightlight")
        }
    }

    private func signIn() {
        working = true
        problem = nil
        let credentials = ShareCredentials(
            username: username.trimmingCharacters(in: .whitespacesAndNewlines),
            password: password, region: region)
        Task {
            defer { working = false }
            do {
                try await monitor.signIn(credentials)
                password = ""
                _ = await Notifier.shared.requestPermission()
                _ = await UrgentAlarm.requestPermission()
                dismiss()
            } catch {
                problem = error.localizedDescription
            }
        }
    }
}
