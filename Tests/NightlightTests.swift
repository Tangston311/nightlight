import XCTest
@testable import Nightlight

/// Alert and decoding rules. Every reading here is made up.
final class NightlightTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private var settings = AlertSettings()

    private func reading(_ value: Int, _ trend: Trend = .flat, minutesAgo: Double = 1) -> GlucoseReading {
        GlucoseReading(value: value, trend: trend, date: now.addingTimeInterval(-minutesAgo * 60))
    }

    func testThresholdsAreInclusive() {
        XCTAssertEqual(AlertEngine.active(reading(55), settings: settings), [.urgentLow])
        XCTAssertEqual(AlertEngine.active(reading(70), settings: settings), [.low])
        XCTAssertEqual(AlertEngine.active(reading(71), settings: settings), [])
        XCTAssertEqual(AlertEngine.active(reading(249), settings: settings), [])
        XCTAssertEqual(AlertEngine.active(reading(250), settings: settings), [.high])
    }

    func testStaleReadingNeverAlerts() {
        var state = AlertState()
        XCTAssertNil(AlertEngine.evaluate(reading(45, minutesAgo: 16), now: now, settings: settings, state: &state))
    }

    func testReadingIsOverdueAfterSixMinutes() {
        XCTAssertFalse(reading(100, minutesAgo: 5.5).isOverdue(at: now))
        XCTAssertTrue(reading(100, minutesAgo: 6.5).isOverdue(at: now))
    }

    func testLowRepeatsOnlyAfterItsInterval() {
        var state = AlertState()
        XCTAssertEqual(AlertEngine.evaluate(reading(65), now: now, settings: settings, state: &state), .low)
        XCTAssertNil(AlertEngine.evaluate(reading(65), now: now.addingTimeInterval(300), settings: settings, state: &state))
        let later = now.addingTimeInterval(15 * 60)
        let fresh = GlucoseReading(value: 65, trend: .flat, date: later)
        XCTAssertEqual(AlertEngine.evaluate(fresh, now: later, settings: settings, state: &state), .low)
    }

    func testSnoozedLowStillEscalatesToUrgentLow() {
        var state = AlertState()
        AlertEngine.snooze(.low, now: now, settings: settings, state: &state)
        XCTAssertNil(AlertEngine.evaluate(reading(65), now: now, settings: settings, state: &state))
        XCTAssertEqual(AlertEngine.evaluate(reading(54), now: now, settings: settings, state: &state), .urgentLow)
    }

    func testRecoveryClearsSnooze() {
        var state = AlertState()
        state.snoozedUntil[.low] = now.addingTimeInterval(3600)
        XCTAssertNil(AlertEngine.evaluate(reading(95), now: now, settings: settings, state: &state))
        XCTAssertEqual(AlertEngine.evaluate(reading(68), now: now, settings: settings, state: &state), .low)
    }

    func testUrgentLowIgnoresLowToggle() {
        settings.lowEnabled = false
        var state = AlertState()
        XCTAssertEqual(AlertEngine.evaluate(reading(50), now: now, settings: settings, state: &state), .urgentLow)
    }

    func testDecodesShareReadings() throws {
        let json = #"[{"WT":"Date(1691455258000)","ST":"Date(1691455258000)","DT":"Date(1691455258000-0400)","Value":85,"Trend":"Flat"},{"WT":"/Date(1691454958000)/","Value":90,"Trend":5},{"WT":"Date(1691454658000)","Value":5,"Trend":"None"}]"#
        let readings = try DexcomShareClient.decodeReadings(Data(json.utf8))
        XCTAssertEqual(readings.map(\.value), [90, 85])
        XCTAssertEqual(readings.map(\.trend), [.fortyFiveDown, .flat])
        XCTAssertEqual(readings.last?.date, Date(timeIntervalSince1970: 1_691_455_258))
    }

    func testRejectedPasswordStopsRetries() {
        let data = Data(#"{"Code":"AccountPasswordInvalid","Message":""}"#.utf8)
        XCTAssertTrue(DexcomShareClient.error(from: data, status: 500).mustStop)
        let expired = Data(#"{"Code":"SessionNotValid","Message":""}"#.utf8)
        XCTAssertEqual(DexcomShareClient.error(from: expired, status: 500), .sessionExpired)
    }

    func testNextCheckFollowsTheFiveMinuteRhythm() {
        XCTAssertEqual(AlertEngine.nextCheck(after: reading(100, minutesAgo: 1), now: now), 255, accuracy: 0.01)
        XCTAssertEqual(AlertEngine.nextCheck(after: reading(100, minutesAgo: 8), now: now), 45)
    }

    func testMmolDisplay() {
        XCTAssertEqual(GlucoseUnit.mmol.string(100), "5.6")
        XCTAssertEqual(GlucoseUnit.mgdl.string(39), "LOW")
        XCTAssertEqual(GlucoseUnit.mgdl.string(401), "HIGH")
    }

    func testVeryHighIsSeparateFromHigh() {
        XCTAssertEqual(AlertEngine.active(reading(299), settings: settings), [.high])
        XCTAssertEqual(AlertEngine.active(reading(300), settings: settings), [.veryHigh])
        settings.veryHighEnabled = false
        XCTAssertEqual(AlertEngine.active(reading(320), settings: settings), [.high])
    }

    func testSnoozeUsesItsOwnLengthForEachSide() {
        settings.lowSnoozeMinutes = 20
        settings.highSnoozeMinutes = 45
        var state = AlertState()
        AlertEngine.snooze(.low, now: now, settings: settings, state: &state)
        AlertEngine.snooze(.high, now: now, settings: settings, state: &state)
        XCTAssertEqual(state.snoozedUntil[.low], now.addingTimeInterval(20 * 60))
        XCTAssertEqual(state.snoozedUntil[.high], now.addingTimeInterval(45 * 60))
        XCTAssertNil(state.snoozedUntil[.urgentLow])
        XCTAssertNil(state.snoozedUntil[.veryHigh])
    }

    func testTreatedUrgentLowStaysQuietThenAlertsWhenSnoozeEnds() {
        var state = AlertState()
        XCTAssertEqual(AlertEngine.evaluate(reading(52), now: now, settings: settings, state: &state), .urgentLow)
        AlertEngine.snooze(.urgentLow, now: now, settings: settings, state: &state)
        for minute in [5.0, 10.0, 14.0] {
            let time = now.addingTimeInterval(minute * 60)
            let next = GlucoseReading(value: 53, trend: .singleDown, date: time)
            XCTAssertNil(AlertEngine.evaluate(next, now: time, settings: settings, state: &state))
        }
        let end = now.addingTimeInterval(15 * 60)
        let still = GlucoseReading(value: 53, trend: .flat, date: end)
        XCTAssertEqual(AlertEngine.evaluate(still, now: end, settings: settings, state: &state), .urgentLow)
    }

    func testSnoozedHighStillEscalatesToVeryHigh() {
        var state = AlertState()
        AlertEngine.snooze(.high, now: now, settings: settings, state: &state)
        XCTAssertNil(AlertEngine.evaluate(reading(280), now: now, settings: settings, state: &state))
        XCTAssertEqual(AlertEngine.evaluate(reading(310), now: now, settings: settings, state: &state), .veryHigh)
    }

    func testEndingSnoozeAlertsAgain() {
        var state = AlertState()
        AlertEngine.snooze(.low, now: now, settings: settings, state: &state)
        AlertEngine.endSnooze(.low, state: &state)
        XCTAssertEqual(AlertEngine.evaluate(reading(65), now: now, settings: settings, state: &state), .low)
    }

    func testOldSavedSettingsKeepTheirLevels() {
        let old = AlertSettings.decoded(from: Data(#"{"low":80,"high":180}"#.utf8))
        XCTAssertEqual(old.low, 80)
        XCTAssertEqual(old.high, 180)
        XCTAssertEqual(old.veryHigh, 300)
        XCTAssertEqual(old.lowSnoozeMinutes, 15)
    }

    func testSettingsSurviveSaving() throws {
        settings.styles[.high] = AlertStyle(soundID: "tide", speaks: true)
        let saved = AlertSettings.decoded(from: try JSONEncoder().encode(settings))
        XCTAssertEqual(saved, settings)
    }

    func testSpokenText() {
        XCTAssertEqual(AlertEngine.spokenText(.urgentLow, reading(54, .singleDown), unit: .mgdl),
                       "Glucose 54. Urgent low. Falling Fast.")
        XCTAssertEqual(AlertEngine.spokenText(.urgentLow, reading(39, .unknown), unit: .mgdl),
                       "Glucose below 40. Urgent low.")
    }

    // MARK: Shared snooze

    private func partner(_ kind: AlertKind, startedAgo: Double = 1, minutes: Double = 15) -> PartnerSnooze {
        let start = now.addingTimeInterval(-startedAgo * 60)
        return PartnerSnooze(name: "Other", kind: kind, start: start, until: start.addingTimeInterval(minutes * 60))
    }

    func testPartnerSnoozeQuietsLowsAndHighs() {
        for (kind, value) in [(AlertKind.low, 65), (.high, 260), (.veryHigh, 320)] {
            var state = AlertState()
            XCTAssertNil(AlertEngine.evaluate(reading(value), now: now, settings: settings, state: &state,
                                              partners: [partner(kind)]))
            XCTAssertEqual(AlertEngine.evaluate(reading(value), now: now, settings: settings, state: &state), kind)
        }
    }

    func testPartnerSnoozeNeverQuietsUrgentLow() {
        var state = AlertState()
        XCTAssertEqual(AlertEngine.evaluate(reading(50), now: now, settings: settings, state: &state,
                                            partners: [partner(.low), partner(.urgentLow)]), .urgentLow)
    }

    func testUrgentLowSnoozeIsNotShared() {
        var state = AlertState()
        AlertEngine.snooze(.urgentLow, now: now, settings: settings, state: &state)
        let shared = AlertEngine.snoozesToShare(state, name: "Me", now: now).map(\.kind)
        XCTAssertFalse(shared.contains(.urgentLow))
        XCTAssertTrue(shared.contains(.low))
        AlertEngine.endSnooze(.urgentLow, state: &state)
        XCTAssertTrue(AlertEngine.snoozesToShare(state, name: "Me", now: now).isEmpty)
    }

    func testPartnerHighSnoozeDoesNotCoverVeryHigh() {
        var state = AlertState()
        XCTAssertEqual(AlertEngine.evaluate(reading(320), now: now, settings: settings, state: &state,
                                            partners: [partner(.high)]), .veryHigh)
    }

    func testPartnerSnoozeFromBeforeRecoveryIsIgnored() {
        var state = AlertState()
        XCTAssertNil(AlertEngine.evaluate(reading(95, minutesAgo: 6), now: now.addingTimeInterval(-300),
                                          settings: settings, state: &state))
        XCTAssertEqual(AlertEngine.evaluate(reading(66), now: now, settings: settings, state: &state,
                                            partners: [partner(.low, startedAgo: 10, minutes: 30)]), .low)
    }

    func testExpiredOrImpossiblePartnerSnoozesAreIgnored() {
        var state = AlertState()
        XCTAssertEqual(AlertEngine.evaluate(reading(65), now: now, settings: settings, state: &state,
                                            partners: [partner(.low, startedAgo: 20), partner(.low, minutes: 600)]), .low)
    }

    func testSnoozeNoteAndCodeRoundTrip() {
        let note = SnoozeNote(name: "Me", snoozes: [partner(.high)])
        XCTAssertEqual(SnoozeNote(text: note.text), note)
        XCTAssertNil(SnoozeNote(text: "nonsense"))
        let code = FamilyCode.make()
        XCTAssertEqual(FamilyCode.clean(" " + FamilyCode.display(code).lowercased()), code)
        XCTAssertNil(FamilyCode.clean("ABC"))
        XCTAssertNil(FamilyCode.clean("ABCD-EFG0"))
    }

    // MARK: Overlays

    private let utc = TimeZone(secondsFromGMT: 0)!

    private func history(days: Int, value: (Int) -> Int) -> [GlucoseReading] {
        (1...days).flatMap { day in
            (0..<288).map { step in
                GlucoseReading(value: value(day), trend: .flat,
                               date: now.addingTimeInterval(-Double(day) * 86_400 - Double(step) * 300))
            }
        }
    }

    func testPriorDayLinesUpByTimeOfDay() {
        let start = now.addingTimeInterval(-86_400)
        let old = GlucoseReading(value: 140, trend: .flat, date: now.addingTimeInterval(-86_400 - 3600))
        let overlay = HistoryOverlay([old], period: .day, from: start, to: now, timeZone: utc)
        XCTAssertEqual(overlay.line.map(\.date), [now.addingTimeInterval(-3600)])
        XCTAssertEqual(overlay.line.first?.value, 140)
    }

    func testCurrentReadingsAreNotTheirOwnOverlay() {
        let overlay = HistoryOverlay([reading(100, minutesAgo: 30)], period: .day,
                                     from: now.addingTimeInterval(-86_400), to: now, timeZone: utc)
        XCTAssertTrue(overlay.isEmpty)
    }

    func testWeekBandShowsTheSpread() throws {
        let overlay = HistoryOverlay(history(days: 7) { 90 + $0 * 10 }, period: .week,
                                     from: now.addingTimeInterval(-86_400), to: now, timeZone: utc)
        XCTAssertEqual(overlay.daysFound, 7)
        XCTAssertGreaterThanOrEqual(overlay.bands.count, 48)
        let band = try XCTUnwrap(overlay.bands.first { $0.date > self.now.addingTimeInterval(-43_200) })
        XCTAssertEqual(band.median, 130, accuracy: 0.01)
        XCTAssertLessThan(band.low, band.lowerMiddle)
        XCTAssertLessThan(band.upperMiddle, band.high)
    }

    func testTooFewDaysMakeNoBand() {
        let overlay = HistoryOverlay(history(days: 2) { _ in 100 }, period: .month,
                                     from: now.addingTimeInterval(-86_400), to: now, timeZone: utc)
        XCTAssertTrue(overlay.bands.isEmpty)
        XCTAssertEqual(overlay.daysFound, 2)
    }

    func testOverlayKeepsClockTimeAcrossDaylightSaving() throws {
        let denver = try XCTUnwrap(TimeZone(identifier: "America/Denver"))
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = denver
        // US clocks went back at 2 AM on November 1, 2026.
        let before = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 10, day: 31, hour: 19)))
        let after = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 11, day: 1, hour: 19)))
        let overlay = HistoryOverlay([GlucoseReading(value: 120, trend: .flat, date: before)], period: .day,
                                     from: after.addingTimeInterval(-3600), to: after.addingTimeInterval(3600),
                                     timeZone: denver)
        XCTAssertEqual(overlay.line.map(\.date), [after])
    }

    // MARK: Sounds

    func testSoundsStayUnderTheLimit() {
        let long = [Float](repeating: 0.5, count: Int(40 * Samples.rate))
        XCTAssertEqual(Samples.trimmed(long, seconds: Samples.maxSeconds).count, Int(29 * Samples.rate))
        XCTAssertTrue(AlertSound.builtIn.allSatisfy { $0.seconds <= 6 })
        XCTAssertEqual(Set(AlertSound.builtIn.map(\.id)).count, AlertSound.builtIn.count)
        XCTAssertEqual(Samples.wav([0, 1, -1]).count, 50)
        XCTAssertEqual(Samples.resample([0, 1, 0, 1], from: 22_050).count, 8)
    }

    func testEveryStandardSoundExists() {
        let known = Set(AlertSound.builtIn.map(\.id))
        XCTAssertTrue(AlertKind.allCases.allSatisfy { known.contains(AlertStyle.standard($0).soundID) })
    }
}
