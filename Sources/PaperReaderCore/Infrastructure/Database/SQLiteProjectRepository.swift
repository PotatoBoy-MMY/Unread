//
//  SQLiteProjectRepository.swift
//  PaperReaderCore
//
//  作用：实现 ProjectRepository，管理研究项目、项目论文关联列表与按项目过滤关联数据的 SQLite 持久化。
//  运行：由 AppContainer 注入，供项目清单、项目详情、阅读器与智能对话上下文构建用例调用。
//  输入：ResearchProject 实体、projectID、paperID 与角色排序参数。
//  输出：项目及关联论文列表（含 readingStatus 与 lastOpenedAt）或持久化结果。
//  注意事项：删除项目时同步清理 project 作用域对话会话；project_papers 与 project_notes 由外键级联删除。
//

import Foundation

public final class SQLiteProjectRepository: ProjectRepository, @unchecked Sendable {
    private let database: SQLiteDatabase

    public init(database: SQLiteDatabase) {
        self.database = database
    }

    public func insert(_ project: ResearchProject) async throws {
        try database.execute(
            """
            INSERT INTO projects (id, name, description, main_paper_id, created_at, updated_at)
            VALUES (?, ?, ?, ?, ?, ?);
            """,
            bindings: project.bindings
        )
    }

    public func update(_ project: ResearchProject) async throws {
        try database.execute(
            """
            UPDATE projects
            SET name = ?, description = ?, main_paper_id = ?, updated_at = ?
            WHERE id = ?;
            """,
            bindings: [
                .text(project.name),
                project.description.map { .text($0) } ?? .null,
                project.mainPaperID.isEmpty ? .null : .text(project.mainPaperID),
                .text(DateCoding.encode(project.updatedAt)),
                .text(project.id)
            ]
        )
    }

    public func delete(id: String) async throws {
        try database.executeTransaction([
            (sql: "DELETE FROM chat_sessions WHERE session_scope = 'project' AND project_id = ?;", bindings: [.text(id)]),
            (sql: "UPDATE chat_sessions SET project_id = NULL WHERE session_scope != 'project' AND project_id = ?;", bindings: [.text(id)]),
            (sql: "DELETE FROM projects WHERE id = ?;", bindings: [.text(id)])
        ])
    }

    func createWithMainPaper(_ project: ResearchProject) async throws {
        let now = DateCoding.encode(project.createdAt)
        try database.executeTransaction([
            (sql: """
                INSERT INTO projects (id, name, description, main_paper_id, created_at, updated_at)
                VALUES (?, ?, ?, ?, ?, ?);
                """,
             bindings: project.bindings),
            (sql: """
                INSERT INTO project_papers (project_id, paper_id, role, order_index, created_at, updated_at)
                VALUES (?, ?, ?, 0, ?, ?)
                ON CONFLICT(project_id, paper_id) DO UPDATE SET
                    role = excluded.role,
                    order_index = excluded.order_index,
                    updated_at = excluded.updated_at;
                """,
             bindings: [
                .text(project.id),
                .text(project.mainPaperID),
                .text(ProjectPaperRole.main.rawValue),
                .text(now),
                .text(now)
             ])
        ])
    }

    func replacePaperRolesAndOrder(
        projectID: String,
        orderedEntries: [(paperID: String, role: ProjectPaperRole)],
        updatedMainPaperID: String? = nil
    ) async throws {
        let now = DateCoding.encode(Date())
        try database.executeTransaction { transaction in
            for (offset, entry) in orderedEntries.enumerated() {
                try transaction.execute(
                    """
                    INSERT INTO project_papers (project_id, paper_id, role, order_index, created_at, updated_at)
                    VALUES (?, ?, ?, ?, ?, ?)
                    ON CONFLICT(project_id, paper_id) DO UPDATE SET
                        role = excluded.role,
                        order_index = excluded.order_index,
                        updated_at = excluded.updated_at;
                    """,
                    bindings: [
                        .text(projectID),
                        .text(entry.paperID),
                        .text(entry.role.rawValue),
                        .int(Int64(offset)),
                        .text(now),
                        .text(now)
                    ]
                )
            }
            if let updatedMainPaperID {
                try transaction.execute(
                    "UPDATE projects SET main_paper_id = ?, updated_at = ? WHERE id = ?;",
                    bindings: [
                        updatedMainPaperID.isEmpty ? .null : .text(updatedMainPaperID),
                        .text(now),
                        .text(projectID)
                    ]
                )
            } else {
                try transaction.execute(
                    "UPDATE projects SET updated_at = ? WHERE id = ?;",
                    bindings: [.text(now), .text(projectID)]
                )
            }
        }
    }

    public func list() async throws -> [ResearchProject] {
        let rows = try database.query("SELECT * FROM projects ORDER BY updated_at DESC;")
        return try rows.map(ResearchProject.fromRow)
    }

    public func find(id: String) async throws -> ResearchProject? {
        let rows = try database.query("SELECT * FROM projects WHERE id = ? LIMIT 1;", bindings: [.text(id)])
        return try rows.first.map(ResearchProject.fromRow)
    }

    public func addPaper(projectID: String, paperID: String, role: ProjectPaperRole, orderIndex: Int) async throws {
        let now = DateCoding.encode(Date())
        try database.executeTransaction([
            (sql: """
                INSERT INTO project_papers (project_id, paper_id, role, order_index, created_at, updated_at)
                VALUES (?, ?, ?, ?, ?, ?)
                ON CONFLICT(project_id, paper_id) DO UPDATE SET
                    role = excluded.role,
                    order_index = excluded.order_index,
                    updated_at = excluded.updated_at;
                """,
             bindings: [
                .text(projectID),
                .text(paperID),
                .text(role.rawValue),
                .int(Int64(orderIndex)),
                .text(now),
                .text(now)
             ]),
            (sql: "UPDATE projects SET updated_at = ? WHERE id = ?;",
             bindings: [.text(now), .text(projectID)])
        ])
    }

