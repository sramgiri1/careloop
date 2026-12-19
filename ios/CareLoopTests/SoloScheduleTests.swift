import XCTest
@testable import CareLoop

final class SoloScheduleTests: XCTestCase {
    private let madrid = "Europe/Madrid"

    func testGapFoldAndDateOnly() throws {
        XCTAssertThrowsError(try SoloTime(year: 2026, month: 3, day: 29, hour: 2, minute: 30, zoneID: madrid))
        XCTAssertThrowsError(try SoloTime(year: 2026, month: 10, day: 25, hour: 2, minute: 30, zoneID: madrid))
        let earlier = try SoloTime(year: 2026, month: 10, day: 25, hour: 2, minute: 30, zoneID: madrid, offsetSeconds: 7200)
        let later = try SoloTime(year: 2026, month: 10, day: 25, hour: 2, minute: 30, zoneID: madrid, offsetSeconds: 3600)
        XCTAssertEqual(try XCTUnwrap(later.instant).timeIntervalSince(XCTUnwrap(earlier.instant)), 3600)
        XCTAssertNil(try SoloTime(year: 2026, month: 3, day: 29, zoneID: madrid).instant)
        XCTAssertThrowsError(try SoloTime(year: 2026, month: 2, day: 30, zoneID: madrid))
    }

    func testMadridNoonAcrossDifferentUnitedStatesTransitionDates() throws {
        let newYork = try XCTUnwrap(TimeZone(identifier: "America/New_York"))
        var viewer = SoloSchedule.utc
        viewer.timeZone = newYork
        for (day, expectedHour) in [(1, 6), (15, 7), (30, 6)] {
            let time = try SoloTime(year: 2026, month: 3, day: day, hour: 12, minute: 0, zoneID: madrid)
            XCTAssertEqual(viewer.component(.hour, from: try XCTUnwrap(time.instant)), expectedHour)
            XCTAssertTrue(time.display(in: newYork).contains("Europe/Madrid"))
            XCTAssertTrue(time.display(in: newYork).contains("America/New_York"))
        }
    }

    func testWeeklyGapAndExceptionPersistence() throws {
        let anchor = try SoloTime(year: 2026, month: 3, day: 22, hour: 2, minute: 30, zoneID: madrid)
        var snapshot = SoloSnapshot()
        let template = SoloItem(personID: UUID(), kind: .promise, action: "Book ride", deadline: anchor)
        snapshot.series.append(SoloSeries(template: template, anchor: anchor))
        let now = try XCTUnwrap(anchor.instant)
        SoloSchedule.refresh(&snapshot, now: now)
        XCTAssertEqual(snapshot.items.count, 8)
        let gap = try XCTUnwrap(snapshot.items.first { $0.occurrenceDate == "2026-03-29" })
        XCTAssertTrue(gap.unscheduled)
        XCTAssertNil(gap.deadline)
        var april = try XCTUnwrap(snapshot.items.first { $0.occurrenceDate == "2026-04-05" })
        XCTAssertEqual(april.deadline?.hour, 2)
        XCTAssertEqual(april.deadline?.offsetSeconds, 7200)
        april.action = "Confirm ride"
        SoloSchedule.editOnce(april, in: &snapshot)
        SoloSchedule.skip(gap, in: &snapshot)
        let before = snapshot
        SoloSchedule.refresh(&snapshot, now: now)
        XCTAssertEqual(snapshot, before)
        XCTAssertEqual(snapshot.items.first { $0.id == april.id }?.action, "Confirm ride")
        XCTAssertEqual(snapshot.items.first { $0.occurrenceDate == "2026-04-12" }?.action, "Book ride")
    }

    func testReminderPlanSelectsEarliest48AndHonorsDenial() {
        let now = Date()
        let person = UUID()
        var items = (1...50).map { number in
            SoloItem(personID: person, kind: .question, action: "Check in",
                     reminder: .custom(now.addingTimeInterval(Double(number) * 60)))
        }
        items[0].status = .completed
        let selected = SoloReminders.plan(Array(items.reversed()), now: now, authorized: true)
        XCTAssertEqual(selected.map { $0.0 }, Array(items[1...48]).map { $0.id })
        XCTAssertTrue(SoloReminders.plan(items, now: now, authorized: false).isEmpty)
    }

    func testDeadlineAndCallRemindersUseSeparateTimes() throws {
        let due = try SoloTime(year: 2026, month: 3, day: 12, hour: 12, minute: 0, zoneID: madrid)
        let trip = try SoloTime(year: 2026, month: 3, day: 13, hour: 9, minute: 0, zoneID: madrid)
        var item = SoloItem(personID: UUID(), kind: .promise, action: "Book", deadline: due, eventTime: trip)
        XCTAssertEqual(SoloReminder.before(seconds: 3600).fireDate(for: item), due.instant?.addingTimeInterval(-3600))
        item.kind = .call
        XCTAssertEqual(SoloReminder.atDeadline.fireDate(for: item), trip.instant)
    }
}
