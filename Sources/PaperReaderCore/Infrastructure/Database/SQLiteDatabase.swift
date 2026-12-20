//
//  SQLiteDatabase.swift
//  PaperReaderCore
//
//  作用：封装本机 SQLite3 数据库连接、串行队列事务、FTS5 全文索引及版本化 Schema 迁移。
//  运行：由 AppContainer 在应用启动时以 Application Support 下的 sqlite 文件初始化。
//  输入：SQL 语句与参数绑定（SQLiteBinding）。
//  输出：查询结果行字典或事务执行结果。
//  注意事项：所有表结构演进必须通过新增 migrateV* 增量完成；迁移内不可在 queue.sync 闭包内部嵌套调用 execute。
//

import Foundation
import SQLite3

public enum SQLiteBinding: Sendable {
    case text(String)
    case int(Int64)
    case double(Double)
    case blob(Data)
    case null
}

public enum SQLiteValue: Equatable, Sendable {
    case text(String)
    case int(Int64)
    case double(Double)
    case blob(Data)
    case null

    var stringValue: String? {
        if case .text(let value) = self {
            return value
        }
        return nil
    }

    var intValue: Int64? {
        if case .int(let value) = self {
            return value
        }
        return nil
    }

    var doubleValue: Double? {
        if case .double(let value) = self {
            return value
        }
        return nil
    }

    var dataValue: Data? {
        if case .blob(let value) = self {
            return value
        }
        return nil
    }
}

public struct SQLiteTransaction {
    fileprivate let executeClosure: (String, [SQLiteBinding]) throws -> Void
    fileprivate let executeReturningChangesClosure: (String, [SQLiteBinding]) throws -> Int
    fileprivate let queryClosure: (String, [SQLiteBinding]) throws -> [[String: SQLiteValue]]

    fileprivate init(
        execute: @escaping (String, [SQLiteBinding]) throws -> Void,
        executeReturningChanges: @escaping (String, [SQLiteBinding]) throws -> Int,
        query: @escaping (String, [SQLiteBinding]) throws -> [[String: SQLiteValue]]
    ) {
        self.executeClosure = execute
        self.executeReturningChangesClosure = executeReturningChanges
        self.queryClosure = query
    }

    public func execute(_ sql: String, bindings: [SQLiteBinding] = []) throws {
        try executeClosure(sql, bindings)
    }

    @discardableResult
    public func executeReturningChanges(_ sql: String, bindings: [SQLiteBinding] = []) throws -> Int {
        try executeReturningChangesClosure(sql, bindings)
    }

    public func query(_ sql: String, bindings: [SQLiteBinding] = []) throws -> [[String: SQLiteValue]] {
        try queryClosure(sql, bindings)
    }
}

public final class SQLiteDatabase: @unchecked Sendable {
    private let queue = DispatchQueue(label: "PaperReader.SQLiteDatabase")
    private var db: OpaquePointer?

    public init(url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        guard sqlite3_open(url.path, &db) == SQLITE_OK else {
            let message = db.flatMap { sqlite3_errmsg($0).map { String(cString: $0) } } ?? "Unable to open database."
            throw AppError.database(message)
        }
        sqlite3_busy_timeout(db, 5000)
        try execute("PRAGMA foreign_keys = ON")
        try migrate()
        try ensurePaperTextFTSObjects()
    }

    deinit {
        sqlite3_close(db)
    }

    public func execute(_ sql: String, bindings: [SQLiteBinding] = []) throws {
        try queue.sync {
            try executeUnlocked(sql, bindings: bindings)
        }
    }

    @discardableResult
    public func executeReturningChanges(_ sql: String, bindings: [SQLiteBinding] = []) throws -> Int {
        try queue.sync {
            try executeUnlocked(sql, bindings: bindings)
            return Int(sqlite3_changes(db))
        }
    }

    public func executeTransaction(_ operations: [(sql: String, bindings: [SQLiteBinding])]) throws {
        try queue.sync {
            do {
                try executeUnlocked("BEGIN IMMEDIATE;", bindings: [])
                for operation in operations {
                    try executeUnlocked(operation.sql, bindings: operation.bindings)
                }
                try executeUnlocked("COMMIT;", bindings: [])
            } catch {
                try? executeUnlocked("ROLLBACK;", bindings: [])
                throw error
            }
        }
    }

    public func executeTransaction<T>(_ body: (SQLiteTransaction) throws -> T) throws -> T {
        try queue.sync {
            do {
                try executeUnlocked("BEGIN IMMEDIATE;", bindings: [])
                let transaction = SQLiteTransaction(
                    execute: { sql, bindings in
                        try self.executeUnlocked(sql, bindings: bindings)
                    },
                    executeReturningChanges: { sql, bindings in
                        try self.executeUnlocked(sql, bindings: bindings)
                        return Int(sqlite3_changes(self.db))
                    },
                    query: { sql, bindings in
                        try self.queryUnlocked(sql, bindings: bindings)
                    }
                )
                let result = try body(transaction)
                try executeUnlocked("COMMIT;", bindings: [])
                return result
            } catch {
                try? executeUnlocked("ROLLBACK;", bindings: [])
                throw error
            }
        }
    }

    public func query(_ sql: String, bindings: [SQLiteBinding] = []) throws -> [[String: SQLiteValue]] {
        try queue.sync {
            try queryUnlocked(sql, bindings: bindings)
        }
    }

