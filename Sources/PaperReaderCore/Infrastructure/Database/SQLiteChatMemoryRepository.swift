import Foundation

extension SQLiteTransaction {
    /// 摘要没有逐句来源。成员或附件移除时仅失效派生的摘要缓存，原消息与手写笔记保留。
    func invalidateProjectSummaries(_ projectID: String) throws {
        try execute(
            "DELETE FROM project_context_summaries WHERE project_id = ?;",
            bindings: [.text(projectID)]
        )
        try execute(
            "DELETE FROM chat_session_summaries WHERE session_id IN (SELECT id FROM chat_sessions WHERE project_id = ?);",
            bindings: [.text(projectID)]
        )
    }
}

public final class SQLiteChatMemoryRepository: ChatMemoryRepository, @unchecked Sendable {
    private let database: SQLiteDatabase

    public init(database: SQLiteDatabase) {
        self.database = database
    }

    public func sessionSummary(sessionID: String) async throws -> ChatSessionSummary? {
        let rows = try database.query(
            """
            SELECT * FROM chat_session_summaries
            WHERE session_id = ?
            LIMIT 1;
            """,
            bindings: [.text(sessionID)]
        )
        return try rows.first.map(ChatSessionSummary.fromRow)
    }

    public func upsertSessionSummary(_ summary: ChatSessionSummary) async throws {
        try database.execute(
            """
            INSERT INTO chat_session_summaries (
                id, session_id, summary, summarized_message_count, last_summarized_message_id, created_at, updated_at
            ) VALUES (?, ?, ?, ?, ?, ?, ?)
            ON CONFLICT(session_id) DO UPDATE SET
                summary = excluded.summary,
                summarized_message_count = excluded.summarized_message_count,
                last_summarized_message_id = excluded.last_summarized_message_id,
                updated_at = excluded.updated_at;
            """,
            bindings: summary.bindings
        )
    }

    public func projectSummary(projectID: String) async throws -> ProjectContextSummary? {
        let rows = try database.query(
            """
            SELECT * FROM project_context_summaries
            WHERE project_id = ?
            LIMIT 1;
            """,
            bindings: [.text(projectID)]
        )
        return try rows.first.map(ProjectContextSummary.fromRow)
    }

    public func upsertProjectSummary(_ summary: ProjectContextSummary) async throws {
        try database.execute(
            """
            INSERT INTO project_context_summaries (
                id, project_id, summary, source_session_ids_json, created_at, updated_at
            ) VALUES (?, ?, ?, ?, ?, ?)
            ON CONFLICT(project_id) DO UPDATE SET
                summary = excluded.summary,
                source_session_ids_json = excluded.source_session_ids_json,
                updated_at = excluded.updated_at;
            """,
            bindings: summary.bindings
        )
    }
}

private extension ChatSessionSummary {
    var bindings: [SQLiteBinding] {
        [
            .text(id),
            .text(sessionID),
            .text(summary),
            .int(Int64(summarizedMessageCount)),
            lastSummarizedMessageID.map { .text($0) } ?? .null,
            .text(DateCoding.encode(createdAt)),
            .text(DateCoding.encode(updatedAt))
        ]
    }

    static func fromRow(_ row: [String: SQLiteValue]) throws -> ChatSessionSummary {
        ChatSessionSummary(
            id: try row.requiredText("id"),
            sessionID: try row.requiredText("session_id"),
            summary: try row.requiredText("summary"),
            summarizedMessageCount: Int(try row.requiredInt64("summarized_message_count")),
            lastSummarizedMessageID: row.optionalText("last_summarized_message_id"),
            createdAt: DateCoding.decode(try row.requiredText("created_at")),
            updatedAt: DateCoding.decode(try row.requiredText("updated_at"))
        )
    }
}

private extension ProjectContextSummary {
    var bindings: [SQLiteBinding] {
        [
            .text(id),
            .text(projectID),
            .text(summary),
            .text(JSONCoding.encode(sourceSessionIDs, fallback: "[]")),
            .text(DateCoding.encode(createdAt)),
            .text(DateCoding.encode(updatedAt))
        ]
    }

    static func fromRow(_ row: [String: SQLiteValue]) throws -> ProjectContextSummary {
        ProjectContextSummary(
            id: try row.requiredText("id"),
            projectID: try row.requiredText("project_id"),
            summary: try row.requiredText("summary"),
            sourceSessionIDs: JSONCoding.decode([String].self, from: row.optionalText("source_session_ids_json")) ?? [],
            createdAt: DateCoding.decode(try row.requiredText("created_at")),
            updatedAt: DateCoding.decode(try row.requiredText("updated_at"))
        )
    }
}
