import SwiftUI

struct FamilyView: View {
    @State private var sync = FamilySync.shared
    @AppStorage("familyName") private var name = ""
    @State private var code = ""
    @State private var working = false
    @State private var message: String?

    init() {}

    var body: some View {
        Form {
            if let membership = sync.membership { paired(membership) } else { unpaired }
            if let message { Section { Text(message) } }
        }
        .navigationTitle("Shared snooze")
        .navigationBarTitleDisplayMode(.inline)
        .disabled(working)
        .overlay { if working { ProgressView().controlSize(.large) } }
        .task { if sync.membership != nil { _ = await sync.partnerSnoozes() } }
    }

    @ViewBuilder
    private var unpaired: some View {
        Section {
            TextField("Your name", text: $name).textContentType(.givenName)
        } footer: {
            Text("The other phone shows this name when you snooze.")
        }
        Section {
            Button("Create a code") { run { try await sync.create(name: trimmed) } }
                .disabled(trimmed.isEmpty)
        } header: {
            Text("First phone")
        }
        Section {
            TextField("Code from the other phone", text: $code)
                .textInputAutocapitalization(.characters)
                .autocorrectionDisabled()
                .font(.body.monospaced())
            Button("Join") { run { try await sync.join(code: code, name: trimmed) } }
                .disabled(trimmed.isEmpty || code.isEmpty)
        } header: {
            Text("Second phone")
        } footer: {
            Text("Both phones must be signed in to iCloud. Only snoozes are shared, never readings or your Dexcom sign-in.")
        }
    }

    @ViewBuilder
    private func paired(_ membership: FamilySync.Membership) -> some View {
        Section {
            LabeledContent("Code") {
                Text(FamilyCode.display(membership.code)).monospaced().textSelection(.enabled)
            }
            LabeledContent("This phone", value: membership.name)
            LabeledContent("Other phones", value: sync.others.isEmpty ? "None yet" : sync.others.formatted())
            Button("Check connection") {
                run {
                    guard await sync.partnerSnoozes() != nil else { throw FamilySync.SyncError.unreachable }
                    message = sync.others.isEmpty
                        ? "iCloud is working. No other phone has joined yet."
                        : "Connected to \(sync.others.formatted())."
                }
            }
        } footer: {
            Text("Snoozing a low, high or very high quiets every phone. Urgent lows keep alerting each phone until it's snoozed there too. If iCloud can't be reached, alerts sound as usual.")
        }
        Section {
            Button("Stop sharing", role: .destructive) {
                message = nil
                sync.leave()
            }
        }
    }

    private var trimmed: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }

    private func run(_ work: @escaping @MainActor () async throws -> Void) {
        working = true
        message = nil
        Task {
            defer { working = false }
            do { try await work() } catch { message = error.localizedDescription }
        }
    }
}