    private func migrate() throws {
        try execute("""
        CREATE TABLE IF NOT EXISTS schema_migrations (
            version INTEGER PRIMARY KEY,
            applied_at TEXT NOT NULL
        );
        """)

        let appliedVersions = try appliedMigrationVersions()
        if !appliedVersions.contains(1) {
            try applyMigration(version: 1, migrateV1)
        }
        if !appliedVersions.contains(2) {
            try applyMigration(version: 2, migrateV2)
        }
        if !appliedVersions.contains(3) {
            try applyMigration(version: 3, migrateV3)
        }
        if !appliedVersions.contains(4) {
            try applyMigration(version: 4, migrateV4)
        }
        if !appliedVersions.contains(5) {
            try applyMigration(version: 5, migrateV5)
        }
        if !appliedVersions.contains(6) {
            try applyMigration(version: 6, migrateV6)
        }
        if !appliedVersions.contains(7) {
            try applyMigration(version: 7, migrateV7)
        }
        if !appliedVersions.contains(8) {
            try applyMigration(version: 8, migrateV8)
        }
        if !appliedVersions.contains(9) {
            try applyMigration(version: 9, migrateV9)
        }
        if !appliedVersions.contains(10) {
            try applyMigration(version: 10, migrateV10)
        }
        if !appliedVersions.contains(11) {
            try applyMigration(version: 11, migrateV11)
        }
        if !appliedVersions.contains(12) {
            try applyMigration(version: 12, migrateV12)
        }
        if !appliedVersions.contains(13) {
            try applyMigration(version: 13, migrateV13)
        }
        if !appliedVersions.contains(14) {
            try applyMigration(version: 14, migrateV14)
        }
        if !appliedVersions.contains(15) {
            try applyMigration(version: 15, migrateV15)
        }
        if !appliedVersions.contains(16) {
            try applyMigration(version: 16, migrateV16)
        }
        if !appliedVersions.contains(17) {
            try applyMigrationWithoutFK(version: 17, migrateV17)
        }
        if !appliedVersions.contains(18) {
            try applyMigration(version: 18, migrateV18)
        }
        if !appliedVersions.contains(19) {
            try applyMigration(version: 19, migrateV19)
        }
        if !appliedVersions.contains(20) {
            try applyMigration(version: 20, migrateV20)
        }
        if !appliedVersions.contains(21) {
            try applyMigration(version: 21, migrateV21)
        }
        if !appliedVersions.contains(22) {
            try applyMigration(version: 22, migrateV22)
        }
        if !appliedVersions.contains(23) {
            try applyMigrationWithoutFK(version: 23, migrateV23)
        }
        if !appliedVersions.contains(24) {
            try applyMigration(version: 24, migrateV24)
        }
        if !appliedVersions.contains(25) {
            try applyMigration(version: 25, migrateV25)
        }
        if !appliedVersions.contains(26) {
            try applyMigration(version: 26, migrateV26)
        }
    }

    private func appliedMigrationVersions() throws -> Set<Int> {
        let rows = try query("SELECT version FROM schema_migrations;")
        return Set(rows.compactMap { row in
            row["version"]?.intValue.map(Int.init)
        })
    }

    /// 应用单次数据库迁移。
    /// - 注意：body 闭包（migrateV* 方法）内部通过 self.execute() 调用 queue.sync，
    ///   而非嵌套调用。当前每次 execute() 是独立的 queue.sync 调用，不会嵌套死锁。
    ///   但如果未来有人在 queue.sync 内部调用 applyMigration 或其 body 中的 execute，
    ///   将导致同线程嵌套 sync 死锁。请勿在 queue.sync 闭包内调用此方法。
    private func applyMigration(version: Int, _ body: () throws -> Void) throws {
        do {
            try execute("BEGIN IMMEDIATE;")
            try body()
            try execute(
                "INSERT INTO schema_migrations (version, applied_at) VALUES (?, ?);",
                bindings: [.int(Int64(version)), .text(DateCoding.encode(Date()))]
            )
            try execute("PRAGMA user_version = \(version);")
            try execute("COMMIT;")
        } catch {
            try? execute("ROLLBACK;")
            throw error
        }
    }

    /// 与 applyMigration 相同，但在迁移期间临时关闭外键检查。
    /// 用于表重建迁移（如 V17），因为 DROP TABLE 在 foreign_keys = ON 时
    /// 会触发隐式 DELETE 并检查外键约束，导致被引用表无法删除。
    /// 注意：PRAGMA foreign_keys 必须在事务外部切换，因此不能放入 applyMigration 内部。
    private func applyMigrationWithoutFK(version: Int, _ body: () throws -> Void) throws {
        do {
            try execute("PRAGMA foreign_keys = OFF;")
            try execute("BEGIN IMMEDIATE;")
            try body()
            try execute(
                "INSERT INTO schema_migrations (version, applied_at) VALUES (?, ?);",
                bindings: [.int(Int64(version)), .text(DateCoding.encode(Date()))]
            )
            try execute("PRAGMA user_version = \(version);")
            try execute("COMMIT;")
            try execute("PRAGMA foreign_keys = ON;")
        } catch {
            try? execute("ROLLBACK;")
            try? execute("PRAGMA foreign_keys = ON;")
            throw error
        }
    }

