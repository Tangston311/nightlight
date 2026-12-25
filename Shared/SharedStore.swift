import Foundation

/// Storage the app and the widget can both see.
enum SharedStore {
    static let appGroup = Bundle.main.object(forInfoDictionaryKey: "NLAppGroup") as? String ?? ""
    private static let defaults = UserDefaults(suiteName: appGroup) ?? .standard
    static let historyDays = 14

    // MARK: Account status

    static var hasAccount: Bool {
        get { defaults.bool(forKey: "hasAccount") }
        set { defaults.set(newValue, forKey: "hasAccount") }
    }

    /// Set when Dexcom rejects the password. The app and widget then stop trying,
    /// because repeated failures can lock the account that your child's app uses.
    static var signInProblem: String? {
        get { defaults.string(forKey: "signInProblem") }
        set { defaults.set(newValue, forKey: "signInProblem") }
    }

    // MARK: Settings and alert state

    static var settings: AlertSettings {
        get { decode("settings") ?? AlertSettings() }
        set { encode(newValue, "settings") }
    }

    static var alertState: AlertState {
        get { decode("alertState") ?? AlertState() }
        set { encode(newValue, "alertState") }
    }

    private static func decode<T: Decodable>(_ key: String) -> T? {
        defaults.data(forKey: key).flatMap { try? JSONDecoder().decode(T.self, from: $0) }
    }

    private static func encode<T: Encodable>(_ value: T, _ key: String) {
        if let data = try? JSONEncoder().encode(value) { defaults.set(data, forKey: key) }
    }

    // MARK: Reading history. Only the app writes it, so the two never collide.

    private static var historyURL: URL? {
        FileManager.default
            .containerURL(forSecurityApplicationGroupIdentifier: appGroup)?
            .appendingPathComponent("history.json")
    }

    static func loadHistory() -> [GlucoseReading] {
        guard let url = historyURL, let data = try? Data(contentsOf: url) else { return [] }
        return (try? JSONDecoder().decode([GlucoseReading].self, from: data)) ?? []
    }

    static func saveHistory(_ readings: [GlucoseReading]) {
        guard let url = historyURL, let data = try? JSONEncoder().encode(readings) else { return }
        try? data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }

    static func eraseEverything() {
        CredentialStore.erase()
        for key in ["hasAccount", "signInProblem", "settings", "alertState"] {
            defaults.removeObject(forKey: key)
        }
        if let url = historyURL { try? FileManager.default.removeItem(at: url) }
    }
}
