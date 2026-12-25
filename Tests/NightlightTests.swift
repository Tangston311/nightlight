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
        state.snoozedUntil[.low] = now.addingTimeInterval(3600)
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
}
