import XCTest
import SQLite3
@testable import CareLoop

final class SoloStoreTests: XCTestCase {
    private let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    private var folder: URL { directory.appendingPathComponent("CareLoopSolo", isDirectory: true) }
    private var file: URL { folder.appendingPathComponent("solo.sqlite") }

    override func tearDownWithError() throws {
        if FileManager.default.fileExists(atPath: directory.path) {
            try FileManager.default.removeItem(at: directory)
        }
        try super.tearDownWithError()
    }

    func testRoundTripReplacementAndOfflineErase() throws {
        let store = try SoloStore(directory: directory)
        XCTAssertEqual(try store.load(), SoloSnapshot())
        var snapshot = SoloSnapshot()
        snapshot.notes.append(SoloNote(text: "Thu noon · mañana"))
        try store.save(snapshot)
        XCTAssertEqual(try SoloStore(directory: directory).load(), snapshot)
        snapshot.notes[0].text = "replacement-marker"
        try store.save(snapshot)
        XCTAssertEqual(try store.load(), snapshot)
        try store.erase()
        try store.erase()
        XCTAssertEqual(try SoloStore(directory: directory).load(), SoloSnapshot())
        XCTAssertNil(try Data(contentsOf: file).range(of: Data("replacement-marker".utf8)))
    }

    func testFailedReplacementPreservesPriorSnapshot() throws {
        let store = try SoloStore(directory: directory)
        var original = SoloSnapshot()
        original.notes.append(SoloNote(text: "Original"))
        try store.save(original)
        try execute("""
            CREATE TRIGGER reject_write AFTER INSERT ON snapshot
            BEGIN SELECT RAISE(FAIL, 'forced failure'); END;
            """)
        XCTAssertThrowsError(try store.save(SoloSnapshot()))
        XCTAssertEqual(try store.load(), original)
    }

    func testCorruptionAndNewerSchemaFailClosed() throws {
        let store = try SoloStore(directory: directory)
        try execute("INSERT INTO snapshot VALUES (1, X'FF')")
        XCTAssertThrowsError(try store.load())
        try execute("PRAGMA user_version = 2")
        XCTAssertThrowsError(try SoloStore(directory: directory)) { error in
            guard case SoloStore.Failure.unsupportedSchema(2) = error else {
                return XCTFail("Expected an unsupported schema error")
            }
        }
    }

    func testBackupExclusionAndDeviceProtection() throws {
        let store = try SoloStore(directory: directory)
        try store.save(SoloSnapshot())
        for url in [folder, file] {
            XCTAssertEqual(try url.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup, true)
            #if !targetEnvironment(simulator)
            let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
            XCTAssertEqual(attributes[.protectionKey] as? FileProtectionType, .complete)
            #endif
        }
    }

    private func execute(_ sql: String) throws {
        var handle: OpaquePointer?
        let status = sqlite3_open(file.path, &handle)
        defer { sqlite3_close(handle) }
        XCTAssertEqual(status, SQLITE_OK)
        let db = try XCTUnwrap(handle)
        XCTAssertEqual(sqlite3_exec(db, sql, nil, nil, nil), SQLITE_OK)
    }
}
