import Foundation

public final class SQLiteProjectSourcePreferenceRepository: ProjectSourcePreferenceRepository, @unchecked Sendable {
    private let database: SQLiteDatabase

    public init(database: SQLiteDatabase) {
        self.database = database
    }

    public func preferences(projectID: String) async throws -> [ProjectSourcePreference] {
        let rows = try database.query(
            """
            SELECT psp.*
            FROM project_source_preferences psp
            INNER JOIN project_papers pp
                ON pp.project_id = psp.project_id
               AND pp.paper_id = psp.paper_id
            WHERE psp.project_id = ?
            ORDER BY psp.updated_at DESC;
            """,
            bindings: [.text(projectID)]
        )
        return try rows.map(ProjectSourcePreference.fromRow)
    }

    public func setSourceExcluded(
        projectID: String,
        paperID: String,
        attachmentID: String,
        sourceKind: PaperTextSourceKind,
        isExcluded: Bool
    ) async throws {
        let now = Date()
        try database.execute(
            """
            INSERT INTO project_source_preferences (
                project_id, paper_id, attachment_id, source_kind, is_excluded, created_at, updated_at
            ) VALUES (?, ?, ?, ?, ?, ?, ?)
            ON CONFLICT(project_id, paper_id, attachment_id, source_kind) DO UPDATE SET
                is_excluded = excluded.is_excluded,
                updated_at = excluded.updated_at;
            """,
            bindings: [
                .text(projectID),
                .text(paperID),
                .text(attachmentID),
                .text(sourceKind.rawValue),
                .int(isExcluded ? 1 : 0),
                .text(DateCoding.encode(now)),
                .text(DateCoding.encode(now))
            ]
        )
    }
}

private extension ProjectSourcePreference {
    static func fromRow(_ row: [String: SQLiteValue]) throws -> ProjectSourcePreference {
        ProjectSourcePreference(
            projectID: try row.requiredText("project_id"),
            paperID: try row.requiredText("paper_id"),
            attachmentID: try row.requiredText("attachment_id"),
            sourceKind: PaperTextSourceKind(rawValue: try row.requiredText("source_kind")) ?? .paperPDF,
            isExcluded: (row["is_excluded"]?.intValue ?? 0) != 0,
            createdAt: DateCoding.decode(try row.requiredText("created_at")),
            updatedAt: DateCoding.decode(try row.requiredText("updated_at"))
        )
    }
}
