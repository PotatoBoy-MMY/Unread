//
//  Skill.swift
//  PaperReaderCore
//
//  作用：定义 Prompt-based Skill（提示词技能）的领域实体，用作智能体的系统 Prompt 包。
//  运行：被 Application/ChatUseCases 中的 ContextBuilder 读取并注入 LLM 提示词上下文。
//  输入：包含 Skill 的标识 ID、显示名称、描述、系统 prompt 内容等属性。
//  输出：无直接输出，作为值对象/实体存储和传递。
//  注意事项：第一阶段的 Skill 仅作为 Prompt 模板，不包含任何可执行代码以保障安全性。
//

import Foundation

public struct Skill: Identifiable, Equatable, Sendable, Codable {
    public let id: String
    public var name: String
    public var description: String
    public var systemPrompt: String
    public var createdAt: Date
    public var updatedAt: Date

    public init(
        id: String,
        name: String,
        description: String,
        systemPrompt: String,
        createdAt: Date,
        updatedAt: Date
    ) {
        self.id = id
        self.name = name
        self.description = description
        self.systemPrompt = systemPrompt
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }
}
