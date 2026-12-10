//
//  SkillUseCases.swift
//  PaperReaderCore
//
//  作用：实现技能（Skill）的四个主要应用层用例：列表、保存、删除、导入。
//  运行：被 Settings/Agent 相关的 Presentation 层模型调用，用以管理智能体的 Prompt 技能库。
//  输入：方法接收 Skill 数据、JSON 字符串等。
//  输出：返回相应的 Skill 实体或数组。
//  注意事项：导入功能将解析 JSON 格式数据，解析失败时返回具体的 Domain 错误信息。
//

import Foundation

public struct ListSkillsUseCase: Sendable {
    private let repository: SkillRepository

    public init(repository: SkillRepository) {
        self.repository = repository
    }

    public func execute() async throws -> [Skill] {
        try await repository.list()
    }
}

public struct SaveSkillUseCase: Sendable {
    private let repository: SkillRepository

    public init(repository: SkillRepository) {
        self.repository = repository
    }

    public func execute(
        id: String?,
        name: String,
        description: String,
        systemPrompt: String
    ) async throws -> Skill {
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedDesc = description.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedPrompt = systemPrompt.trimmingCharacters(in: .whitespacesAndNewlines)

        guard !trimmedName.isEmpty else {
            throw AppError.database("技能名称不能为空")
        }

        let skillId = id ?? UUID().uuidString
        let now = Date()
        
        let existing = try await repository.find(id: skillId)
        let createdAt = existing?.createdAt ?? now

        let skill = Skill(
            id: skillId,
            name: trimmedName,
            description: trimmedDesc,
            systemPrompt: trimmedPrompt,
            createdAt: createdAt,
            updatedAt: now
        )

        try await repository.save(skill)
        return skill
    }
}

public struct DeleteSkillUseCase: Sendable {
    private let repository: SkillRepository

    public init(repository: SkillRepository) {
        self.repository = repository
    }

    public func execute(id: String) async throws {
        try await repository.delete(id: id)
    }
}

public struct ImportSkillUseCase: Sendable {
    private let saveSkillUseCase: SaveSkillUseCase

    public init(saveSkillUseCase: SaveSkillUseCase) {
        self.saveSkillUseCase = saveSkillUseCase
    }

    private struct ImportPayload: Codable {
        let name: String
        let description: String?
        let systemPrompt: String
    }

    public func execute(jsonString: String) async throws -> Skill {
        guard let data = jsonString.data(using: .utf8) else {
            throw AppError.database("无效的文本编码")
        }

        let decoder = JSONDecoder()
        let payload: ImportPayload
        do {
            payload = try decoder.decode(ImportPayload.self, from: data)
        } catch {
            throw AppError.database("技能 JSON 解析失败: \(error.localizedDescription)")
        }

        return try await saveSkillUseCase.execute(
            id: nil,
            name: payload.name,
            description: payload.description ?? "",
            systemPrompt: payload.systemPrompt
        )
    }
}
