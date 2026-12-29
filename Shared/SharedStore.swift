import Foundation

/// Storage the app and the widget can both see.
enum SharedStore {
    static let appGroup = Bundle.main.object(forInfoDictionaryKey: "NLAppGroup") as? String ?? ""
    private static let defaults = UserDefaults(suiteName: appGroup) ?? .standard
    /// Enough for a "prior month" overlay behind a full day.
    static let historyDays = 32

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
        get { defaults.data(forKey: "settings").map(AlertSettings.decoded) ?? AlertSettings() }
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

    private static func file(_ name: String) -> URL? {
        FileManager.default
            .containerURL(forSecurityApplicationGroupIdentifier: appGroup)?
            .appendingPathComponent(name)
    }

    static func loadHistory() -> [GlucoseReading] { read("history.json") }

    /// The last day only. Widgets have little memory, so they never load the month.
    static func loadRecent() -> [GlucoseReading] { read("recent.json") }

    static func saveHistory(_ readings: [GlucoseReading]) {
        write(readings, "history.json")
        let dayAgo = Date.now.addingTimeInterval(-86_400)
        write(readings.filter { $0.date > dayAgo }, "recent.json")
    }

    private static func read(_ name: String) -> [GlucoseReading] {
        guard let url = file(name), let data = try? Data(contentsOf: url) else { return [] }
        return (try? JSONDecoder().decode([GlucoseReading].self, from: data)) ?? []
    }

    private static func write(_ readings: [GlucoseReading], _ name: String) {
        guard let url = file(name), let data = try? JSONEncoder().encode(readings) else { return }
        try? data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }

    // MARK: Widget updates
    // The app writes the first two and the widget writes the rest.

    /// The app's last successful check, which tells the widget the app is awake.
    static var lastAppCheck: Date? {
        get { defaults.object(forKey: "lastAppCheck") as? Date }
        set { defaults.set(newValue, forKey: "lastAppCheck") }
    }

    static var widgetRequests: [Date] {
        get { defaults.array(forKey: "widgetRequests") as? [Date] ?? [] }
        set { defaults.set(lastDay(newValue), forKey: "widgetRequests") }
    }

    static var widgetUpdates: [Date] {
        get { defaults.array(forKey: "widgetUpdates") as? [Date] ?? [] }
        set { defaults.set(lastDay(newValue), forKey: "widgetUpdates") }
    }

    /// Why the widget's own request to Dexcom last failed, if it did.
    static var widgetProblem: String? {
        get { defaults.string(forKey: "widgetProblem") }
        set { defaults.set(newValue, forKey: "widgetProblem") }
    }

    private static func lastDay(_ dates: [Date]) -> [Date] {
        dates.filter { $0 > Date.now.addingTimeInterval(-86_400) }
    }

    // MARK: Shared snooze

    static var familyData: Data? {
        get { defaults.data(forKey: "family") }
        set { defaults.set(newValue, forKey: "family") }
    }

    // MARK: Imported sounds

    static var customSounds: [AlertSound] {
        get { decode("customSounds") ?? [] }
        set { encode(newValue, "customSounds") }
    }

    static func eraseEverything() {
        CredentialStore.erase()
        for key in ["hasAccount", "signInProblem", "settings", "alertState",
                    "lastAppCheck", "widgetRequests", "widgetUpdates", "widgetProblem", "family"] {
            defaults.removeObject(forKey: key)
        }
        for name in ["history.json", "recent.json"] {
            if let url = file(name) { try? FileManager.default.removeItem(at: url) }
        }
    }
}
