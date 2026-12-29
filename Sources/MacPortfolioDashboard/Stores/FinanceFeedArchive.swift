import Foundation
import SQLite3

actor FinanceFeedArchive {
    private let url: URL
    private var database: OpaquePointer?
    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()
    private static let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

    init(directoryURL: URL? = nil) {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let directory = directoryURL ?? support.appendingPathComponent("MacPortfolioDashboard", isDirectory: true)
        url = directory.appendingPathComponent("finance-feed.sqlite3")
    }

    deinit { sqlite3_close(database) }

    func append(_ items: [FinanceFeedItem]) throws {
        guard !items.isEmpty else { return }
        let db = try open()
        try execute("BEGIN IMMEDIATE", database: db)
        do {
            try withStatement(Self.upsert, database: db) { statement in
                for item in items {
                    try bind(item, to: statement)
                    try finish(statement)
                    sqlite3_reset(statement)
                    sqlite3_clear_bindings(statement)
                }
            }
            try execute("COMMIT", database: db)
        } catch {
            try? execute("ROLLBACK", database: db)
            throw error
        }
    }

    func list(kind: FinanceFeedKind? = nil, savedOnly: Bool = false, query: String = "",
              limit: Int, offset: Int = 0,
              filter: (@Sendable (ArchivedFinanceFeedItem) -> Bool)? = nil) throws -> [ArchivedFinanceFeedItem] {
        guard limit > 0 else { return [] }
        return try withStatement("""
            SELECT payload, saved, translation, liked, read FROM feed_items
            WHERE hidden = 0 AND (?1 IS NULL OR kind = ?1) AND (?2 = 0 OR saved = 1)
                AND (?3 = '' OR instr(search_text, ?3) > 0 OR instr(lower(translation), ?3) > 0)
            ORDER BY published DESC, id ASC LIMIT ?4 OFFSET ?5
            """, database: open()) { statement in
            if let kind { sqlite3_bind_text(statement, 1, kind.rawValue, -1, Self.transient) }
            else { sqlite3_bind_null(statement, 1) }
            sqlite3_bind_int64(statement, 2, savedOnly ? 1 : 0)
            sqlite3_bind_text(statement, 3, query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(), -1, Self.transient)
            sqlite3_bind_int64(statement, 4, filter == nil ? Int64(limit) : -1)
            sqlite3_bind_int64(statement, 5, filter == nil ? Int64(max(0, offset)) : 0)
            var result: [ArchivedFinanceFeedItem] = []
            var remainingOffset = max(0, offset)
            while result.count < limit {
                let status = sqlite3_step(statement)
                if status == SQLITE_DONE { return result }
                guard status == SQLITE_ROW else { throw ArchiveError.database(status) }
                guard let bytes = sqlite3_column_blob(statement, 0) else { continue }
                let data = Data(bytes: bytes, count: Int(sqlite3_column_bytes(statement, 0)))
                let item = try decoder.decode(FinanceFeedItem.self, from: data)
                let translation = sqlite3_column_text(statement, 2).map { String(cString: $0) }
                let row = ArchivedFinanceFeedItem(
                    item: item, isSaved: sqlite3_column_int(statement, 1) != 0, translatedTitle: translation,
                    isLiked: sqlite3_column_int(statement, 3) != 0, isRead: sqlite3_column_int(statement, 4) != 0
                )
                if let filter {
                    guard filter(row) else { continue }
                    if remainingOffset > 0 { remainingOffset -= 1; continue }
                }
                result.append(row)
            }
            return result
        }
    }

    func toggleSaved(_ item: FinanceFeedItem) throws {
        try withStatement("""
            INSERT INTO feed_items (id, kind, published, payload, search_text, saved) VALUES (?1, ?2, ?3, ?4, ?5, 1)
            ON CONFLICT(id) DO UPDATE SET saved = 1 - saved
            """, database: open()) { statement in
            try bind(item, to: statement)
            try finish(statement)
        }
    }

    func toggleLiked(_ item: FinanceFeedItem) throws {
        try withStatement("""
            INSERT INTO feed_items (id, kind, published, payload, search_text, liked, saved)
            VALUES (?1, ?2, ?3, ?4, ?5, 1, 1)
            ON CONFLICT(id) DO UPDATE SET saved = CASE WHEN liked = 0 THEN 1 ELSE saved END, liked = 1 - liked
            """, database: open()) { statement in
            try bind(item, to: statement)
            try finish(statement)
        }
    }

    func markRead(_ item: FinanceFeedItem) throws {
        try withStatement("""
            INSERT INTO feed_items (id, kind, published, payload, search_text, read) VALUES (?1, ?2, ?3, ?4, ?5, 1)
            ON CONFLICT(id) DO UPDATE SET read = 1
            """, database: open()) { statement in
            try bind(item, to: statement)
            try finish(statement)
        }
    }

    func hide(_ item: FinanceFeedItem) throws {
        try withStatement("""
            INSERT INTO feed_items (id, kind, published, payload, search_text, hidden) VALUES (?1, ?2, ?3, ?4, ?5, 1)
            ON CONFLICT(id) DO UPDATE SET hidden = 1, saved = 0, liked = 0
            """, database: open()) { statement in
            try bind(item, to: statement)
            try finish(statement)
        }
    }

    func setTranslation(_ translation: String, for id: String) throws {
        try withStatement("UPDATE feed_items SET translation = ?1 WHERE id = ?2", database: open()) { statement in
            sqlite3_bind_text(statement, 1, translation, -1, Self.transient)
            sqlite3_bind_text(statement, 2, id, -1, Self.transient)
            try finish(statement)
        }
    }

    func deleteUnsaved(kind: FinanceFeedKind) throws {
        try withStatement("DELETE FROM feed_items WHERE kind = ?1 AND saved = 0 AND hidden = 0", database: open()) { statement in
            sqlite3_bind_text(statement, 1, kind.rawValue, -1, Self.transient)
            try finish(statement)
        }
    }

    private static let upsert = """
        INSERT INTO feed_items (id, kind, published, payload, search_text) VALUES (?1, ?2, ?3, ?4, ?5)
        ON CONFLICT(id) DO UPDATE SET published = excluded.published, payload = excluded.payload,
            search_text = excluded.search_text,
            translation = CASE WHEN search_text = excluded.search_text THEN translation ELSE NULL END
        """

    private func open() throws -> OpaquePointer {
        if let database { return database }
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        var handle: OpaquePointer?
        let status = sqlite3_open_v2(url.path, &handle, SQLITE_OPEN_CREATE | SQLITE_OPEN_READWRITE | SQLITE_OPEN_FULLMUTEX, nil)
        guard status == SQLITE_OK, let handle else { sqlite3_close(handle); throw ArchiveError.database(status) }
        do {
            sqlite3_busy_timeout(handle, 3_000)
            try execute("PRAGMA journal_mode=WAL", database: handle)
            try execute("""
                CREATE TABLE IF NOT EXISTS feed_items (
                    id TEXT PRIMARY KEY, kind TEXT NOT NULL, published REAL NOT NULL,
                    payload BLOB NOT NULL, search_text TEXT NOT NULL, saved INTEGER NOT NULL DEFAULT 0, translation TEXT,
                    liked INTEGER NOT NULL DEFAULT 0, read INTEGER NOT NULL DEFAULT 0, hidden INTEGER NOT NULL DEFAULT 0
                );
                CREATE INDEX IF NOT EXISTS feed_kind_date ON feed_items(kind, published DESC);
                CREATE INDEX IF NOT EXISTS feed_saved_date ON feed_items(saved, published DESC);
                """, database: handle)
            database = handle
            return handle
        } catch {
            sqlite3_close(handle)
            throw error
        }
    }

    private func execute(_ sql: String, database: OpaquePointer) throws {
        let status = sqlite3_exec(database, sql, nil, nil, nil)
        guard status == SQLITE_OK else { throw ArchiveError.database(status) }
    }

    private func withStatement<Value>(_ sql: String, database: OpaquePointer, _ action: (OpaquePointer) throws -> Value) throws -> Value {
        var statement: OpaquePointer?
        let status = sqlite3_prepare_v2(database, sql, -1, &statement, nil)
        guard status == SQLITE_OK, let statement else { throw ArchiveError.database(status) }
        defer { sqlite3_finalize(statement) }
        return try action(statement)
    }

    private func bind(_ item: FinanceFeedItem, to statement: OpaquePointer) throws {
        let data = try encoder.encode(item)
        sqlite3_bind_text(statement, 1, item.id, -1, Self.transient)
        sqlite3_bind_text(statement, 2, item.kind.rawValue, -1, Self.transient)
        sqlite3_bind_double(statement, 3, item.publishedAt.timeIntervalSince1970)
        let status = data.withUnsafeBytes { sqlite3_bind_blob(statement, 4, $0.baseAddress, Int32(data.count), Self.transient) }
        guard status == SQLITE_OK else { throw ArchiveError.database(status) }
        let search = [item.title, item.summary ?? "", item.outlet, item.symbol ?? ""].joined(separator: "\n").lowercased()
        sqlite3_bind_text(statement, 5, search, -1, Self.transient)
    }

    private func finish(_ statement: OpaquePointer) throws {
        let status = sqlite3_step(statement)
        guard status == SQLITE_DONE else { throw ArchiveError.database(status) }
    }

    enum ArchiveError: LocalizedError {
        case database(Int32)

        var errorDescription: String? {
            switch self { case .database(let code): "资讯归档暂不可用（SQLite \(code)）" }
        }
    }
}
