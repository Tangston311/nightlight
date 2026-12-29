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
    /// Snoozes from the other phones, as of the last check.
    private(set) var partners: [PartnerSnooze] = []

    var settings: AlertSettings {
        didSet {
            guard settings != oldValue, !isDemo else { return }
            SharedStore.settings = settings
            WidgetCenter.shared.reloadAllTimelines()
            if settings.noDataEnabled != oldValue.noDataEnabled
                || settings.noDataMinutes != oldValue.noDataMinutes {
                armNoDataWarning()
            }
            if settings.keepAwake != oldValue.keepAwake { updateKeepAwake() }
            if settings.lowSnoozeMinutes != oldValue.lowSnoozeMinutes
                || settings.highSnoozeMinutes != oldValue.highSnoozeMinutes {
                Notifier.shared.updateSnoozeActions(settings)
            }
        }
    }

    @ObservationIgnored private var loop: Task<Void, Never>?
    @ObservationIgnored private var inFlight: Task<TimeInterval, Never>?
    @ObservationIgnored private var failures = 0
    @ObservationIgnored private var watching: Task<Void, Never>?
    @ObservationIgnored private var widgetCheck: Task<Void, Never>?
    @ObservationIgnored private let isDemo: Bool
    @ObservationIgnored private let keeper = BackgroundKeeper()

    var latest: GlucoseReading? { readings.last }

    private init() {
        #if DEBUG
        if let demo = Demo.requested {
            isDemo = true
            readings = demo.readings
            hasAccount = true
            alertState = AlertState()
            settings = demo.settings
            status = .ok
            return
        }
        #endif
        isDemo = false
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
        watching?.cancel()
        partners = []
        FamilySync.shared.leave()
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
        guard hasAccount, loop == nil, !isDemo else { return }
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
        if isDemo { return 3600 }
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
            SharedStore.lastAppCheck = .now
            await absorb(fetched)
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

    private func absorb(_ fetched: [GlucoseReading]) async {
        let previous = latest?.date
        readings = readings.merged(with: fetched, keepingDays: SharedStore.historyDays)

        if latest?.date != previous {
            SharedStore.saveHistory(readings)
            armNoDataWarning()
            requestWidgetUpdate()
        }

        guard let latest else { return }
        let before = alertState
        // An urgent low never waits on iCloud. For the rest, ask whether another phone
        // has snoozed; with no answer in a few seconds, alert anyway.
        if FamilySync.shared.membership != nil, let kind = activeAlert, kind.snoozeIsShared {
            partners = await FamilySync.shared.partnerSnoozes() ?? []
        } else {
            partners = []
        }
        let alert = AlertEngine.evaluate(latest, now: .now, settings: settings,
                                         state: &alertState, partners: partners)
        if alertState != before { SharedStore.alertState = alertState }
        // Take back a shared snooze that has ended early because glucose recovered.
        if before.snoozedAt.keys.contains(where: { $0.snoozeIsShared && alertState.snoozedAt[$0] == nil }) {
            shareSnoozes()
        }
        if let alert { await sound(alert, latest) }
    }

    // MARK: Widget

    private func requestWidgetUpdate() {
        SharedStore.widgetRequests.append(.now)
        WidgetCenter.shared.reloadAllTimelines()
    }

    /// Called whenever the app opens, even with no new reading. iOS sometimes ignores
    /// a request made just as an app opens, so this checks that the widget really did
    /// update and asks again if it didn't.
    func bringWidgetUpToDate() {
        guard hasAccount, !isDemo else { return }
        widgetCheck?.cancel()
        let opened = Date.now
        requestWidgetUpdate()
        widgetCheck = Task { [weak self] in
            for wait in [2.0, 4.0, 8.0] {
                try? await Task.sleep(for: .seconds(wait))
                guard !Task.isCancelled else { return }
                if let updated = SharedStore.widgetUpdates.last, updated > opened { return }
                self?.requestWidgetUpdate()
            }
        }
    }

    /// Called as the app closes, so the Home Screen matches what was just on screen.
    func updateWidgetOnLeaving() {
        guard hasAccount, !isDemo else { return }
        requestWidgetUpdate()
    }

    // MARK: Alerts

    var activeAlert: AlertKind? {
        guard let latest, !latest.isStale(at: .now) else { return nil }
        return AlertEngine.active(latest, settings: settings).first
    }

    func snooze(_ kind: AlertKind) {
        AlertEngine.snooze(kind, now: .now, settings: settings, state: &alertState)
        if !isDemo { SharedStore.alertState = alertState }
        watching?.cancel()
        UrgentAlarm.stop()
        Notifier.shared.clearGlucoseAlerts()
        shareSnoozes()
    }

    private func shareSnoozes() {
        guard let name = FamilySync.shared.membership?.name else { return }
        FamilySync.shared.publish(AlertEngine.snoozesToShare(alertState, name: name, now: .now))
    }

    func partnerSnooze(_ kind: AlertKind, now: Date) -> PartnerSnooze? {
        AlertEngine.partnerSnooze(kind, in: partners, state: alertState, now: now)
    }

    /// For five minutes after an alert, stops it here if another phone snoozes it.
    private func watchForPartner(_ kind: AlertKind) {
        watching?.cancel()
        guard FamilySync.shared.membership != nil, kind.snoozeIsShared else { return }
        watching = Task { [weak self] in
            for _ in 0..<20 {
                try? await Task.sleep(for: .seconds(15))
                guard !Task.isCancelled else { return }
                guard let found = await FamilySync.shared.partnerSnoozes() else { continue }
                guard !Task.isCancelled, let self else { return }
                self.partners = found
                if self.partnerSnooze(kind, now: .now) != nil {
                    UrgentAlarm.stop()
                    Notifier.shared.clearGlucoseAlerts()
                    return
                }
            }
        }
    }

    func endSnooze(_ kind: AlertKind) {
        AlertEngine.endSnooze(kind, state: &alertState)
        if !isDemo { SharedStore.alertState = alertState }
        shareSnoozes()
        checkNow()
    }

    private func sound(_ kind: AlertKind, _ reading: GlucoseReading) async {
        let style = settings.style(kind)
        let text = AlertEngine.spokenText(kind, reading, unit: settings.unit)
        let fileName = await AlertAudio.fileName(for: style, kind: kind, saying: text)
        let critical = style.critical ? await Notifier.shared.criticalAllowed() : false
        // Making the voice takes a moment, and Snooze may have been tapped meanwhile.
        guard alertState.snoozeEnd(kind, now: .now) == nil else { return }

        watchForPartner(kind)

        let useAlarm = style.critical && !critical && UrgentAlarm.isAllowed
        // The notification always makes a sound itself, in case the alarm doesn't start.
        Notifier.shared.post(kind, reading: reading, settings: settings,
                             fileName: useAlarm ? nil : fileName, critical: critical)
        if useAlarm {
            let title = "\(kind.title): \(settings.unit.string(reading.value)), \(reading.trend.words)"
            await UrgentAlarm.sound(title: title, kind: kind, fileName: fileName,
                                    snoozeMinutes: settings.snoozeMinutes(kind))
        }
    }

    /// Sends exactly what a real alert would, after enough time to lock the phone.
    func test(_ kind: AlertKind) async {
        let value = switch kind {
        case .urgentLow: settings.urgentLow
        case .low, .fallingFast: settings.low
        case .high, .risingFast: settings.high
        case .veryHigh: settings.veryHigh
        }
        let example = GlucoseReading(value: value, trend: kind.isLowSide ? .singleDown : .singleUp, date: .now)
        let style = settings.style(kind)
        let text = AlertEngine.spokenText(kind, example, unit: settings.unit)
        let fileName = await AlertAudio.fileName(for: style, kind: kind, saying: text)
        let critical = style.critical ? await Notifier.shared.criticalAllowed() : false
        let useAlarm = style.critical && !critical && UrgentAlarm.isAllowed
        if useAlarm {
            await UrgentAlarm.sound(title: "Test: \(kind.title)", kind: kind, fileName: fileName,
                                    snoozeMinutes: settings.snoozeMinutes(kind), isTest: true)
        } else {
            Notifier.shared.post(kind, reading: example, settings: settings,
                                 fileName: fileName, critical: critical, testDelay: 8)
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
