//
//  ManageChatSessionUseCases.swift
//  PaperReaderCore
//
//  作用：提供对话会话管理用例（重命名会话、删除会话、从指定消息截断以便重新生成或编辑重发）。
//  运行：由 AppContainer 注入至阅读页、项目页对话视图模型。
//  输入：会话 ID、新标题或截断起始消息 ID。
//  输出：更新后的持久化状态。
//  注意事项：删除会话会级联移除所属消息；截断消息用于“重新生成”与“编辑后重发”。
//

import Foundation

public struct RenameChatSessionUseCase: Sendable {
    private let chatRepository: ChatRepository

    public init(chatRepository: ChatRepository) {
        self.chatRepository = chatRepository
    }

    public func execute(sessionID: String, title: String) async throws -> String {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw AppError.validation("会话标题不能为空。")
        }
        try await chatRepository.renameSession(sessionID: sessionID, title: trimmed)
        return trimmed
    }
}

public struct DeleteChatSessionUseCase: Sendable {
    private let chatRepository: ChatRepository

    public init(chatRepository: ChatRepository) {
        self.chatRepository = chatRepository
    }

    public func execute(sessionID: String) async throws {
        try await chatRepository.deleteSession(sessionID: sessionID)
    }
}

public struct TruncateChatMessagesUseCase: Sendable {
    private let chatRepository: ChatRepository

    public init(chatRepository: ChatRepository) {
        self.chatRepository = chatRepository
    }

    public func execute(sessionID: String, fromMessageIDInclusive messageID: String) async throws {
        try await chatRepository.deleteMessages(sessionID: sessionID, fromMessageIDInclusive: messageID)
    }
}
