import Foundation
import Security

struct ShareCredentials: Codable, Equatable, Sendable {
    enum Region: String, Codable, CaseIterable, Identifiable, Sendable {
        case us = "United States"
        case outsideUS = "Outside the US"
        case japan = "Japan"
        var id: String { rawValue }
    }

    var username: String
    var password: String
    var region: Region
}

/// Keychain storage shared with the widget through the app group.
/// Items stay on this device and are not included in iCloud Keychain.
enum CredentialStore {
    private static let service = "nightlight.dexcom-share"

    static func load() -> ShareCredentials? {
        read("credentials").flatMap { try? JSONDecoder().decode(ShareCredentials.self, from: $0) }
    }

    @discardableResult
    static func save(_ credentials: ShareCredentials) -> Bool {
        guard let data = try? JSONEncoder().encode(credentials) else { return false }
        return write(data, "credentials")
    }

    static var sessionID: String? {
        get { read("session").flatMap { String(data: $0, encoding: .utf8) } }
        set {
            if let newValue { _ = write(Data(newValue.utf8), "session") } else { delete("session") }
        }
    }

    static func erase() {
        delete("credentials")
        delete("session")
    }

    private static func query(_ account: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service,
         kSecAttrAccount as String: account,
         kSecAttrAccessGroup as String: SharedStore.appGroup]
    }

    private static func read(_ account: String) -> Data? {
        var request = query(account)
        request[kSecReturnData as String] = true
        request[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        guard SecItemCopyMatching(request as CFDictionary, &result) == errSecSuccess else { return nil }
        return result as? Data
    }

    private static func write(_ data: Data, _ account: String) -> Bool {
        delete(account)
        var item = query(account)
        item[kSecValueData as String] = data
        // Readable while the phone is locked, which overnight alerts need.
        item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        return SecItemAdd(item as CFDictionary, nil) == errSecSuccess
    }

    private static func delete(_ account: String) {
        SecItemDelete(query(account) as CFDictionary)
    }
}
