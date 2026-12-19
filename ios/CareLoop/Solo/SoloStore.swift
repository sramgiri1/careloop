import Foundation
import SQLite3

/// One private, device-local snapshot. Keep connections short-lived so no handle
/// survives between operations when the device locks.
final class SoloStore {
    enum Failure: Error {
        case sqlite(Int32)
        case unsupportedSchema(Int32)
        case invalidPayload
    }

    private let file: URL

    init(directory: URL? = nil) throws {
        let manager = FileManager.default
        let base = try directory ?? manager.url(
            for: .applicationSupportDirectory, in: .userDomainMask,
            appropriateFor: nil, create: true
        )
        // Never change protection or backup policy on a caller's whole directory.
        var folder = base.appendingPathComponent("CareLoopSolo", isDirectory: true)
        let protection: [FileAttributeKey: Any] = [.protectionKey: FileProtectionType.complete]
        try manager.createDirectory(at: folder, withIntermediateDirectories: true, attributes: protection)
        try manager.setAttributes(protection, ofItemAtPath: folder.path)
        var resourceValues = URLResourceValues()
        resourceValues.isExcludedFromBackup = true
        try folder.setResourceValues(resourceValues)

        file = folder.appendingPathComponent("solo.sqlite")
        try withDatabase { db in
            try manager.setAttributes(protection, ofItemAtPath: file.path)
            var protectedFile = file
            try protectedFile.setResourceValues(resourceValues)
            try transaction(db) {
                let version = try statement(db, "PRAGMA user_version") { query -> Int32 in
                    try check(sqlite3_step(query), expected: SQLITE_ROW)
                    return sqlite3_column_int(query, 0)
                }
                switch version {
                case 0:
                    try execute(db, """
                        CREATE TABLE snapshot (
                            id INTEGER PRIMARY KEY CHECK (id = 1),
                            payload BLOB NOT NULL
                        );
                        PRAGMA user_version = 1;
                        """)
                case 1:
                    break
                default:
                    throw Failure.unsupportedSchema(version)
                }
            }
        }
    }

    func load() throws -> SoloSnapshot {
        try withDatabase { db in
            try statement(db, "SELECT payload FROM snapshot WHERE id = 1") { query in
                let result = sqlite3_step(query)
                if result == SQLITE_DONE { return SoloSnapshot() }
                try check(result, expected: SQLITE_ROW)
                guard let bytes = sqlite3_column_blob(query, 0) else { throw Failure.invalidPayload }
                let data = Data(bytes: bytes, count: Int(sqlite3_column_bytes(query, 0)))
                return try JSONDecoder().decode(SoloSnapshot.self, from: data)
            }
        }
    }

    func save(_ value: SoloSnapshot) throws {
        let data = try JSONEncoder().encode(value)
        guard let size = Int32(exactly: data.count) else { throw Failure.invalidPayload }
        try withDatabase { db in
            try transaction(db) {
                try statement(db, "INSERT OR REPLACE INTO snapshot (id, payload) VALUES (1, ?)") { query in
                    try data.withUnsafeBytes { (buffer: UnsafeRawBufferPointer) in
                        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
                        try check(sqlite3_bind_blob(query, 1, buffer.baseAddress, size, transient))
                    }
                    try check(sqlite3_step(query), expected: SQLITE_DONE)
                }
            }
        }
    }

    /// Remove all content offline while retaining the empty, versioned schema.
    func erase() throws {
        try withDatabase { db in
            try transaction(db) { try execute(db, "DELETE FROM snapshot") }
        }
    }

    private func withDatabase<T>(_ body: (OpaquePointer) throws -> T) throws -> T {
        var handle: OpaquePointer?
        let status = sqlite3_open(file.path, &handle)
        defer { sqlite3_close(handle) }
        guard status == SQLITE_OK, let db = handle else { throw Failure.sqlite(status) }
        try check(sqlite3_busy_timeout(db, 3000))
        // Avoid a persistent WAL copy of previous snapshots.
        try execute(db, """
            PRAGMA journal_mode = DELETE;
            PRAGMA synchronous = FULL;
            PRAGMA secure_delete = ON;
            PRAGMA temp_store = MEMORY;
            """)
        return try body(db)
    }

    private func transaction(_ db: OpaquePointer, _ body: () throws -> Void) throws {
        try execute(db, "BEGIN IMMEDIATE")
        do {
            try body()
            try execute(db, "COMMIT")
        } catch {
            try? execute(db, "ROLLBACK")
            throw error
        }
    }

    private func execute(_ db: OpaquePointer, _ sql: String) throws {
        try check(sqlite3_exec(db, sql, nil, nil, nil))
    }

    private func statement<T>(
        _ db: OpaquePointer, _ sql: String, _ body: (OpaquePointer) throws -> T
    ) throws -> T {
        var query: OpaquePointer?
        try check(sqlite3_prepare_v2(db, sql, -1, &query, nil))
        guard let query else { throw Failure.sqlite(SQLITE_ERROR) }
        defer { sqlite3_finalize(query) }
        return try body(query)
    }

    private func check(_ status: Int32, expected: Int32 = SQLITE_OK) throws {
        guard status == expected else { throw Failure.sqlite(status) }
    }
}
