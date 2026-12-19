import XCTest
@testable import CareLoop

final class SoloDomainTests: XCTestCase {
    private let dad = SoloPerson(nickname: "Dad", zoneID: "Europe/Madrid")
    private let mum = SoloPerson(nickname: "Mum", zoneID: "America/New_York")

    private func household() -> SoloSnapshot {
        var snapshot = SoloSnapshot()
        snapshot.people = [dad, mum]
        return snapshot
    }

    private func reopen(_ snapshot: SoloSnapshot) throws -> SoloSnapshot {
        try JSONDecoder().decode(SoloSnapshot.self, from: JSONEncoder().encode(snapshot))
    }

    func testS10ChangesSinceCallArePerPersonAndReadingDoesNotAdvanceCheckpoint() throws {
        var snapshot = household()
        var ride = SoloItem(personID: dad.id, kind: .promise, action: "Book ride")
        snapshot.markCall(mum.id)
        let question = SoloItem(personID: mum.id, kind: .question, action: "Need a ride?")
        snapshot.save(ride)
        snapshot.save(question)
        snapshot.markCall(dad.id)
        XCTAssertTrue(snapshot.changes(dad.id).isEmpty)

        ride.action = "Book Friday ride"
        snapshot.save(ride)
        ride.status = .completed
        snapshot.save(ride)

        var pickup = SoloItem(personID: dad.id, kind: .promise, action: "Pick up groceries")
        pickup.sharedID = UUID()
        pickup.status = .shared
        // The source predates the checkpoint, but the import is new.
        let source = Date(timeIntervalSince1970: 100)
        XCTAssertTrue(snapshot.applyShared(pickup, version: 2, sourceTime: source))
        let committed = snapshot.events
        XCTAssertFalse(snapshot.applyShared(pickup, version: 2, sourceTime: source))
        XCTAssertEqual(snapshot.events, committed)

        let first = snapshot.changes(dad.id)
        XCTAssertEqual(first.count, 2)
        XCTAssertEqual(first.filter { $0.itemID == ride.id }.map(\.change), [.completed])
        let imported = try XCTUnwrap(first.first { $0.itemID == pickup.id })
        XCTAssertEqual(imported.change, .handoff)
        XCTAssertEqual(imported.sharedVersion, 2)
        XCTAssertEqual(imported.sourceTime, source)
        XCTAssertTrue(first.allSatisfy { $0.personID == dad.id })
        XCTAssertEqual(snapshot.changes(dad.id), first)
        XCTAssertEqual(snapshot.changes(mum.id).map(\.itemID), [question.id])

        snapshot.markCall(dad.id)
        snapshot = try reopen(snapshot)
        XCTAssertTrue(snapshot.changes(dad.id).isEmpty)
        XCTAssertFalse(snapshot.applyShared(pickup, version: 2, sourceTime: source))
        XCTAssertTrue(snapshot.changes(dad.id).isEmpty)
        snapshot.removeItem(ride.id)
        snapshot = try reopen(snapshot)
        XCTAssertFalse(snapshot.events.contains { $0.itemID == ride.id })
        XCTAssertFalse(snapshot.items.contains { $0.id == ride.id })
        XCTAssertEqual(snapshot.changes(mum.id).map(\.itemID), [question.id])
    }

    func testMovingAnItemClearsPriorHistoryAndAddsItForNewPerson() throws {
        var snapshot = household()
        snapshot.markCall(dad.id)
        var item = SoloItem(personID: dad.id, kind: .promise, action: "Book ride")
        snapshot.save(item)
        item.action = "Book Friday ride"
        snapshot.save(item)
        let previous = try XCTUnwrap(snapshot.events.last).sequence
        snapshot.markCall(mum.id)
        item.personID = mum.id
        snapshot.save(item)

        snapshot = try reopen(snapshot)
        XCTAssertEqual(snapshot.items, [item])
        XCTAssertTrue(snapshot.changes(dad.id).isEmpty)
        XCTAssertEqual(snapshot.events.count, 1)
        let addition = try XCTUnwrap(snapshot.changes(mum.id).first)
        XCTAssertEqual(addition.itemID, item.id)
        XCTAssertEqual(addition.personID, mum.id)
        XCTAssertEqual(addition.change, .added)
        XCTAssertGreaterThan(addition.sequence, previous)
        XCTAssertEqual(snapshot.displayName(mum.id), "Mum")
    }

    func testDeletingMultiPersonSourceDetachesBothConfirmedItems() throws {
        var snapshot = household()
        let note = SoloNote(text: "Dad needs a ride. Ask Mum.", personIDs: [dad.id, mum.id])
        snapshot.notes.append(note)
        snapshot.save(SoloItem(personID: dad.id, kind: .promise, action: "Book ride", noteID: note.id))
        snapshot.save(SoloItem(personID: mum.id, kind: .question, action: "Need a ride?", noteID: note.id))
        let ids = snapshot.items.map(\.id)
        snapshot.removeNote(note.id)
        snapshot = try reopen(snapshot)
        XCTAssertTrue(snapshot.notes.isEmpty)
        XCTAssertEqual(snapshot.items.map(\.id), ids)
        XCTAssertTrue(snapshot.items.allSatisfy { $0.noteID == nil })
    }
}

extension SoloDomainTests {
    func testRecapKeepsBookingDeadlineSeparateFromTripAndQuestion() throws {
        var data = household()
        let source = SoloNote(text: "Book Friday ride by noon Thursday. Ask Mum about Friday.")
        data.save(source)
        let booking = try SoloTime(year: 2026, month: 12, day: 24, hour: 12, minute: 0, zoneID: dad.zoneID)
        let ride = try SoloTime(year: 2026, month: 12, day: 25, zoneID: dad.zoneID)
        data.save(SoloItem(personID: dad.id, kind: .promise, action: "Book ride",
                           noteID: source.id, deadline: booking, eventTime: ride, reminder: .atDeadline))
        data.save(SoloItem(personID: mum.id, kind: .question, action: "Need transport?", noteID: source.id))
        let restored = try reopen(data)
        XCTAssertEqual(restored.items.count, 2)
        let promise = try XCTUnwrap(restored.items.first { $0.personID == dad.id })
        let question = try XCTUnwrap(restored.items.first { $0.personID == mum.id })
        XCTAssertEqual(promise.reminder?.fireDate(for: promise), booking.instant)
        XCTAssertEqual(promise.eventTime?.day, 25)
        XCTAssertEqual(question.kind, .question)
        XCTAssertNil(question.reminder)
        XCTAssertNil(question.deadline)
        XCTAssertFalse(try XCTUnwrap(restored.notes.first).reviewed)
    }

    func testDuplicateDisplayNameRequiresDisambiguation() {
        var data = household()
        var another = SoloPerson(nickname: "dad", zoneID: "Asia/Tokyo")
        XCTAssertFalse(data.save(another))
        another.label = "Tokyo"
        XCTAssertTrue(data.save(another))
        XCTAssertEqual(data.displayName(another.id), "dad · Tokyo")
        XCTAssertFalse(data.save(SoloPerson(nickname: "  ", zoneID: "Asia/Tokyo")))
    }
}