    public func removePaper(projectID: String, paperID: String) async throws {
        let now = DateCoding.encode(Date())
        let didRemove = try database.executeTransaction { transaction in
            let changes = try transaction.executeReturningChanges(
                """
                DELETE FROM project_papers
                WHERE project_id = ?
                  AND paper_id = ?
                  AND NOT EXISTS (
                      SELECT 1
                      FROM projects
                      WHERE id = ? AND main_paper_id = ?
                  );
                """,
                bindings: [.text(projectID), .text(paperID), .text(projectID), .text(paperID)]
            )
            if changes > 0 {
                try transaction.execute(
                    """
                    DELETE FROM project_source_preferences
                    WHERE project_id = ? AND paper_id = ?;
                    """,
                    bindings: [.text(projectID), .text(paperID)]
                )
                try transaction.execute(
                    "UPDATE projects SET updated_at = ? WHERE id = ?;",
                    bindings: [.text(now), .text(projectID)]
                )
            }
            return changes > 0
        }
        if !didRemove, let project = try await find(id: projectID), project.mainPaperID == paperID {
            throw AppError.validation("不能移除主论文，请先设置其他论文为主论文。")
        }
    }

    public func papers(projectID: String) async throws -> [Paper] {
        let rows = try database.query(
            """
            SELECT p.*
            FROM papers p
            INNER JOIN project_papers pp ON pp.paper_id = p.id
            WHERE pp.project_id = ?
            ORDER BY pp.order_index ASC, pp.created_at ASC;
            """,
            bindings: [.text(projectID)]
        )
        return try rows.map(PaperRowMapper.fromRow)
    }

    public func paperRefs(projectID: String) async throws -> [ProjectPaperRef] {
        let rows = try database.query(
            "SELECT * FROM project_papers WHERE project_id = ? ORDER BY order_index ASC, created_at ASC;",
            bindings: [.text(projectID)]
        )
        return try rows.map(ProjectPaperRef.fromRow)
    }

    public func projects(containing paperID: String) async throws -> [ResearchProject] {
        let rows = try database.query(
            """
            SELECT p.*
            FROM projects p
            INNER JOIN project_papers pp ON pp.project_id = p.id
            WHERE pp.paper_id = ?
            ORDER BY p.updated_at DESC;
            """,
            bindings: [.text(paperID)]
        )
        return try rows.map(ResearchProject.fromRow)
    }

    public func projects(whereMainPaperIs paperID: String) async throws -> [ResearchProject] {
        let rows = try database.query(
            "SELECT * FROM projects WHERE main_paper_id = ? ORDER BY updated_at DESC;",
            bindings: [.text(paperID)]
        )
        return try rows.map(ResearchProject.fromRow)
    }
}

private enum PaperRowMapper {
    static func fromRow(_ row: [String: SQLiteValue]) throws -> Paper {
        let statusRaw = row.optionalText("reading_status") ?? PaperReadingStatus.unread.rawValue
        return Paper(
            id: try row.requiredText("id"),
            title: try row.requiredText("title"),
            authors: JSONCoding.decodeStrings(try row.requiredText("authors_json")),
            year: row.optionalInt("year"),
            venue: row.optionalText("venue"),
            doi: row.optionalText("doi"),
            abstract: row.optionalText("abstract"),
            tags: JSONCoding.decodeStrings(try row.requiredText("tags_json")),
            mainAttachmentID: row.optionalText("main_attachment_id"),
            readingStatus: PaperReadingStatus(rawValue: statusRaw) ?? .unread,
            lastOpenedAt: row.optionalText("last_opened_at").map(DateCoding.decode),
            createdAt: DateCoding.decode(try row.requiredText("created_at")),
            updatedAt: DateCoding.decode(try row.requiredText("updated_at"))
        )
    }
}

private extension ResearchProject {
    var bindings: [SQLiteBinding] {
        [
            .text(id),
            .text(name),
            description.map { .text($0) } ?? .null,
            .text(mainPaperID),
            .text(DateCoding.encode(createdAt)),
            .text(DateCoding.encode(updatedAt))
        ]
    }

    static func fromRow(_ row: [String: SQLiteValue]) throws -> ResearchProject {
        ResearchProject(
            id: try row.requiredText("id"),
            name: try row.requiredText("name"),
            description: row.optionalText("description"),
            mainPaperID: row.optionalText("main_paper_id") ?? "",
            createdAt: DateCoding.decode(try row.requiredText("created_at")),
            updatedAt: DateCoding.decode(try row.requiredText("updated_at"))
        )
    }
}

private extension ProjectPaperRef {
    static func fromRow(_ row: [String: SQLiteValue]) throws -> ProjectPaperRef {
        ProjectPaperRef(
            projectID: try row.requiredText("project_id"),
            paperID: try row.requiredText("paper_id"),
            role: ProjectPaperRole(rawValue: try row.requiredText("role")) ?? .related,
            orderIndex: Int(try row.requiredInt64("order_index")),
            createdAt: DateCoding.decode(try row.requiredText("created_at")),
            updatedAt: DateCoding.decode(try row.requiredText("updated_at"))
        )
    }
}