    private func migrateV1() throws {
        try execute("""
        CREATE TABLE IF NOT EXISTS papers (
            id TEXT PRIMARY KEY,
            title TEXT NOT NULL,
            authors_json TEXT NOT NULL DEFAULT '[]',
            year INTEGER,
            venue TEXT,
            doi TEXT,
            abstract TEXT,
            tags_json TEXT NOT NULL DEFAULT '[]',
            main_attachment_id TEXT,
            created_at TEXT NOT NULL,
            updated_at TEXT NOT NULL
        );
        """)

        try execute("""
        CREATE TABLE IF NOT EXISTS attachments (
            id TEXT PRIMARY KEY,
            paper_id TEXT NOT NULL,
            file_name TEXT NOT NULL,
            file_type TEXT NOT NULL,
            relative_path TEXT NOT NULL,
            file_size INTEGER NOT NULL,
            checksum TEXT,
            created_at TEXT NOT NULL,
            FOREIGN KEY (paper_id) REFERENCES papers(id)
        );
        """)

        try execute("""
        CREATE TABLE IF NOT EXISTS reader_states (
            paper_id TEXT NOT NULL,
            attachment_id TEXT NOT NULL,
            current_page INTEGER NOT NULL DEFAULT 0,
            zoom_scale REAL NOT NULL DEFAULT 1.0,
            updated_at TEXT NOT NULL,
            PRIMARY KEY (paper_id, attachment_id)
        );
        """)

        try execute("""
        CREATE TABLE IF NOT EXISTS chat_sessions (
            id TEXT PRIMARY KEY,
            paper_id TEXT NOT NULL,
            title TEXT NOT NULL,
            created_at TEXT NOT NULL,
            updated_at TEXT NOT NULL,
            FOREIGN KEY (paper_id) REFERENCES papers(id)
        );
        """)

        try execute("""
        CREATE TABLE IF NOT EXISTS chat_messages (
            id TEXT PRIMARY KEY,
            session_id TEXT NOT NULL,
            role TEXT NOT NULL,
            content TEXT NOT NULL,
            created_at TEXT NOT NULL,
            FOREIGN KEY (session_id) REFERENCES chat_sessions(id)
        );
        """)
    }

    private func migrateV2() throws {
        try execute("""
        CREATE TABLE IF NOT EXISTS projects (
            id TEXT PRIMARY KEY,
            name TEXT NOT NULL,
            description TEXT,
            main_paper_id TEXT,
            created_at TEXT NOT NULL,
            updated_at TEXT NOT NULL,
            FOREIGN KEY (main_paper_id) REFERENCES papers(id) ON DELETE SET NULL
        );
        """)

        try execute("""
        CREATE TABLE IF NOT EXISTS project_papers (
            project_id TEXT NOT NULL,
            paper_id TEXT NOT NULL,
            role TEXT NOT NULL DEFAULT 'related',
            order_index INTEGER NOT NULL DEFAULT 0,
            created_at TEXT NOT NULL,
            updated_at TEXT NOT NULL,
            PRIMARY KEY (project_id, paper_id),
            FOREIGN KEY (project_id) REFERENCES projects(id) ON DELETE CASCADE,
            FOREIGN KEY (paper_id) REFERENCES papers(id) ON DELETE CASCADE
        );
        """)

        try execute("""
        CREATE INDEX IF NOT EXISTS idx_project_papers_paper_id
        ON project_papers(paper_id);
        """)

        try execute("""
        CREATE INDEX IF NOT EXISTS idx_project_papers_project_id_order
        ON project_papers(project_id, order_index, created_at);
        """)

        try execute("""
        CREATE TABLE IF NOT EXISTS model_profiles (
            id TEXT PRIMARY KEY,
            display_name TEXT NOT NULL,
            provider_kind TEXT NOT NULL,
            base_url TEXT,
            model_name TEXT NOT NULL,
            api_key_ref TEXT,
            temperature REAL,
            max_tokens INTEGER,
            is_default INTEGER NOT NULL DEFAULT 0,
            created_at TEXT NOT NULL,
            updated_at TEXT NOT NULL
        );
        """)

        try execute("""
        CREATE UNIQUE INDEX IF NOT EXISTS idx_model_profiles_single_default
        ON model_profiles(is_default)
        WHERE is_default = 1;
        """)

        try addColumnIfNeeded(table: "chat_sessions", column: "project_id", definition: "TEXT")
        try addColumnIfNeeded(table: "chat_sessions", column: "selected_skill_id", definition: "TEXT")
        try addColumnIfNeeded(table: "chat_sessions", column: "model_profile_id", definition: "TEXT")
        try addColumnIfNeeded(table: "chat_messages", column: "context_refs_json", definition: "TEXT NOT NULL DEFAULT '[]'")
        try addColumnIfNeeded(table: "chat_messages", column: "token_usage_json", definition: "TEXT")
    }

    private func migrateV3() throws {
        try execute("""
        CREATE TABLE IF NOT EXISTS project_notes (
            id TEXT PRIMARY KEY,
            project_id TEXT NOT NULL UNIQUE,
            relative_path TEXT NOT NULL,
            created_at TEXT NOT NULL,
            updated_at TEXT NOT NULL,
            FOREIGN KEY (project_id) REFERENCES projects(id) ON DELETE CASCADE
        );
        """)
    }

    private func migrateV4() throws {
        try execute("""
        CREATE TABLE IF NOT EXISTS app_settings (
            key TEXT PRIMARY KEY,
            value_json TEXT NOT NULL,
            created_at TEXT NOT NULL,
            updated_at TEXT NOT NULL
        );
        """)
    }

    private func migrateV5() throws {
        try addColumnIfNeeded(table: "model_profiles", column: "allows_thinking", definition: "INTEGER NOT NULL DEFAULT 0")
        try addColumnIfNeeded(table: "model_profiles", column: "is_enabled_in_chat", definition: "INTEGER NOT NULL DEFAULT 1")
        try addColumnIfNeeded(table: "chat_sessions", column: "thinking_enabled", definition: "INTEGER NOT NULL DEFAULT 0")
        try execute("""
        UPDATE model_profiles
        SET provider_kind = 'openAI'
        WHERE provider_kind = 'openAICompatible';
        """)
    }

    private func migrateV6() throws {
        try addColumnIfNeeded(table: "attachments", column: "role", definition: "TEXT NOT NULL DEFAULT 'supplementary'")
        try execute("""
        UPDATE attachments
        SET role = 'paper'
        WHERE id IN (
            SELECT main_attachment_id
            FROM papers
            WHERE main_attachment_id IS NOT NULL
        );
        """)
        try execute("""
        CREATE UNIQUE INDEX IF NOT EXISTS idx_attachments_single_paper_file
        ON attachments(paper_id)
        WHERE role = 'paper';
        """)
        try execute("""
        CREATE INDEX IF NOT EXISTS idx_attachments_paper_id_role
        ON attachments(paper_id, role, created_at);
        """)
    }

