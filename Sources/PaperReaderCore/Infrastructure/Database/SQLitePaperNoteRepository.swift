import Foundation

/// 论文笔记的 SQLite 仓储实现
public final class SQLitePaperNoteRepository: PaperNoteRepository, @unchecked Sendable {
    private let database: SQLiteDatabase

    public init(database: SQLiteDatabase) {
        self.database = database
    }

    public func list(paperID: String) async throws -> [PaperNote] {
        let rows = try database.query(
            "SELECT * FROM paper_notes WHERE paper_id = ? ORDER BY updated_at DESC;",
            bindings: [.text(paperID)]
        )
        return try rows.map(PaperNote.fromRow)
    }

    public func find(id: String) async throws -> PaperNote? {
        let rows = try database.query(
            "SELECT * FROM paper_notes WHERE id = ? LIMIT 1;",
            bindings: [.text(id)]
        )
        return try rows.first.map(PaperNote.fromRow)
    }

    public func insert(_ note: PaperNote) async throws {
        try database.execute(
            """
            INSERT INTO paper_notes (id, paper_id, title, relative_path, created_at, updated_at)
            VALUES (?, ?, ?, ?, ?, ?);
            """,
            bindings: note.bindings
        )
    }

    public func update(_ note: PaperNote) async throws {
        try database.execute(
            """
            UPDATE paper_notes
            SET title = ?, relative_path = ?, updated_at = ?
            WHERE id = ?;
            """,
            bindings: [
                .text(note.title),
                .text(note.relativePath),
                .text(DateCoding.encode(note.updatedAt)),
                .text(note.id)
            ]
        )
    }

    public func delete(id: String) async throws {
        try database.execute(
            "DELETE FROM paper_notes WHERE id = ?;",
            bindings: [.text(id)]
        )
    }
}

private extension PaperNote {
    /// 将笔记实体转换为 SQLite 绑定参数
    var bindings: [SQLiteBinding] {
        [
            .text(id),
            .text(paperID),
            .text(title),
            .text(relativePath),
            .text(DateCoding.encode(createdAt)),
            .text(DateCoding.encode(updatedAt))
        ]
    }

    /// 从数据库行构造 PaperNote 实体
    static func fromRow(_ row: [String: SQLiteValue]) throws -> PaperNote {
        PaperNote(
            id: try row.requiredText("id"),
            paperID: try row.requiredText("paper_id"),
            title: try row.requiredText("title"),
            relativePath: try row.requiredText("relative_path"),
            createdAt: DateCoding.decode(try row.requiredText("created_at")),
            updatedAt: DateCoding.decode(try row.requiredText("updated_at"))
        )
    }
}
