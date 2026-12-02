import Foundation
import SQLite3

/// Owned by LyricsService. Raw provider lyric text never enters this database.
final class LyricsStore {
    private let database: OpaquePointer
    private let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

    init?(url: URL) {
        var handle: OpaquePointer?
        guard sqlite3_open_v2(url.path, &handle, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX, nil) == SQLITE_OK,
              let handle else { if let handle { sqlite3_close(handle) }; return nil }
        sqlite3_busy_timeout(handle, 750)
        guard sqlite3_exec(handle, """
            CREATE TABLE IF NOT EXISTS imports (track TEXT PRIMARY KEY, format TEXT NOT NULL, body TEXT NOT NULL);
            CREATE TABLE IF NOT EXISTS misses (signature TEXT PRIMARY KEY, expires REAL NOT NULL);
            """, nil, nil, nil) == SQLITE_OK else { sqlite3_close(handle); return nil }
        database = handle
    }

    deinit { sqlite3_close(database) }

    func store(text: String, format: String, for track: String) throws {
        guard let s = statement("INSERT OR REPLACE INTO imports VALUES (?, ?, ?)") else { throw storageError }
        defer { sqlite3_finalize(s) }
        bind(track, to: s, index: 1)
        bind(format, to: s, index: 2)
        bind(text, to: s, index: 3)
        guard sqlite3_step(s) == SQLITE_DONE else { throw storageError }
    }

    func imported(for track: String) -> (format: String, text: String)? {
        guard let s = statement("SELECT format,body FROM imports WHERE track=?") else { return nil }
        defer { sqlite3_finalize(s) }
        bind(track, to: s, index: 1)
        guard sqlite3_step(s) == SQLITE_ROW else { return nil }
        return (String(cString: sqlite3_column_text(s, 0)), String(cString: sqlite3_column_text(s, 1)))
    }

    func isMissing(_ key: String, now: Date) -> Bool {
        guard let s = statement("SELECT expires FROM misses WHERE signature=?") else { return false }
        defer { sqlite3_finalize(s) }
        bind(key, to: s, index: 1)
        return sqlite3_step(s) == SQLITE_ROW && sqlite3_column_double(s, 0) > now.timeIntervalSince1970
    }

    func forgetMissing(_ key: String) {
        guard let s = statement("DELETE FROM misses WHERE signature=?") else { return }
        defer { sqlite3_finalize(s) }
        bind(key, to: s, index: 1)
        sqlite3_step(s)
    }

    func recordMissing(_ key: String, now: Date) {
        // Expired negative results may become available when the provider receives a new submission.
        sqlite3_exec(database, "DELETE FROM misses WHERE expires <= unixepoch()", nil, nil, nil)
        guard let s = statement("INSERT OR REPLACE INTO misses VALUES (?, ?)") else { return }
        defer { sqlite3_finalize(s) }
        bind(key, to: s, index: 1)
        sqlite3_bind_double(s, 2, now.addingTimeInterval(1_800).timeIntervalSince1970)
        sqlite3_step(s)
    }

    private var storageError: LyricsParseError { .invalid("Cadence could not save imported lyrics in its local library.") }

    private func statement(_ sql: String) -> OpaquePointer? {
        var statement: OpaquePointer?
        return sqlite3_prepare_v2(database, sql, -1, &statement, nil) == SQLITE_OK ? statement : nil
    }

    private func bind(_ string: String, to statement: OpaquePointer, index: Int32) {
        _ = string.withCString { sqlite3_bind_text(statement, index, $0, -1, transient) }
    }
}