    private func migrateV7() throws {
        try execute("""
        CREATE TABLE IF NOT EXISTS paper_text_indexes (
            paper_id TEXT NOT NULL,
            attachment_id TEXT NOT NULL,
            source_file_size INTEGER NOT NULL,
            chunk_count INTEGER NOT NULL,
            created_at TEXT NOT NULL,
            updated_at TEXT NOT NULL,
            PRIMARY KEY (paper_id, attachment_id),
            FOREIGN KEY (paper_id) REFERENCES papers(id) ON DELETE CASCADE,
            FOREIGN KEY (attachment_id) REFERENCES attachments(id) ON DELETE CASCADE
        );
        """)

        try execute("""
        CREATE TABLE IF NOT EXISTS paper_text_chunks (
            id TEXT PRIMARY KEY,
            paper_id TEXT NOT NULL,
            attachment_id TEXT NOT NULL,
            chunk_index INTEGER NOT NULL,
            text TEXT NOT NULL,
            searchable_text TEXT NOT NULL,
            created_at TEXT NOT NULL,
            updated_at TEXT NOT NULL,
            FOREIGN KEY (paper_id, attachment_id) REFERENCES paper_text_indexes(paper_id, attachment_id) ON DELETE CASCADE
        );
        """)

        try execute("""
        CREATE UNIQUE INDEX IF NOT EXISTS idx_paper_text_chunks_attachment_order
        ON paper_text_chunks(attachment_id, chunk_index);
        """)

        try execute("""
        CREATE INDEX IF NOT EXISTS idx_paper_text_chunks_paper_attachment
        ON paper_text_chunks(paper_id, attachment_id);
        """)
    }

    private func migrateV8() throws {
        try addColumnIfNeeded(table: "paper_text_indexes", column: "source_signature", definition: "TEXT NOT NULL DEFAULT ''")
        try addColumnIfNeeded(table: "paper_text_indexes", column: "extractor_version", definition: "TEXT NOT NULL DEFAULT 'legacy'")
        try addColumnIfNeeded(table: "paper_text_indexes", column: "chunker_version", definition: "TEXT NOT NULL DEFAULT 'legacy'")

        try addColumnIfNeeded(table: "paper_text_chunks", column: "page_start", definition: "INTEGER NOT NULL DEFAULT 0")
        try addColumnIfNeeded(table: "paper_text_chunks", column: "page_end", definition: "INTEGER NOT NULL DEFAULT 0")
        try addColumnIfNeeded(table: "paper_text_chunks", column: "document_char_start", definition: "INTEGER NOT NULL DEFAULT 0")
        try addColumnIfNeeded(table: "paper_text_chunks", column: "document_char_end", definition: "INTEGER NOT NULL DEFAULT 0")
        try addColumnIfNeeded(table: "paper_text_chunks", column: "token_estimate", definition: "INTEGER NOT NULL DEFAULT 0")
    }

    private func migrateV9() throws {
        guard supportsFTS5() else {
            return
        }

        try createPaperTextFTSObjects()
    }

    private func createPaperTextFTSObjects() throws {
        try execute("""
        CREATE VIRTUAL TABLE IF NOT EXISTS paper_text_chunks_fts USING fts5(
            text,
            searchable_text,
            content='paper_text_chunks',
            content_rowid='rowid',
            tokenize='unicode61'
        );
        """)

        try execute("""
        CREATE TRIGGER IF NOT EXISTS paper_text_chunks_ai AFTER INSERT ON paper_text_chunks BEGIN
            INSERT INTO paper_text_chunks_fts(rowid, text, searchable_text)
            VALUES (new.rowid, new.text, new.searchable_text);
        END;
        """)

        try execute("""
        CREATE TRIGGER IF NOT EXISTS paper_text_chunks_ad AFTER DELETE ON paper_text_chunks BEGIN
            INSERT INTO paper_text_chunks_fts(paper_text_chunks_fts, rowid, text, searchable_text)
            VALUES ('delete', old.rowid, old.text, old.searchable_text);
        END;
        """)

        try execute("""
        CREATE TRIGGER IF NOT EXISTS paper_text_chunks_au AFTER UPDATE ON paper_text_chunks BEGIN
            INSERT INTO paper_text_chunks_fts(paper_text_chunks_fts, rowid, text, searchable_text)
            VALUES ('delete', old.rowid, old.text, old.searchable_text);
            INSERT INTO paper_text_chunks_fts(rowid, text, searchable_text)
            VALUES (new.rowid, new.text, new.searchable_text);
        END;
        """)

        try execute("""
        INSERT INTO paper_text_chunks_fts(paper_text_chunks_fts) VALUES ('rebuild');
        """)
    }

    public func ensurePaperTextFTSObjects() throws {
        guard try tableExists("paper_text_chunks") else {
            return
        }
        guard try !paperTextFTSObjectsComplete() else {
            return
        }
        guard supportsFTS5() else {
            return
        }
        try createPaperTextFTSObjects()
    }

    private func migrateV10() throws {
        try addColumnIfNeeded(table: "paper_text_indexes", column: "index_status", definition: "TEXT NOT NULL DEFAULT 'ready'")
        try addColumnIfNeeded(table: "paper_text_indexes", column: "error_message", definition: "TEXT")
    }

    private func migrateV11() throws {
        try addColumnIfNeeded(table: "model_profiles", column: "context_window_tokens", definition: "INTEGER")
    }

