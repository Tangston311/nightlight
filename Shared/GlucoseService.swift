import Foundation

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
