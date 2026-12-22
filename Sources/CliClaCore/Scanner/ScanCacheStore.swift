import Foundation
import SQLite3

private let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

/// SQLite-backed store for incremental scan metadata snapshots and cached AI verdicts
/// (so repeated audits of previously classified gray-zone paths cost 0 tokens).
public actor ScanCacheStore {
    private nonisolated(unsafe) var db: OpaquePointer?
    public let databasePath: String

    public init(databasePath: String? = nil) {
        let resolvedPath: String
        if let databasePath {
            resolvedPath = databasePath
        } else {
            let supportDir = "\(NSHomeDirectory())/Library/Application Support/CliCla"
            try? FileManager.default.createDirectory(atPath: supportDir, withIntermediateDirectories: true)
            resolvedPath = "\(supportDir)/cache.sqlite"
        }
        self.databasePath = resolvedPath
        self.db = Self.openDatabase(at: resolvedPath)
    }

    deinit {
        if let db {
            sqlite3_close(db)
        }
    }

    private static func openDatabase(at path: String) -> OpaquePointer? {
        var handle: OpaquePointer?
        guard sqlite3_open(path, &handle) == SQLITE_OK, let handle else {
            return nil
        }

        // The app and the command line tool may write at the same time.
        sqlite3_busy_timeout(handle, 3000)
        let schema = """
        CREATE TABLE IF NOT EXISTS folder_snapshots (
            path TEXT PRIMARY KEY,
            allocated_bytes INTEGER NOT NULL,
            file_count INTEGER NOT NULL,
            last_modified REAL NOT NULL,
            scanned_at REAL NOT NULL
        );
        CREATE TABLE IF NOT EXISTS ai_verdicts (
            sanitized_path TEXT PRIMARY KEY,
            suggested_risk TEXT NOT NULL,
            category TEXT NOT NULL,
            explanation TEXT NOT NULL,
            consequence TEXT NOT NULL,
            recommended_action TEXT NOT NULL,
            cached_at REAL NOT NULL
        );
        """
        sqlite3_exec(handle, schema, nil, nil, nil)
        return handle
    }

    /// With `roots` the snapshot replaces everything known below them, so deleted folders are forgotten.
    /// The roots stay in the table: a folder that appears later is then recognized as new.
    public func saveSnapshots(_ nodes: [ScannedNode], roots: [String] = []) {
        guard let db else { return }
        let sql = """
        INSERT OR REPLACE INTO folder_snapshots
        (path, allocated_bytes, file_count, last_modified, scanned_at)
        VALUES (?, ?, ?, ?, ?);
        """
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else { return }
        defer { sqlite3_finalize(stmt) }

        let now = Date().timeIntervalSince1970
        guard sqlite3_exec(db, "BEGIN IMMEDIATE;", nil, nil, nil) == SQLITE_OK else { return }
        for root in roots {
            for sql in ["DELETE FROM folder_snapshots WHERE path = ?1 OR substr(path, 1, length(?1) + 1) = ?1 || '/';",
                        "INSERT OR REPLACE INTO folder_snapshots VALUES (?1, 0, 0, 0, 0);"] {
                var edit: OpaquePointer?
                guard sqlite3_prepare_v2(db, sql, -1, &edit, nil) == SQLITE_OK else { continue }
                sqlite3_bind_text(edit, 1, (root as NSString).utf8String, -1, transient)
                sqlite3_step(edit)
                sqlite3_finalize(edit)
            }
        }
        for node in nodes {
            sqlite3_reset(stmt)
            sqlite3_bind_text(stmt, 1, (node.path as NSString).utf8String, -1, transient)
            sqlite3_bind_int64(stmt, 2, node.allocatedBytes)
            sqlite3_bind_int64(stmt, 3, Int64(node.fileCount))
            sqlite3_bind_double(stmt, 4, node.lastModified.timeIntervalSince1970)
            sqlite3_bind_double(stmt, 5, now)
            sqlite3_step(stmt)
        }
        sqlite3_exec(db, "COMMIT;", nil, nil, nil)
    }

    public func loadPreviousBytes() -> [String: Int64] {
        guard let db else { return [:] }
        let sql = "SELECT path, allocated_bytes FROM folder_snapshots;"
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else { return [:] }
        defer { sqlite3_finalize(stmt) }

        var map: [String: Int64] = [:]
        while sqlite3_step(stmt) == SQLITE_ROW {
            if let cStr = sqlite3_column_text(stmt, 0) {
                let path = String(cString: cStr)
                let bytes = sqlite3_column_int64(stmt, 1)
                map[path] = bytes
            }
        }
        return map
    }

    public func cacheAIVerdict(sanitizedPath: String, verdict: AIVerdict) {
        guard let db else { return }
        let sql = """
        INSERT OR REPLACE INTO ai_verdicts
        (sanitized_path, suggested_risk, category, explanation, consequence, recommended_action, cached_at)
        VALUES (?, ?, ?, ?, ?, ?, ?);
        """
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else { return }
        defer { sqlite3_finalize(stmt) }

        sqlite3_bind_text(stmt, 1, (sanitizedPath as NSString).utf8String, -1, transient)
        sqlite3_bind_text(stmt, 2, (verdict.suggestedRisk as NSString).utf8String, -1, transient)
        sqlite3_bind_text(stmt, 3, (verdict.category as NSString).utf8String, -1, transient)
        sqlite3_bind_text(stmt, 4, (verdict.explanation as NSString).utf8String, -1, transient)
        sqlite3_bind_text(stmt, 5, (verdict.consequence as NSString).utf8String, -1, transient)
        sqlite3_bind_text(stmt, 6, (verdict.recommendedAction as NSString).utf8String, -1, transient)
        sqlite3_bind_double(stmt, 7, Date().timeIntervalSince1970)
        sqlite3_step(stmt)
    }

    public func cachedAIVerdict(for sanitizedPath: String, itemID: String, maxAgeDays: Int = 30) -> AIVerdict? {
        guard let db else { return nil }
        let sql = """
        SELECT suggested_risk, category, explanation, consequence, recommended_action, cached_at
        FROM ai_verdicts WHERE sanitized_path = ?;
        """
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else { return nil }
        defer { sqlite3_finalize(stmt) }

        sqlite3_bind_text(stmt, 1, (sanitizedPath as NSString).utf8String, -1, transient)
        guard sqlite3_step(stmt) == SQLITE_ROW else { return nil }

        let cachedAt = sqlite3_column_double(stmt, 5)
        let ageDays = (Date().timeIntervalSince1970 - cachedAt) / 86400.0
        if ageDays > Double(maxAgeDays) { return nil }

        func col(_ idx: Int32) -> String {
            sqlite3_column_text(stmt, idx).map { String(cString: $0) } ?? ""
        }

        return AIVerdict(
            itemId: itemID,
            suggestedRisk: col(0),
            category: col(1),
            explanation: col(2),
            consequence: col(3),
            recommendedAction: col(4)
        )
    }
}