    private func migrateV12() throws {
        try execute("""
        CREATE TABLE IF NOT EXISTS chat_session_summaries (
            id TEXT PRIMARY KEY,
            session_id TEXT NOT NULL UNIQUE,
            summary TEXT NOT NULL,
            summarized_message_count INTEGER NOT NULL,
            last_summarized_message_id TEXT,
            created_at TEXT NOT NULL,
            updated_at TEXT NOT NULL,
            FOREIGN KEY (session_id) REFERENCES chat_sessions(id) ON DELETE CASCADE
        );
        """)

        try execute("""
        CREATE TABLE IF NOT EXISTS project_context_summaries (
            id TEXT PRIMARY KEY,
            project_id TEXT NOT NULL UNIQUE,
            summary TEXT NOT NULL,
            source_session_ids_json TEXT NOT NULL DEFAULT '[]',
            created_at TEXT NOT NULL,
            updated_at TEXT NOT NULL,
            FOREIGN KEY (project_id) REFERENCES projects(id) ON DELETE CASCADE
        );
        """)
    }

    private func migrateV13() throws {
        try addColumnIfNeeded(table: "paper_text_indexes", column: "source_kind", definition: "TEXT NOT NULL DEFAULT 'paper_pdf'")
        try addColumnIfNeeded(table: "paper_text_chunks", column: "source_kind", definition: "TEXT NOT NULL DEFAULT 'paper_pdf'")
    }

    private func migrateV14() throws {
        try addColumnIfNeeded(table: "chat_messages", column: "context_trace_json", definition: "TEXT")

        try execute("""
        CREATE TABLE IF NOT EXISTS project_source_preferences (
            project_id TEXT NOT NULL,
            paper_id TEXT NOT NULL,
            attachment_id TEXT NOT NULL,
            source_kind TEXT NOT NULL,
            is_excluded INTEGER NOT NULL DEFAULT 0,
            created_at TEXT NOT NULL,
            updated_at TEXT NOT NULL,
            PRIMARY KEY (project_id, paper_id, attachment_id, source_kind),
            FOREIGN KEY (project_id) REFERENCES projects(id) ON DELETE CASCADE,
            FOREIGN KEY (paper_id) REFERENCES papers(id) ON DELETE CASCADE,
            FOREIGN KEY (attachment_id) REFERENCES attachments(id) ON DELETE CASCADE
        );
        """)

        try execute("""
        CREATE INDEX IF NOT EXISTS idx_project_source_preferences_project_excluded
        ON project_source_preferences(project_id, is_excluded);
        """)
    }

    private func migrateV15() throws {
        try execute("""
        CREATE TABLE IF NOT EXISTS paper_notes (
            id TEXT PRIMARY KEY,
            paper_id TEXT NOT NULL,
            title TEXT NOT NULL,
            relative_path TEXT NOT NULL,
            created_at TEXT NOT NULL,
            updated_at TEXT NOT NULL,
            FOREIGN KEY (paper_id) REFERENCES papers(id) ON DELETE CASCADE
        );
        """)
        try execute("""
        CREATE INDEX IF NOT EXISTS idx_paper_notes_paper_id ON paper_notes(paper_id);
        """)
    }

    /// V16：确保 projects 表有 main_paper_id 列，并为历史 NULL 数据回填
    private func migrateV16() throws {
        // 确保 projects 表有 main_paper_id 列（对极早期版本的安全检查）
        try addColumnIfNeeded(table: "projects", column: "main_paper_id", definition: "TEXT")

        // 为历史数据回填 main_paper_id：
        // 优先从 project_papers 中 role='main' 的记录取，其次取 order_index 最小的
        try execute("""
        UPDATE projects SET main_paper_id = COALESCE(
            (SELECT paper_id FROM project_papers
             WHERE project_papers.project_id = projects.id AND role = 'main'
             LIMIT 1),
            (SELECT paper_id FROM project_papers
             WHERE project_papers.project_id = projects.id
             ORDER BY order_index ASC LIMIT 1)
        ) WHERE main_paper_id IS NULL;
        """)
    }

    /// V17：为 attachments、chat_sessions、chat_messages 表添加 ON DELETE CASCADE 外键
    /// 使用 SQLite 重建表模式（创建新表 → 复制数据 → 删除旧表 → 重命名）
    private func migrateV17() throws {
        // --- attachments 表：添加 ON DELETE CASCADE ---
        try execute("""
        CREATE TABLE attachments_v17 (
            id TEXT PRIMARY KEY,
            paper_id TEXT NOT NULL,
            file_name TEXT NOT NULL,
            file_type TEXT NOT NULL,
            relative_path TEXT NOT NULL,
            file_size INTEGER NOT NULL,
            checksum TEXT,
            created_at TEXT NOT NULL,
            role TEXT NOT NULL DEFAULT 'supplementary',
            FOREIGN KEY (paper_id) REFERENCES papers(id) ON DELETE CASCADE
        );
        """)
        try execute("""
        INSERT INTO attachments_v17
            SELECT id, paper_id, file_name, file_type, relative_path, file_size,
                   checksum, created_at, role
            FROM attachments;
        """)
        try execute("DROP TABLE attachments;")
        try execute("ALTER TABLE attachments_v17 RENAME TO attachments;")
        // 重建索引
        try execute("""
        CREATE UNIQUE INDEX IF NOT EXISTS idx_attachments_single_paper_file
        ON attachments(paper_id)
        WHERE role = 'paper';
        """)
        try execute("""
        CREATE INDEX IF NOT EXISTS idx_attachments_paper_id_role
        ON attachments(paper_id, role, created_at);
        """)

        // --- chat_sessions 表：添加 ON DELETE CASCADE ---
        try execute("""
        CREATE TABLE chat_sessions_v17 (
            id TEXT PRIMARY KEY,
            paper_id TEXT NOT NULL,
            title TEXT NOT NULL,
            created_at TEXT NOT NULL,
            updated_at TEXT NOT NULL,
            project_id TEXT,
            selected_skill_id TEXT,
            model_profile_id TEXT,
            thinking_enabled INTEGER NOT NULL DEFAULT 0,
            FOREIGN KEY (paper_id) REFERENCES papers(id) ON DELETE CASCADE
        );
        """)
        try execute("""
        INSERT INTO chat_sessions_v17
            SELECT id, paper_id, title, created_at, updated_at,
                   project_id, selected_skill_id, model_profile_id, thinking_enabled
            FROM chat_sessions;
        """)
        try execute("DROP TABLE chat_sessions;")
        try execute("ALTER TABLE chat_sessions_v17 RENAME TO chat_sessions;")

        // --- chat_messages 表：添加 ON DELETE CASCADE ---
        try execute("""
        CREATE TABLE chat_messages_v17 (
            id TEXT PRIMARY KEY,
            session_id TEXT NOT NULL,
            role TEXT NOT NULL,
            content TEXT NOT NULL,
            created_at TEXT NOT NULL,
            context_refs_json TEXT NOT NULL DEFAULT '[]',
            token_usage_json TEXT,
            context_trace_json TEXT,
            FOREIGN KEY (session_id) REFERENCES chat_sessions(id) ON DELETE CASCADE
        );
        """)
        try execute("""
        INSERT INTO chat_messages_v17
            SELECT id, session_id, role, content, created_at,
                   context_refs_json, token_usage_json, context_trace_json
            FROM chat_messages;
        """)
        try execute("DROP TABLE chat_messages;")
        try execute("ALTER TABLE chat_messages_v17 RENAME TO chat_messages;")
    }

