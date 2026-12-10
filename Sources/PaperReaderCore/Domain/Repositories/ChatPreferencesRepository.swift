//
//  ChatPreferencesRepository.swift
//  PaperReaderCore
//
//  作用：定义全局对话偏好仓储协议，负责读写用户最近使用的对话模型与推理强度偏好。
//  运行：由 SQLiteChatPreferencesRepository 实现，并被对话偏好用例与 LLMGateway 依赖。
//  输入：ChatPreferences 实体。
//  输出：异步读取或持久化后的全局对话偏好配置。
//  注意事项：仅负责偏好读写，不直接暴露底层 SQLite 实现细节。
//

import Foundation

public protocol ChatPreferencesRepository: Sendable {
    func load() async throws -> ChatPreferences
    func save(_ preferences: ChatPreferences) async throws
}
