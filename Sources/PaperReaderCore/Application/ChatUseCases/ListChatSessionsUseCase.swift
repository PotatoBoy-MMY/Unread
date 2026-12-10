//
//  ListChatSessionsUseCase.swift
//  PaperReaderCore
//
//  作用：列出指定论文或研究项目下的历史 AI 对话会话列表。
//  运行：由 ReaderViewModel 与 ProjectDetailViewModel 调用。
//  输入：paperID + 可选 projectID，或项目 ID。
//  输出：按最近更新时间倒序排列的 ChatSession 列表。
//  注意事项：项目会话使用 listProjectSessions 独立查询，不与单篇论文混淆。
//

import Foundation

public struct ListChatSessionsUseCase: Sendable {
    private let chatRepository: ChatRepository

    public init(chatRepository: ChatRepository) {
        self.chatRepository = chatRepository
    }

    public func execute(paperID: String, projectID: String?) async throws -> [ChatSession] {
        try await chatRepository.listSessions(for: paperID, projectID: projectID)
    }

    public func executeForProject(projectID: String) async throws -> [ChatSession] {
        try await chatRepository.listProjectSessions(for: projectID)
    }
}
