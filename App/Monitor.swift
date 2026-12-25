import Foundation
import Observation
import WidgetKit

/// Checks Dexcom Share, keeps history and decides when to alert.
@MainActor
@Observable
final class Monitor {
    static let shared = Monitor()

    enum Status: Equatable {
        case starting
        case ok
        case noReadings
        case retrying(String)
        case signInNeeded(String)
    }

    private(set) var readings: [GlucoseReading]
    private(set) var status: Status = .starting
    private(set) var hasAccount: Bool
    private(set) var alertState: AlertState

    var settings: AlertSettings {
        didSet {
            guard settings != oldValue else { return }
            SharedStore.settings = settings
            WidgetCenter.shared.reloadAllTimelines()
            if settings.noDataEnabled != oldValue.noDataEnabled
                || settings.noDataMinutes != oldValue.noDataMinutes {
                armNoDataWarning()
            }
            if settings.keepAwake != oldValue.keepAwake { updateKeepAwake() }
        }
    }

    @ObservationIgnored private var loop: Task<Void, Never>?
    @ObservationIgnored private var inFlight: Task<TimeInterval, Never>?
    @ObservationIgnored private var failures = 0
    @ObservationIgnored private let keeper = BackgroundKeeper()

    var latest: GlucoseReading? { readings.last }

    private init() {
        readings = SharedStore.loadHistory()
        hasAccount = SharedStore.hasAccount
        alertState = SharedStore.alertState
        settings = SharedStore.settings
        if let problem = SharedStore.signInProblem { status = .signInNeeded(problem) }
    }

    // MARK: Account

    /// Checks the sign-in before saving it, and tries only once.
    func signIn(_ credentials: ShareCredentials) async throws {
        let client = DexcomShareClient(credentials: credentials)
        let session = try await client.signIn()
        let changedPerson = CredentialStore.load().map { $0.username != credentials.username } ?? false
        guard CredentialStore.save(credentials) else {
            throw ShareError.server("the sign-in couldn't be saved to the Keychain")
        }
        CredentialStore.sessionID = session
        if changedPerson {
            readings = []
            SharedStore.saveHistory([])
        }
        SharedStore.signInProblem = nil
        SharedStore.hasAccount = true
        hasAccount = true
        status = .starting
        armNoDataWarning()
        checkNow()
    }

    func signOut() {
        loop?.cancel()
        loop = nil
        keeper.stop()
        Notifier.shared.disarmNoData()
        UrgentAlarm.stop()
        SharedStore.eraseEverything()
        readings = []
        alertState = AlertState()
        settings = AlertSettings()
        status = .starting
        hasAccount = false
        WidgetCenter.shared.reloadAllTimelines()
    }

    // MARK: Checking

    func start() {
        guard hasAccount, loop == nil else { return }
        updateKeepAwake()
        loop = Task { [weak self] in
            while !Task.isCancelled {
                guard let delay = await self?.refresh() else { return }
                try? await Task.sleep(for: .seconds(delay))
            }
        }
    }

    func checkNow() {
        loop?.cancel()
        loop = nil
        start()
    }

    /// Returns the seconds to wait before the next check.
    func refresh() async -> TimeInterval {
        if let inFlight { return await inFlight.value }
        let task = Task { await self.performRefresh() }
        inFlight = task
        let delay = await task.value
        inFlight = nil
        return delay
    }

    private func performRefresh() async -> TimeInterval {
        guard hasAccount else { return 3600 }
        if let problem = SharedStore.signInProblem {
            status = .signInNeeded(problem)
            return 3600
        }
        updateKeepAwake()

        let gap = latest.map { $0.age(at: .now) / 60 } ?? 1440
        do {
            let fetched = try await GlucoseService.fetch(minutes: Int(min(1440, max(60, gap + 15))))
            // The person may have signed out while the request was running.
            guard hasAccount else { return 3600 }
            failures = 0
            absorb(fetched)
            status = readings.isEmpty ? .noReadings : .ok
            return AlertEngine.nextCheck(after: latest, now: .now)
        } catch let error as ShareError where error.mustStop {
            status = .signInNeeded(error.localizedDescription)
            Notifier.shared.postSignInProblem()
            return 3600
        } catch {
            failures += 1
            status = .retrying(error.localizedDescription)
            return min(300, 30 * pow(2, Double(min(failures, 4) - 1)))
        }
    }

    private func absorb(_ fetched: [GlucoseReading]) {
        let previous = latest?.date
        readings = readings.merged(with: fetched, keepingDays: SharedStore.historyDays)

        if latest?.date != previous {
            SharedStore.saveHistory(readings)
            armNoDataWarning()
            WidgetCenter.shared.reloadAllTimelines()
        }

        guard let latest else { return }
        let before = alertState
        let alert = AlertEngine.evaluate(latest, now: .now, settings: settings, state: &alertState)
        if alertState != before { SharedStore.alertState = alertState }
        if let alert { sound(alert, latest) }
    }

    // MARK: Alerts

    var activeAlert: AlertKind? {
        guard let latest, !latest.isStale(at: .now) else { return nil }
        return AlertEngine.active(latest, settings: settings).first
    }

    func snooze(_ kind: AlertKind, minutes: Int) {
        let allowed = kind == .urgentLow ? min(minutes, 30) : minutes
        alertState.snoozedUntil[kind] = Date.now.addingTimeInterval(Double(allowed) * 60)
        SharedStore.alertState = alertState
        UrgentAlarm.stop()
    }

    private func sound(_ kind: AlertKind, _ reading: GlucoseReading) {
        Notifier.shared.post(kind, reading: reading, settings: settings)
        let wantsAlarm = (kind == .urgentLow && settings.alarmForUrgentLow)
            || (kind == .low && settings.alarmForLow)
        if wantsAlarm {
            let title = "\(kind.title): \(settings.unit.string(reading.value)), \(reading.trend.words)"
            Task { await UrgentAlarm.sound(title: title) }
        }
    }

    /// Scheduled ahead of time with iOS, so it still arrives if this app is closed
    /// or killed. Every new reading pushes it further into the future.
    private func armNoDataWarning() {
        guard hasAccount, settings.noDataEnabled else {
            Notifier.shared.disarmNoData()
            return
        }
        Notifier.shared.armNoData(since: latest?.date ?? .now, minutes: settings.noDataMinutes)
    }

    private func updateKeepAwake() {
        if hasAccount && settings.keepAwake { keeper.start() } else { keeper.stop() }
    }
}
