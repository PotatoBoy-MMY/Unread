//
//  SQLiteChatRepository.swift
//  PaperReaderCore
//
//  作用：实现 ChatRepository，负责论文/项目对话会话及消息（含思考过程与附件）的 SQLite 持久化。
//  运行：由 AppContainer 注入，供对话加载、发送、重命名、删除及编辑重发用例调用。
//  输入：会话/消息 ID、ChatSession、ChatMessage。
//  输出：会话列表、最新会话、消息列表及持久化操作结果。
//  注意事项：项目级会话在数据库中的 paper_id 允许为 NULL（领域实体中以空字符串表示），session_scope 区分 paper 与 project。
//

import Foundation

public final class SQLiteChatRepository: ChatRepository, @unchecked Sendable {
    private let database: SQLiteDatabase

    public init(database: SQLiteDatabase) {
        self.database = database
    }

    public func latestSession(for paperID: String) async throws -> ChatSession? {
        try await latestSession(for: paperID, projectID: nil)
    }

    public func latestSession(for paperID: String, projectID: String?) async throws -> ChatSession? {
        let sql: String
        let bindings: [SQLiteBinding]
        if let projectID {
            sql = """
            SELECT * FROM chat_sessions
            WHERE paper_id = ? AND project_id = ? AND session_scope = 'paper'
            ORDER BY updated_at DESC, created_at DESC, rowid DESC
            LIMIT 1;
            """
            bindings = [.text(paperID), .text(projectID)]
        } else {
            sql = """
            SELECT * FROM chat_sessions
            WHERE paper_id = ? AND project_id IS NULL AND session_scope = 'paper'
            ORDER BY updated_at DESC, created_at DESC, rowid DESC
            LIMIT 1;
            """
            bindings = [.text(paperID)]
        }
        let rows = try database.query(
            sql,
            bindings: bindings
        )
        return try rows.first.map(ChatSession.fromRow)
    }

    public func listSessions(for paperID: String, projectID: String?) async throws -> [ChatSession] {
        let sql: String
        let bindings: [SQLiteBinding]
        if let projectID {
            sql = """
            SELECT * FROM chat_sessions
            WHERE paper_id = ? AND project_id = ? AND session_scope = 'paper'
            ORDER BY updated_at DESC, created_at DESC;
            """
            bindings = [.text(paperID), .text(projectID)]
        } else {
            sql = """
            SELECT * FROM chat_sessions
            WHERE paper_id = ? AND project_id IS NULL AND session_scope = 'paper'
            ORDER BY updated_at DESC, created_at DESC;
            """
            bindings = [.text(paperID)]
        }
        let rows = try database.query(sql, bindings: bindings)
        return try rows.map(ChatSession.fromRow)
    }

    public func latestProjectSession(for projectID: String) async throws -> ChatSession? {
        let rows = try database.query(
            """
            SELECT * FROM chat_sessions
            WHERE project_id = ? AND session_scope = 'project'
            ORDER BY updated_at DESC, created_at DESC, rowid DESC
            LIMIT 1;
            """,
            bindings: [.text(projectID)]
        )
        return try rows.first.map(ChatSession.fromRow)
    }

    public func listProjectSessions(for projectID: String) async throws -> [ChatSession] {
        let rows = try database.query(
            """
            SELECT * FROM chat_sessions
            WHERE project_id = ? AND session_scope = 'project'
            ORDER BY updated_at DESC, created_at DESC;
            """,
            bindings: [.text(projectID)]
        )
        return try rows.map(ChatSession.fromRow)
    }

    public func findSession(id: String) async throws -> ChatSession? {
        let rows = try database.query(
            "SELECT * FROM chat_sessions WHERE id = ?;",
            bindings: [.text(id)]
        )
        return try rows.first.map(ChatSession.fromRow)
    }

    public func createSession(_ session: ChatSession) async throws {
        try database.execute(
            """
            INSERT INTO chat_sessions (
                id, paper_id, project_id, session_scope, title, selected_skill_id, model_profile_id, thinking_enabled, thinking_effort, created_at, updated_at
            ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?);
            """,
            bindings: session.bindings
        )
    }

    public func renameSession(sessionID: String, title: String) async throws {
        try database.execute(
            """
            UPDATE chat_sessions
            SET title = ?, updated_at = ?
            WHERE id = ?;
            """,
            bindings: [
                .text(title),
                .text(DateCoding.encode(Date())),
                .text(sessionID)
            ]
        )
    }

    public func deleteSession(sessionID: String) async throws {
        try database.executeTransaction([
            (sql: "DELETE FROM chat_messages WHERE session_id = ?;", bindings: [.text(sessionID)]),
            (sql: "DELETE FROM chat_sessions WHERE id = ?;", bindings: [.text(sessionID)])
        ])
    }

    public func updateSessionConfiguration(sessionID: String, modelProfileID: String?, thinkingEnabled: Bool, selectedSkillID: String?) async throws {
        try await updateSessionConfiguration(
            sessionID: sessionID,
            modelProfileID: modelProfileID,
            thinkingEnabled: thinkingEnabled,
            thinkingEffort: .defaultEffort,
            selectedSkillID: selectedSkillID
        )
    }

    public func updateSessionConfiguration(
        sessionID: String,
        modelProfileID: String?,
        thinkingEnabled: Bool,
        thinkingEffort: LLMThinkingEffort,
        selectedSkillID: String?
    ) async throws {
        try database.execute(
            """
            UPDATE chat_sessions
            SET model_profile_id = ?, thinking_enabled = ?, thinking_effort = ?, selected_skill_id = ?, updated_at = ?
            WHERE id = ?;
            """,
            bindings: [
                modelProfileID.map { .text($0) } ?? .null,
                .int(thinkingEnabled ? 1 : 0),
                .text(thinkingEffort.rawValue),
                selectedSkillID.map { .text($0) } ?? .null,
                .text(DateCoding.encode(Date())),
                .text(sessionID)
            ]
        )
    }