    /// V18：论文库文件夹分类 — folders + paper_folders 关联表
    private func migrateV18() throws {
        try execute("""
        CREATE TABLE IF NOT EXISTS folders (
            id TEXT PRIMARY KEY,
            name TEXT NOT NULL,
            parent_folder_id TEXT,
            sort_order INTEGER NOT NULL DEFAULT 0,
            created_at TEXT NOT NULL,
            updated_at TEXT NOT NULL,
            FOREIGN KEY (parent_folder_id) REFERENCES folders(id) ON DELETE CASCADE
        );
        """)

        try execute("""
        CREATE INDEX IF NOT EXISTS idx_folders_parent
        ON folders(parent_folder_id, sort_order);
        """)

        try execute("""
        CREATE TABLE IF NOT EXISTS paper_folders (
            folder_id TEXT NOT NULL,
            paper_id TEXT NOT NULL,
            created_at TEXT NOT NULL,
            PRIMARY KEY (folder_id, paper_id),
            FOREIGN KEY (folder_id) REFERENCES folders(id) ON DELETE CASCADE,
            FOREIGN KEY (paper_id) REFERENCES papers(id) ON DELETE CASCADE
        );
        """)

        try execute("""
        CREATE INDEX IF NOT EXISTS idx_paper_folders_paper
        ON paper_folders(paper_id);
        """)
    }

    /// V19：导入提示词技能库 — skills 表
    private func migrateV19() throws {
        try execute("""
        CREATE TABLE IF NOT EXISTS skills (
            id TEXT PRIMARY KEY,
            name TEXT NOT NULL,
            description TEXT NOT NULL,
            system_prompt TEXT NOT NULL,
            created_at TEXT NOT NULL,
            updated_at TEXT NOT NULL
        );
        """)
    }

    /// V20：智能体外接 MCP 协议服务器配置 — mcp_servers 表
    private func migrateV20() throws {
        try execute("""
        CREATE TABLE IF NOT EXISTS mcp_servers (
            id TEXT PRIMARY KEY,
            name TEXT NOT NULL,
            transport_type TEXT NOT NULL,
            command TEXT,
            arguments TEXT,
            url TEXT,
            is_enabled INTEGER NOT NULL DEFAULT 1,
            created_at TEXT NOT NULL,
            updated_at TEXT NOT NULL
        );
        """)
    }

    /// V21：本地优先 RAG 章节索引和持久 embedding 向量索引。
    private func migrateV21() throws {
        try addColumnIfNeeded(table: "paper_text_chunks", column: "section_id", definition: "TEXT")
        try addColumnIfNeeded(table: "paper_text_chunks", column: "section_key", definition: "TEXT")
        try addColumnIfNeeded(table: "paper_text_chunks", column: "section_title", definition: "TEXT")
        try addColumnIfNeeded(table: "paper_text_chunks", column: "heading_path_json", definition: "TEXT NOT NULL DEFAULT '[]'")

        try execute("""
        CREATE TABLE IF NOT EXISTS paper_text_sections (
            id TEXT PRIMARY KEY,
            paper_id TEXT NOT NULL,
            attachment_id TEXT NOT NULL,
            source_kind TEXT NOT NULL,
            section_key TEXT NOT NULL,
            title TEXT NOT NULL,
            level INTEGER NOT NULL,
            page_start INTEGER NOT NULL,
            page_end INTEGER NOT NULL,
            document_char_start INTEGER NOT NULL,
            document_char_end INTEGER NOT NULL,
            chunk_start_index INTEGER NOT NULL,
            chunk_end_index INTEGER NOT NULL,
            created_at TEXT NOT NULL,
            updated_at TEXT NOT NULL,
            FOREIGN KEY (paper_id, attachment_id) REFERENCES paper_text_indexes(paper_id, attachment_id) ON DELETE CASCADE
        );
        """)

        try execute("""
        CREATE INDEX IF NOT EXISTS idx_paper_text_sections_scope_key
        ON paper_text_sections(paper_id, attachment_id, section_key);
        """)

        try execute("""
        CREATE TABLE IF NOT EXISTS paper_text_embedding_indexes (
            paper_id TEXT NOT NULL,
            attachment_id TEXT NOT NULL,
            provider_id TEXT NOT NULL,
            model_id TEXT NOT NULL,
            model_version TEXT NOT NULL,
            dimensions INTEGER NOT NULL,
            chunk_count INTEGER NOT NULL,
            index_status TEXT NOT NULL DEFAULT 'ready',
            error_message TEXT,
            created_at TEXT NOT NULL,
            updated_at TEXT NOT NULL,
            PRIMARY KEY (paper_id, attachment_id, provider_id, model_id, model_version),
            FOREIGN KEY (paper_id, attachment_id) REFERENCES paper_text_indexes(paper_id, attachment_id) ON DELETE CASCADE
        );
        """)

        try execute("""
        CREATE TABLE IF NOT EXISTS paper_text_embeddings (
            id TEXT PRIMARY KEY,
            chunk_id TEXT NOT NULL,
            paper_id TEXT NOT NULL,
            attachment_id TEXT NOT NULL,
            provider_id TEXT NOT NULL,
            model_id TEXT NOT NULL,
            model_version TEXT NOT NULL,
            dimensions INTEGER NOT NULL,
            vector BLOB NOT NULL,
            created_at TEXT NOT NULL,
            updated_at TEXT NOT NULL,
            UNIQUE (chunk_id, provider_id, model_id, model_version),
            FOREIGN KEY (chunk_id) REFERENCES paper_text_chunks(id) ON DELETE CASCADE,
            FOREIGN KEY (paper_id, attachment_id, provider_id, model_id, model_version)
                REFERENCES paper_text_embedding_indexes(paper_id, attachment_id, provider_id, model_id, model_version)
                ON DELETE CASCADE
        );
        """)

        try execute("""
        CREATE INDEX IF NOT EXISTS idx_paper_text_embeddings_scope_provider
        ON paper_text_embeddings(paper_id, attachment_id, provider_id, model_id, model_version);
        """)
    }

