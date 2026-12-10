//
//  SkillRepository.swift
//  PaperReaderCore
//
//  作用：定义技能（Skill）的仓储协议接口，规定其存储与查询行为。
//  运行：由 Application 层和 Presentation 层通过 UseCase 调用，具体实现在 Infrastructure/Database。
//  输入：方法参数包含技能实体、查询的标识 ID 等。
//  输出：返回技能实体、技能实体数组等。
//  注意事项：由于是领域仓储协议，必须是不依赖具体存储实现（如 SQLite）的纯 Swift 协议。
//

import Foundation

public protocol SkillRepository: Sendable {
    func list() async throws -> [Skill]
    func find(id: String) async throws -> Skill?
    func save(_ skill: Skill) async throws
    func delete(id: String) async throws
}
