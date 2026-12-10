//
//  ChatRepository.swift
//  PaperReaderCore
//
//  作用：定义论文/项目对话会话及消息历史的持久化仓储协议。
//  运行：由 SQLiteChatRepository 实现，被各对话 UseCase 依赖。
//  输入：paperID / projectID / sessionID 及 ChatSession / ChatMessage 实体。
//  输出：会话与消息列表及状态变更。
//  注意事项：新增的会话管理与项目级对话方法在扩展中提供默认回退，保证既有测试 Mock 兼容。
//

import Foundation

public protocol ChatRepository: Sendable {
    func latestSession(for paperID: String) async throws -> ChatSession?
    func latestSession(for paperID: String, projectID: String?) async throws -> ChatSession?
    func listSessions(for paperID: String, projectID: String?) async throws -> [ChatSession]
    func latestProjectSession(for projectID: String) async throws -> ChatSession?
    func listProjectSessions(for projectID: String) async throws -> [ChatSession]
    func findSession(id: String) async throws -> ChatSession?
    func createSession(_ session: ChatSession) async throws
    func updateSessionConfiguration(sessionID: String, modelProfileID: String?, thinkingEnabled: Bool, selectedSkillID: String?) async throws
    func updateSessionConfiguration(
        sessionID: String,
        modelProfileID: String?,
        thinkingEnabled: Bool,
        thinkingEffort: LLMThinkingEffort,
        selectedSkillID: String?
    ) async throws
    func renameSession(sessionID: String, title: String) async throws
    func deleteSession(sessionID: String) async throws
    func messages(for sessionID: String) async throws -> [ChatMessage]
    func appendMessage(_ message: ChatMessage) async throws
    func deleteMessages(sessionID: String, fromMessageIDInclusive messageID: String) async throws
}

public extension ChatRepository {
    func updateSessionConfiguration(
        sessionID: String,
        modelProfileID: String?,
        thinkingEnabled: Bool,
        thinkingEffort: LLMThinkingEffort,
        selectedSkillID: String?
    ) async throws {
        try await updateSessionConfiguration(
            sessionID: sessionID,
            modelProfileID: modelProfileID,
            thinkingEnabled: thinkingEnabled,
            selectedSkillID: selectedSkillID
        )
    }

    func latestProjectSession(for projectID: String) async throws -> ChatSession? {
        try await listProjectSessions(for: projectID).first
    }

    func listProjectSessions(for projectID: String) async throws -> [ChatSession] {
        []
    }

    func renameSession(sessionID: String, title: String) async throws {}

    func deleteSession(sessionID: String) async throws {}

    func deleteMessages(sessionID: String, fromMessageIDInclusive messageID: String) async throws {}
}