    /// V22：MCP 服务增加工具能力、首选工具名和环境变量 Secret 引用。
    private func migrateV22() throws {
        try addColumnIfNeeded(table: "mcp_servers", column: "capability", definition: "TEXT NOT NULL DEFAULT 'generic'")
        try addColumnIfNeeded(table: "mcp_servers", column: "preferred_tool_name", definition: "TEXT")
        try addColumnIfNeeded(table: "mcp_servers", column: "environment_secret_refs_json", definition: "TEXT NOT NULL DEFAULT '{}'")
    }

    /// V23：支持项目级对话、思考过程与图片附件持久化、视觉模型/协议配置、阅读状态与进度、Embedding 配置和 PDF 标注。
    private func migrateV23() throws {
        // 1. chat_sessions：paper_id 允许为 NULL（用于纯项目级对话），并增加 session_scope
        try execute("""
        CREATE TABLE chat_sessions_v23 (
            id TEXT PRIMARY KEY,
            paper_id TEXT,
            title TEXT NOT NULL,
            created_at TEXT NOT NULL,
            updated_at TEXT NOT NULL,
            project_id TEXT,
            selected_skill_id TEXT,
            model_profile_id TEXT,
            thinking_enabled INTEGER NOT NULL DEFAULT 0,
            session_scope TEXT NOT NULL DEFAULT 'paper',
            FOREIGN KEY (paper_id) REFERENCES papers(id) ON DELETE CASCADE
        );
        """)
        try execute("""
        INSERT INTO chat_sessions_v23
            SELECT id, paper_id, title, created_at, updated_at,
                   project_id, selected_skill_id, model_profile_id, thinking_enabled,
                   'paper'
            FROM chat_sessions;
        """)
        try execute("DROP TABLE chat_sessions;")
        try execute("ALTER TABLE chat_sessions_v23 RENAME TO chat_sessions;")

        // 2. chat_messages：增加思考过程与图片附件
        try addColumnIfNeeded(table: "chat_messages", column: "reasoning_content", definition: "TEXT")
        try addColumnIfNeeded(table: "chat_messages", column: "attachments_json", definition: "TEXT NOT NULL DEFAULT '[]'")

        // 3. model_profiles：增加视觉能力开关与接口协议
        try addColumnIfNeeded(table: "model_profiles", column: "supports_vision", definition: "INTEGER NOT NULL DEFAULT 0")
        try addColumnIfNeeded(table: "model_profiles", column: "api_protocol", definition: "TEXT")

        // 4. papers：增加阅读状态与最近打开时间
        try addColumnIfNeeded(table: "papers", column: "reading_status", definition: "TEXT NOT NULL DEFAULT 'unread'")
        try addColumnIfNeeded(table: "papers", column: "last_opened_at", definition: "TEXT")

        // 5. reader_states：增加总页数
        try addColumnIfNeeded(table: "reader_states", column: "total_pages", definition: "INTEGER NOT NULL DEFAULT 0")

        // 6. embedding_settings：本地 / 远程 Embedding 配置
        try execute("""
        CREATE TABLE IF NOT EXISTS embedding_settings (
            id TEXT PRIMARY KEY,
            provider_kind TEXT NOT NULL DEFAULT 'localHashing',
            base_url TEXT,
            model_name TEXT NOT NULL DEFAULT '',
            api_key_ref TEXT,
            dimensions INTEGER,
            updated_at TEXT NOT NULL
        );
        """)

        // 7. paper_annotations：PDF 高亮、批注与书签
        try execute("""
        CREATE TABLE IF NOT EXISTS paper_annotations (
            id TEXT PRIMARY KEY,
            paper_id TEXT NOT NULL,
            attachment_id TEXT NOT NULL,
            kind TEXT NOT NULL,
            color TEXT NOT NULL DEFAULT 'yellow',
            page_index INTEGER NOT NULL,
            rects_json TEXT NOT NULL DEFAULT '[]',
            quote TEXT NOT NULL DEFAULT '',
            comment TEXT NOT NULL DEFAULT '',
            created_at TEXT NOT NULL,
            updated_at TEXT NOT NULL,
            FOREIGN KEY (paper_id) REFERENCES papers(id) ON DELETE CASCADE,
            FOREIGN KEY (attachment_id) REFERENCES attachments(id) ON DELETE CASCADE
        );
        """)
        try execute("""
        CREATE INDEX IF NOT EXISTS idx_paper_annotations_paper_attachment
        ON paper_annotations(paper_id, attachment_id, page_index);
        """)
    }

