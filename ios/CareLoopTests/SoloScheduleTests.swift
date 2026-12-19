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

    func testPilot2027MadridGapAndFoldRequireExplicitResolution() throws {
        XCTAssertThrowsError(try SoloTime(year: 2027, month: 3, day: 28, hour: 2, minute: 30, zoneID: madrid)) { error in
            guard case SoloScheduleError.nonexistentTime = error else {
                return XCTFail("Expected a nonexistent local time, got \(error)")
            }
        }
        XCTAssertThrowsError(try SoloTime(year: 2027, month: 10, day: 31, hour: 2, minute: 30, zoneID: madrid)) { error in
            guard case SoloScheduleError.chooseOffset = error else {
                return XCTFail("Expected an explicit offset choice, got \(error)")
            }
        }
        let summer = try SoloTime(year: 2027, month: 10, day: 31, hour: 2, minute: 30, zoneID: madrid, offsetSeconds: 7200)
        let winter = try SoloTime(year: 2027, month: 10, day: 31, hour: 2, minute: 30, zoneID: madrid, offsetSeconds: 3600)
        XCTAssertEqual(try XCTUnwrap(winter.instant).timeIntervalSince(XCTUnwrap(summer.instant)), 3600)
        XCTAssertEqual(try JSONDecoder().decode(SoloTime.self, from: JSONEncoder().encode(winter)), winter)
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

    func testWeeklyCompletionSkipAndEditSurviveRefreshAndExtendHorizon() throws {
        let anchor = try SoloTime(year: 2027, month: 1, day: 1, hour: 12, minute: 0, zoneID: madrid)
        let template = SoloItem(personID: UUID(), kind: .promise, action: "Book Friday ride", deadline: anchor)
        var snapshot = SoloSnapshot()
        snapshot.series.append(SoloSeries(template: template, anchor: anchor))
        SoloSchedule.refresh(&snapshot, now: try XCTUnwrap(anchor.instant))
        XCTAssertEqual(snapshot.items.count, 8)

        var completed = try XCTUnwrap(snapshot.items.first { $0.occurrenceDate == "2027-01-01" })
        completed.status = .completed
        snapshot.save(completed)
        SoloSchedule.skip(try XCTUnwrap(snapshot.items.first { $0.occurrenceDate == "2027-01-08" }), in: &snapshot)
        var edited = try XCTUnwrap(snapshot.items.first { $0.occurrenceDate == "2027-01-15" })
        edited.action = "Confirm Friday ride"
        SoloSchedule.editOnce(edited, in: &snapshot)
        snapshot = try JSONDecoder().decode(SoloSnapshot.self, from: JSONEncoder().encode(snapshot))
        let later = try SoloTime(year: 2027, month: 1, day: 15, hour: 0, minute: 0, zoneID: madrid)
        SoloSchedule.refresh(&snapshot, now: try XCTUnwrap(later.instant))

        XCTAssertEqual(snapshot.items.first { $0.id == completed.id }, completed)
        XCTAssertFalse(snapshot.items.contains { $0.occurrenceDate == "2027-01-08" })
        let upcoming = snapshot.items.filter { $0.status == .open }.sorted { ($0.occurrenceDate ?? "") < ($1.occurrenceDate ?? "") }
        XCTAssertEqual(upcoming.count, 8)
        XCTAssertEqual(upcoming.first?.id, edited.id)
        XCTAssertEqual(upcoming.first?.action, "Confirm Friday ride")
        XCTAssertEqual(upcoming.dropFirst().first?.action, "Book Friday ride")
        XCTAssertEqual(snapshot.series.first?.scheduledThrough, "2027-03-05")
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
