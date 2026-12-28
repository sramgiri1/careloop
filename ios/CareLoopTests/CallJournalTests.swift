import XCTest
@testable import CareLoop

final class CallJournalTests: XCTestCase {
    @MainActor
    func testErasureOnlyClearsSelectedAccount() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let journal = CallJournal(directory: dir)
        for id in ["one", "two"] {
            try journal.load(userID: id, circleID: "shared", receiverID: "same")
            try journal.add(id)
        }
        try journal.eraseAccount("one")
        XCTAssertFalse(journal.isLoaded)
        try journal.load(userID: "one", circleID: "shared", receiverID: "same")
        XCTAssertTrue(journal.questions.isEmpty)
        try journal.load(userID: "two", circleID: "shared", receiverID: "same")
        XCTAssertEqual(journal.questions.map(\.text), ["two"])
    }

    @MainActor
    func testQuestionAndCallBoundaries() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let journal = CallJournal(directory: dir)
        XCTAssertThrowsError(try journal.add("Before authorization"))
        try journal.load(userID: "a", circleID: "b", receiverID: "dad")
        XCTAssertNil(journal.checkpoint)
        XCTAssertThrowsError(try journal.add("   "))
        XCTAssertThrowsError(try journal.add(String(repeating: "a", count: 2001)))
        try journal.add("  Return trip? ")
        let mark = Date(timeIntervalSince1970: 1_760_000_000)
        try journal.markCall(at: mark)
        XCTAssertThrowsError(try journal.markCall(at: mark.addingTimeInterval(-1)))
        let old = journal.session
        journal.lock()
        XCTAssertFalse(journal.isLoaded)
        XCTAssertNotEqual(journal.session, old)
        XCTAssertTrue(journal.questions.isEmpty)
        XCTAssertNil(journal.checkpoint)
        XCTAssertThrowsError(try journal.markCall(at: mark))
        for (user, circle, receiver) in [("x", "b", "dad"), ("a", "y", "dad"), ("a", "b", "mum")] {
            try journal.load(userID: user, circleID: circle, receiverID: receiver)
            XCTAssertTrue(journal.questions.isEmpty)
            XCTAssertNil(journal.checkpoint)
        }
        let reopened = CallJournal(directory: dir)
        try reopened.load(userID: "a", circleID: "b", receiverID: "dad")
        XCTAssertEqual(reopened.questions.map(\.text), ["Return trip?"])
        XCTAssertEqual(reopened.checkpoint, mark)
        XCTAssertThrowsError(try reopened.load(userID: "", circleID: "b", receiverID: "dad"))
        XCTAssertFalse(reopened.isLoaded)
        XCTAssertTrue(reopened.questions.isEmpty)
    }

    @MainActor
    func testStorageProtectionAndUnreadableFilePreservation() async throws {
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? fm.removeItem(at: dir) }
        let journal = CallJournal(directory: dir)
        try journal.load(userID: "a", circleID: "b", receiverID: "dad")
        try journal.add("Private question")
        let file = try XCTUnwrap(fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil).first)
        for url in [dir, file] {
            XCTAssertEqual(try url.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup, true)
            #if !targetEnvironment(simulator)
            let attributes = try fm.attributesOfItem(atPath: url.path)
            XCTAssertEqual(attributes[.protectionKey] as? FileProtectionType, .complete)
            #endif
        }
        let bytes = Data([255])
        try bytes.write(to: file)
        XCTAssertThrowsError(try journal.load(userID: "a", circleID: "b", receiverID: "dad"))
        XCTAssertFalse(journal.isLoaded)
        XCTAssertThrowsError(try journal.add("Must never overwrite"))
        XCTAssertEqual(try Data(contentsOf: file), bytes)
    }
}