    /// V24：为对话会话增加推理强度列，并统一既有模型档案为开启思考、温度 0.2 与无限输出。
    private func migrateV24() throws {
        try addColumnIfNeeded(table: "chat_sessions", column: "thinking_effort", definition: "TEXT NOT NULL DEFAULT 'medium'")
        try execute("""
        UPDATE model_profiles
        SET allows_thinking = 1,
            is_enabled_in_chat = 1,
            temperature = 0.2,
            max_tokens = NULL;
        """)
        try execute("""
        UPDATE chat_sessions
        SET thinking_enabled = 1;
        """)
    }

    /// 旧对话保留原有语义。项目新问题记录发送时的文档位置与检索范围。
    private func migrateV25() throws {
        try addColumnIfNeeded(table: "chat_messages", column: "project_turn_json", definition: "TEXT")
    }

    private func migrateV26() throws {
        try addColumnIfNeeded(table: "papers", column: "reading_seconds", definition: "REAL NOT NULL DEFAULT 0")
    }

    private func supportsFTS5() -> Bool {
        do {
            try execute("CREATE VIRTUAL TABLE temp.paper_reader_fts5_probe USING fts5(value);")
            try execute("DROP TABLE IF EXISTS temp.paper_reader_fts5_probe;")
            return true
        } catch {
            try? execute("DROP TABLE IF EXISTS temp.paper_reader_fts5_probe;")
            return false
        }
    }

    private func addColumnIfNeeded(table: String, column: String, definition: String) throws {
        let rows = try query("PRAGMA table_info(\(table));")
        let hasColumn = rows.contains { row in
            row["name"]?.stringValue == column
        }
        guard !hasColumn else {
            return
        }
        try execute("ALTER TABLE \(table) ADD COLUMN \(column) \(definition);")
    }

    private func tableExists(_ table: String) throws -> Bool {
        try objectExists(type: "table", name: table)
    }

    private func paperTextFTSObjectsComplete() throws -> Bool {
        try objectExists(type: "table", name: "paper_text_chunks_fts")
            && objectExists(type: "trigger", name: "paper_text_chunks_ai")
            && objectExists(type: "trigger", name: "paper_text_chunks_ad")
            && objectExists(type: "trigger", name: "paper_text_chunks_au")
    }

    private func objectExists(type: String, name: String) throws -> Bool {
        let rows = try query(
            """
            SELECT name
            FROM sqlite_master
            WHERE type = ? AND name = ?
            LIMIT 1;
            """,
            bindings: [.text(type), .text(name)]
        )
        return !rows.isEmpty
    }

    private func executeUnlocked(_ sql: String, bindings: [SQLiteBinding]) throws {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else {
            throw AppError.database(lastErrorMessage)
        }
        defer {
            sqlite3_finalize(statement)
        }

        try bind(bindings, to: statement)
        guard sqlite3_step(statement) == SQLITE_DONE else {
            throw AppError.database(lastErrorMessage)
        }
    }

    private func queryUnlocked(_ sql: String, bindings: [SQLiteBinding]) throws -> [[String: SQLiteValue]] {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else {
            throw AppError.database(lastErrorMessage)
        }
        defer {
            sqlite3_finalize(statement)
        }

        try bind(bindings, to: statement)
        var rows: [[String: SQLiteValue]] = []

        while true {
            let result = sqlite3_step(statement)
            if result == SQLITE_DONE {
                break
            }
            guard result == SQLITE_ROW else {
                throw AppError.database(lastErrorMessage)
            }

            var row: [String: SQLiteValue] = [:]
            for index in 0..<sqlite3_column_count(statement) {
                let name = String(cString: sqlite3_column_name(statement, index))
                switch sqlite3_column_type(statement, index) {
                case SQLITE_INTEGER:
                    row[name] = .int(sqlite3_column_int64(statement, index))
                case SQLITE_FLOAT:
                    row[name] = .double(sqlite3_column_double(statement, index))
                case SQLITE_TEXT:
                    if let pointer = sqlite3_column_text(statement, index) {
                        row[name] = .text(String(cString: pointer))
                    } else {
                        row[name] = .null
                    }
                case SQLITE_BLOB:
                    if let pointer = sqlite3_column_blob(statement, index) {
                        let count = Int(sqlite3_column_bytes(statement, index))
                        row[name] = .blob(Data(bytes: pointer, count: count))
                    } else {
                        row[name] = .null
                    }
                case SQLITE_NULL:
                    row[name] = .null
                default:
                    row[name] = .null
                }
            }
            rows.append(row)
        }

        return rows
    }

    private func bind(_ bindings: [SQLiteBinding], to statement: OpaquePointer?) throws {
        for (offset, binding) in bindings.enumerated() {
            let index = Int32(offset + 1)
            let result: Int32
            switch binding {
            case .text(let value):
                let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
                result = sqlite3_bind_text(statement, index, value, -1, transient)
            case .int(let value):
                result = sqlite3_bind_int64(statement, index, value)
            case .double(let value):
                result = sqlite3_bind_double(statement, index, value)
            case .blob(let value):
                let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
                result = value.withUnsafeBytes { buffer in
                    sqlite3_bind_blob(statement, index, buffer.baseAddress, Int32(value.count), transient)
                }
            case .null:
                result = sqlite3_bind_null(statement, index)
            }

            guard result == SQLITE_OK else {
                throw AppError.database(lastErrorMessage)
            }
        }
    }

    private var lastErrorMessage: String {
        db.flatMap { sqlite3_errmsg($0).map { String(cString: $0) } } ?? "Unknown SQLite error."
    }
}
