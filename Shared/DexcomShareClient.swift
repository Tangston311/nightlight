import Foundation

enum ShareError: Error, LocalizedError, Equatable {
    case notSignedIn
    case badCredentials
    case tooManyAttempts
    case sessionExpired
    case server(String)

    var errorDescription: String? {
        switch self {
        case .notSignedIn:
            "Sign in to start following."
        case .badCredentials:
            "Dexcom didn't accept that sign-in. Use the account from the phone that's sharing, not your Follow account, and check that Share is on with at least one follower."
        case .tooManyAttempts:
            "Dexcom has paused sign-ins after too many attempts. Wait at least 10 minutes before trying again."
        case .sessionExpired:
            "The Dexcom session expired."
        case .server(let detail):
            "Dexcom returned an error: \(detail)"
        }
    }

    /// Errors where trying again automatically could lock the account.
    var mustStop: Bool { self == .badCredentials || self == .tooManyAttempts }
}

/// Small client for Dexcom Share. This interface is community-documented, not
/// officially supported, and Dexcom can change it without notice.
struct DexcomShareClient: Sendable {
    let credentials: ShareCredentials
    var urlSession: URLSession = .shared

    private static let emptyID = "00000000-0000-0000-0000-000000000000"

    private var baseURL: URL {
        let host = switch credentials.region {
        case .us: "share2.dexcom.com"
        case .outsideUS: "shareous1.dexcom.com"
        case .japan: "share.dexcom.jp"
        }
        return URL(string: "https://\(host)/ShareWebServices/Services/")!
    }

    private var applicationID: String {
        credentials.region == .japan
            ? "d8665ade-9673-4e27-9ff6-92db4ce13d13"
            : "d89443d2-327c-4a6f-89e5-496bbb0317db"
    }

    func signIn() async throws -> String {
        let accountID: String
        if UUID(uuidString: credentials.username) != nil {
            accountID = credentials.username
        } else {
            accountID = try await identifier(
                "General/AuthenticatePublisherAccount",
                body: ["accountName": credentials.username,
                       "password": credentials.password,
                       "applicationId": applicationID])
        }
        return try await identifier(
            "General/LoginPublisherAccountById",
            body: ["accountId": accountID,
                   "password": credentials.password,
                   "applicationId": applicationID])
    }

    func readings(sessionID: String, minutes: Int) async throws -> [GlucoseReading] {
        let minutes = min(max(minutes, 1), 1440)
        let data = try await post(
            "Publisher/ReadPublisherLatestGlucoseValues",
            query: ["sessionId": sessionID,
                    "minutes": String(minutes),
                    "maxCount": String(min(288, minutes / 5 + 1))],
            body: [:])
        return try Self.decodeReadings(data)
    }

    // MARK: Decoding

    static func decodeReadings(_ data: Data) throws -> [GlucoseReading] {
        struct Row: Decodable {
            let value: Int
            let trend: Trend
            let date: Date?

            enum CodingKeys: String, CodingKey { case WT, Value, Trend }

            init(from decoder: Decoder) throws {
                let box = try decoder.container(keyedBy: CodingKeys.self)
                value = try box.decode(Int.self, forKey: .Value)
                if let name = try? box.decode(String.self, forKey: .Trend) {
                    trend = Trend(rawValue: name) ?? .unknown
                } else {
                    trend = Trend(code: (try? box.decode(Int.self, forKey: .Trend)) ?? 0)
                }
                date = DexcomShareClient.date(from: try box.decode(String.self, forKey: .WT))
            }
        }

        let rows: [Row]
        do {
            rows = try JSONDecoder().decode([Row].self, from: data)
        } catch {
            throw ShareError.server("the reading format wasn't recognized")
        }
        return rows.compactMap { row in
            // Very small numbers are sensor status codes, not glucose.
            guard let date = row.date, row.value > 12 else { return nil }
            return GlucoseReading(value: row.value, trend: row.trend, date: date)
        }
        .sorted { $0.date < $1.date }
    }

    /// Accepts "Date(1691455258000)" with or without slashes or an offset.
    static func date(from text: String) -> Date? {
        guard let open = text.firstIndex(of: "(") else { return nil }
        let digits = text[text.index(after: open)...].prefix { $0.isNumber }
        guard let milliseconds = Double(digits) else { return nil }
        return Date(timeIntervalSince1970: milliseconds / 1000)
    }

    // MARK: Requests

    private func identifier(_ path: String, body: [String: String]) async throws -> String {
        let data = try await post(path, query: [:], body: body)
        guard let id = try? JSONDecoder().decode(String.self, from: data),
              UUID(uuidString: id) != nil, id != Self.emptyID else {
            throw ShareError.badCredentials
        }
        return id
    }

    private func post(_ path: String, query: [String: String], body: [String: String]) async throws -> Data {
        var url = baseURL.appendingPathComponent(path)
        if !query.isEmpty {
            url.append(queryItems: query.map { URLQueryItem(name: $0.key, value: $0.value) })
        }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.httpBody = try JSONEncoder().encode(body)

        let (data, response) = try await urlSession.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 else { throw Self.error(from: data, status: status) }
        return data
    }

    static func error(from data: Data, status: Int) -> ShareError {
        struct Failure: Decodable { let Code: String?; let Message: String? }
        guard let failure = try? JSONDecoder().decode(Failure.self, from: data),
              let code = failure.Code else { return .server("status \(status)") }
        switch code {
        case "SessionIdNotFound", "SessionNotValid":
            return .sessionExpired
        case "SSO_AuthenticateMaxAttemptsExceeded":
            return .tooManyAttempts
        case "AccountPasswordInvalid", "SSO_AuthenticateAccountNotFound", "SSO_AuthenticatePasswordInvalid":
            return .badCredentials
        case "SSO_InternalError" where failure.Message?.contains("Cannot Authenticate") == true:
            return .badCredentials
        case "InvalidArgument":
            // A malformed session looks the same as an expired one: get a new one.
            return failure.Message?.localizedCaseInsensitiveContains("session") == true
                ? .sessionExpired : .badCredentials
        default:
            return .server(code)
        }
    }
}

/// The one entry point the app and widget use to get readings.
enum GlucoseService {
    static func fetch(minutes: Int) async throws -> [GlucoseReading] {
        if SharedStore.signInProblem != nil { throw ShareError.badCredentials }
        guard let credentials = CredentialStore.load() else { throw ShareError.notSignedIn }
        let client = DexcomShareClient(credentials: credentials)

        if let session = CredentialStore.sessionID {
            do {
                return try await client.readings(sessionID: session, minutes: minutes)
            } catch ShareError.sessionExpired {
                CredentialStore.sessionID = nil
            }
        }

        do {
            let session = try await client.signIn()
            CredentialStore.sessionID = session
            return try await client.readings(sessionID: session, minutes: minutes)
        } catch let error as ShareError where error.mustStop {
            SharedStore.signInProblem = error.errorDescription
            throw error
        }
    }
}