    public func messages(for sessionID: String) async throws -> [ChatMessage] {
        let rows = try database.query(
            "SELECT * FROM chat_messages WHERE session_id = ? ORDER BY created_at ASC, rowid ASC;",
            bindings: [.text(sessionID)]
        )
        return try rows.map(ChatMessage.fromRow)
    }

    public func appendMessage(_ message: ChatMessage) async throws {
        try database.executeTransaction([
            (sql: """
                INSERT INTO chat_messages (
                    id, session_id, role, content, reasoning_content, context_refs_json, attachments_json, token_usage_json, context_trace_json, created_at
                ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?);
                """,
             bindings: message.bindings),
            (sql: "UPDATE chat_sessions SET updated_at = ? WHERE id = ?;",
             bindings: [.text(DateCoding.encode(Date())), .text(message.sessionID)])
        ])
    }

    public func deleteMessages(sessionID: String, fromMessageIDInclusive messageID: String) async throws {
        let rows = try database.query(
            "SELECT rowid AS row_id, created_at FROM chat_messages WHERE id = ? AND session_id = ? LIMIT 1;",
            bindings: [.text(messageID), .text(sessionID)]
        )
        guard let anchor = rows.first,
              let rowID = anchor["row_id"]?.intValue else {
            return
        }
        let createdAt = try anchor.requiredText("created_at")
        try database.executeTransaction([
            (sql: """
                DELETE FROM chat_messages
                WHERE session_id = ? AND (created_at > ? OR (created_at = ? AND rowid >= ?));
                """,
             bindings: [.text(sessionID), .text(createdAt), .text(createdAt), .int(rowID)]),
            (sql: "DELETE FROM chat_session_summaries WHERE session_id = ?;",
             bindings: [.text(sessionID)]),
            (sql: "UPDATE chat_sessions SET updated_at = ? WHERE id = ?;",
             bindings: [.text(DateCoding.encode(Date())), .text(sessionID)])
        ])
    }
}

private extension ChatSession {
    var bindings: [SQLiteBinding] {
        [
            .text(id),
            paperID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? .null : .text(paperID),
            projectID.map { .text($0) } ?? .null,
            .text(sessionScope.rawValue),
            .text(title),
            selectedSkillID.map { .text($0) } ?? .null,
            modelProfileID.map { .text($0) } ?? .null,
            .int(thinkingEnabled ? 1 : 0),
            .text(thinkingEffort.rawValue),
            .text(DateCoding.encode(createdAt)),
            .text(DateCoding.encode(updatedAt))
        ]
    }

    static func fromRow(_ row: [String: SQLiteValue]) throws -> ChatSession {
        let scopeRaw = row.optionalText("session_scope") ?? ChatSessionScope.paper.rawValue
        let effortRaw = row.optionalText("thinking_effort") ?? LLMThinkingEffort.defaultEffort.rawValue
        return ChatSession(
            id: try row.requiredText("id"),
            paperID: row.optionalText("paper_id") ?? "",
            projectID: row.optionalText("project_id"),
            sessionScope: ChatSessionScope(rawValue: scopeRaw) ?? .paper,
            title: try row.requiredText("title"),
            selectedSkillID: row.optionalText("selected_skill_id"),
            modelProfileID: row.optionalText("model_profile_id"),
            thinkingEnabled: (row["thinking_enabled"]?.intValue ?? 1) != 0,
            thinkingEffort: LLMThinkingEffort(rawValue: effortRaw) ?? .defaultEffort,
            createdAt: DateCoding.decode(try row.requiredText("created_at")),
            updatedAt: DateCoding.decode(try row.requiredText("updated_at"))
        )
    }
}

private extension ChatMessage {
    var bindings: [SQLiteBinding] {
        [
            .text(id),
            .text(sessionID),
            .text(role.rawValue),
            .text(content),
            reasoningContent.map { .text($0) } ?? .null,
            .text(JSONCoding.encode(contextRefs, fallback: "[]")),
            .text(JSONCoding.encode(attachments, fallback: "[]")),
            tokenUsage.map { .text(JSONCoding.encode($0)) } ?? .null,
            contextTrace.map { .text(JSONCoding.encode($0)) } ?? .null,
            .text(DateCoding.encode(createdAt))
        ]
    }

    static func fromRow(_ row: [String: SQLiteValue]) throws -> ChatMessage {
        ChatMessage(
            id: try row.requiredText("id"),
            sessionID: try row.requiredText("session_id"),
            role: ChatRole(rawValue: try row.requiredText("role")) ?? .assistant,
            content: try row.requiredText("content"),
            reasoningContent: row.optionalText("reasoning_content"),
            contextRefs: JSONCoding.decode([ContextReference].self, from: row.optionalText("context_refs_json")) ?? [],
            attachments: JSONCoding.decode([ChatMessageAttachment].self, from: row.optionalText("attachments_json")) ?? [],
            tokenUsage: JSONCoding.decode(TokenUsage.self, from: row.optionalText("token_usage_json")),
            contextTrace: JSONCoding.decode(ChatContextTrace.self, from: row.optionalText("context_trace_json")),
            createdAt: DateCoding.decode(try row.requiredText("created_at"))
        )
    }
}
