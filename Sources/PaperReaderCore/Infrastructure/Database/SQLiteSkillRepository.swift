//
//  SQLiteSkillRepository.swift
//  PaperReaderCore
//
//  作用：实现技能（Skill）的 SQLite 数据库存储。
//  运行：注入 AppContainer，并在 LLM 对话和设置界面中被 UseCases 调用。
//  输入：输入技能 ID 进行查询，或传入技能实例进行保存。
//  输出：返回技能实体、技能实体数组。
//  注意事项：所有日期类型使用 DateCoding 编解码为标准文本。
//

import Foundation

public final class SQLiteSkillRepository: SkillRepository, @unchecked Sendable {
    private let database: SQLiteDatabase

    public init(database: SQLiteDatabase) {
        self.database = database
    }

    public func list() async throws -> [Skill] {
        let rows = try database.query(
            "SELECT * FROM skills ORDER BY name ASC, created_at ASC;"
        )
        return try rows.map(Skill.fromRow)
    }

    public func find(id: String) async throws -> Skill? {
        let rows = try database.query(
            "SELECT * FROM skills WHERE id = ? LIMIT 1;",
            bindings: [.text(id)]
        )
        return try rows.first.map(Skill.fromRow)
    }

    public func save(_ skill: Skill) async throws {
        let exists = try await find(id: skill.id) != nil
        if exists {
            try database.execute(
                """
                UPDATE skills
                SET name = ?, description = ?, system_prompt = ?, updated_at = ?
                WHERE id = ?;
                """,
                bindings: [
                    .text(skill.name),
                    .text(skill.description),
                    .text(skill.systemPrompt),
                    .text(DateCoding.encode(skill.updatedAt)),
                    .text(skill.id)
                ]
            )
        } else {
            try database.execute(
                """
                INSERT INTO skills (id, name, description, system_prompt, created_at, updated_at)
                VALUES (?, ?, ?, ?, ?, ?);
                """,
                bindings: [
                    .text(skill.id),
                    .text(skill.name),
                    .text(skill.description),
                    .text(skill.systemPrompt),
                    .text(DateCoding.encode(skill.createdAt)),
                    .text(DateCoding.encode(skill.updatedAt))
                ]
            )
        }
    }

    public func delete(id: String) async throws {
        try database.execute(
            "DELETE FROM skills WHERE id = ?;",
            bindings: [.text(id)]
        )
    }
}

private extension Skill {
    static func fromRow(_ row: [String: SQLiteValue]) throws -> Skill {
        Skill(
            id: try row.requiredText("id"),
            name: try row.requiredText("name"),
            description: try row.requiredText("description"),
            systemPrompt: try row.requiredText("system_prompt"),
            createdAt: DateCoding.decode(try row.requiredText("created_at")),
            updatedAt: DateCoding.decode(try row.requiredText("updated_at"))
        )
    }
}
