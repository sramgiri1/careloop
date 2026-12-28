import XCTest
@testable import CareLoop

final class AppointmentTests: XCTestCase {
    func testMadridSkippedAndRepeatedTimes() throws {
        let madrid = try XCTUnwrap(TimeZone(identifier: "Europe/Madrid"))
        let iso = ISO8601DateFormatter()
        let gap = try XCTUnwrap(iso.date(from: "2027-03-28T02:30:00Z"))
        XCTAssertTrue(AppointmentClock.matches(gap, in: madrid).isEmpty)
        let fold = try XCTUnwrap(iso.date(from: "2027-10-31T02:30:00Z"))
        let choices = AppointmentClock.matches(fold, in: madrid)
        XCTAssertEqual(choices.map { iso.string(from: $0) },
                       ["2027-10-31T00:30:00Z", "2027-10-31T01:30:00Z"])
        XCTAssertTrue(choices.allSatisfy { AppointmentClock.wall($0, in: madrid) == fold })
    }

    func testViewerPreviousDayAndHalfHourOffset() throws {
        let india = try XCTUnwrap(TimeZone(identifier: "Asia/Kolkata"))
        let eastern = try XCTUnwrap(TimeZone(identifier: "America/New_York"))
        let iso = ISO8601DateFormatter()
        let local = try XCTUnwrap(iso.date(from: "2027-01-08T10:00:00Z"))
        let starts = AppointmentClock.matches(local, in: india)
        XCTAssertEqual(starts.count, 1)
        let instant = try XCTUnwrap(starts.first)
        XCTAssertEqual(iso.string(from: instant), "2027-01-08T04:30:00Z")
        XCTAssertEqual(iso.string(from: AppointmentClock.wall(instant, in: eastern)), "2027-01-07T23:30:00Z")
    }
}
