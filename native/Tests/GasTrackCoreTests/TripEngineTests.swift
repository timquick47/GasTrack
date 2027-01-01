import XCTest
@testable import GasTrackCore

final class TripEngineTests: XCTestCase {
    private let base = Date(timeIntervalSince1970: 1_800_000_000)
    func fix(_ sec: Double, _ meters: Double, speed: Double?, accuracy: Double = 5) -> Fix {
        Fix(time: base.addingTimeInterval(sec), accuracy: accuracy, speed: speed, lat: 0, lon: meters / 111_195)
    }
    func testDriveStopsAfterParkingButNotAtTrafficLight() throws {
        var e = TripEngine()
        for i in stride(from: 0, through: 30, by: 5) { XCTAssertNil(e.accept(fix(Double(i), Double(i*12), speed: 12))) }
        XCTAssertNotNil(e.active)
        for i in stride(from: 35, to: 210, by: 5) { XCTAssertNil(e.accept(fix(Double(i), 364, speed: 0))) }
        let trip = try XCTUnwrap(e.accept(fix(210, 364, speed: 0)))
        XCTAssertEqual(trip.meters, 360, accuracy: 1)
        XCTAssertEqual(trip.ended, base.addingTimeInterval(30))
        XCTAssertNil(e.finish())
    }
    func testWalkingThresholdAndPoorAccuracy() {
        var e = TripEngine()
        for i in 0...30 { XCTAssertNil(e.accept(fix(Double(i), Double(i*2), speed: 10.0/3.6))) }
        XCTAssertNil(e.active)
        for i in 31...50 { XCTAssertNil(e.accept(fix(Double(i), Double(i*12), speed: 12, accuracy: 90))) }
        XCTAssertNil(e.active)
    }
    func testWalkingAwayDoesNotAddDistance() throws {
        var e = TripEngine()
        for i in [0,5,10,15] { _ = e.accept(fix(Double(i), Double(i*10), speed:10)) }
        for i in stride(from:20, to:195, by:5) {
            XCTAssertNil(e.accept(fix(Double(i), 150 + Double(i-15)*1.7, speed:1.7)))
        }
        let t = try XCTUnwrap(e.accept(fix(195, 456, speed:0)))
        XCTAssertEqual(t.meters, 150, accuracy:1)
    }
    func testGapsAreNotCountedAsDrivenDistance() throws {
        var e = TripEngine()
        for i in [0,5,10,15] { _ = e.accept(fix(Double(i), Double(i*10), speed: 10)) }
        _ = e.accept(fix(100, 900, speed: 10))
        let t = try XCTUnwrap(e.finish())
        XCTAssertEqual(t.meters, 150, accuracy: 1)
    }
    func testGPSJumpIgnoredAndRestorationKeepsTripID() throws {
        var e = TripEngine()
        for i in [0,5,10,15] { _ = e.accept(fix(Double(i), Double(i*10), speed: 10)) }
        _ = e.accept(fix(16, 9_000, speed: 10))
        let state = try XCTUnwrap(e.active)
        var restored = TripEngine(restore: state)
        let t = try XCTUnwrap(restored.finish())
        XCTAssertEqual(t.id, state.id)
        XCTAssertEqual(t.meters, 150, accuracy: 1)
    }
    func testLedger() throws {
        XCTAssertEqual(Ledger.cents(km: 28, rate: 6, price: 1.50), 252)
        let sunday = try XCTUnwrap(ISO8601DateFormatter().date(from:"2026-12-06T05:00:00Z"))
        let w = try XCTUnwrap(Ledger.week(sunday))
        XCTAssertEqual(Ledger.day(w.start), "2026-12-06")
        XCTAssertEqual(Ledger.day(w.end), "2026-12-13")
        XCTAssertEqual(Ledger.day(sunday.addingTimeInterval(-1)), "2026-12-05")
    }
}
