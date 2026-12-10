import Foundation

public final class SQLiteProjectNoteRepository: ProjectNoteRepository, @unchecked Sendable {
    private let database: SQLiteDatabase

    public init(database: SQLiteDatabase) {
        self.database = database
    }

    public func find(projectID: String) async throws -> ProjectNote? {
        let rows = try database.query(
            "SELECT * FROM project_notes WHERE project_id = ? LIMIT 1;",
            bindings: [.text(projectID)]
        )
        return try rows.first.map(ProjectNote.fromRow)
    }

    public func upsert(_ note: ProjectNote) async throws {
        try database.execute(
            """
            INSERT INTO project_notes (id, project_id, relative_path, created_at, updated_at)
            VALUES (?, ?, ?, ?, ?)
            ON CONFLICT(project_id) DO UPDATE SET
                relative_path = excluded.relative_path,
                updated_at = excluded.updated_at;
            """,
            bindings: note.bindings
        )
    }

    public func delete(projectID: String) async throws {
        try database.execute("DELETE FROM project_notes WHERE project_id = ?;", bindings: [.text(projectID)])
    }
}

private extension ProjectNote {
    var bindings: [SQLiteBinding] {
        [
            .text(id),
            .text(projectID),
            .text(relativePath),
            .text(DateCoding.encode(createdAt)),
            .text(DateCoding.encode(updatedAt))
        ]
    }

    static func fromRow(_ row: [String: SQLiteValue]) throws -> ProjectNote {
        ProjectNote(
            id: try row.requiredText("id"),
            projectID: try row.requiredText("project_id"),
            relativePath: try row.requiredText("relative_path"),
            createdAt: DateCoding.decode(try row.requiredText("created_at")),
            updatedAt: DateCoding.decode(try row.requiredText("updated_at"))
        )
    }
}
