//
//  LoadChatUseCase.swift
//  PaperReaderCore
//
//  作用：加载或新建单篇论文及研究项目级别的 AI 对话会话与配置。
//  运行：由 ReaderViewModel（论文级）与 ProjectDetailViewModel（项目级）调用。
//  输入：paperID/paperTitle/projectID 或 projectID/projectName。
//  输出：包含 ChatSession 与历史消息数组的 LoadedChat。
//  注意事项：项目级会话采用 sessionScope = .project 与空 paperID，与单篇论文会话隔离保存。
//

import Foundation

public struct LoadedChat: Equatable, Sendable {
    public let session: ChatSession
    public let messages: [ChatMessage]

    public init(session: ChatSession, messages: [ChatMessage]) {
        self.session = session
        self.messages = messages
    }
}

public struct LoadChatUseCase: Sendable {
    private let chatRepository: ChatRepository

    public init(chatRepository: ChatRepository) {
        self.chatRepository = chatRepository
    }

    public func execute(paperID: String, paperTitle: String, projectID: String?) async throws -> LoadedChat {
        if let session = try await chatRepository.latestSession(for: paperID, projectID: projectID) {
            let messages = try await chatRepository.messages(for: session.id)
            return LoadedChat(session: session, messages: messages)
        }

        let now = Date()
        let session = ChatSession(
            id: UUID().uuidString,
            paperID: paperID,
            projectID: projectID,
            sessionScope: .paper,
            title: defaultChatTitle(paperTitle: paperTitle),
            createdAt: now,
            updatedAt: now
        )
        try await chatRepository.createSession(session)
        return LoadedChat(session: session, messages: [])
    }

    public func executeForProject(projectID: String, projectName: String) async throws -> LoadedChat {
        if let session = try await chatRepository.latestProjectSession(for: projectID) {
            let messages = try await chatRepository.messages(for: session.id)
            return LoadedChat(session: session, messages: messages)
        }

        let now = Date()
        let session = ChatSession(
            id: UUID().uuidString,
            paperID: "",
            projectID: projectID,
            sessionScope: .project,
            title: ChatSessionTitlePolicy.defaultTitle,
            createdAt: now,
            updatedAt: now
        )
        try await chatRepository.createSession(session)
        return LoadedChat(session: session, messages: [])
    }
}

public struct CreateChatSessionUseCase: Sendable {
    private let chatRepository: ChatRepository

    public init(chatRepository: ChatRepository) {
        self.chatRepository = chatRepository
    }

    public func execute(
        paperID: String,
        paperTitle: String,
        projectID: String?,
        modelProfileID: String?,
        thinkingEnabled: Bool,
        thinkingEffort: LLMThinkingEffort = .defaultEffort
    ) async throws -> LoadedChat {
        let now = Date()
        let session = ChatSession(
            id: UUID().uuidString,
            paperID: paperID,
            projectID: projectID,
            sessionScope: .paper,
            title: defaultChatTitle(paperTitle: paperTitle),
            modelProfileID: modelProfileID,
            thinkingEnabled: thinkingEnabled,
            thinkingEffort: thinkingEffort,
            createdAt: now,
            updatedAt: now
        )
        try await chatRepository.createSession(session)
        return LoadedChat(session: session, messages: [])
    }

    public func executeForProject(
        projectID: String,
        projectName: String,
        modelProfileID: String?,
        thinkingEnabled: Bool,
        thinkingEffort: LLMThinkingEffort = .defaultEffort
    ) async throws -> LoadedChat {
        let now = Date()
        let session = ChatSession(
            id: UUID().uuidString,
            paperID: "",
            projectID: projectID,
            sessionScope: .project,
            title: ChatSessionTitlePolicy.defaultTitle,
            modelProfileID: modelProfileID,
            thinkingEnabled: thinkingEnabled,
            thinkingEffort: thinkingEffort,
            createdAt: now,
            updatedAt: now
        )
        try await chatRepository.createSession(session)
        return LoadedChat(session: session, messages: [])
    }
}

public struct SaveChatSessionConfigurationUseCase: Sendable {
    private let chatRepository: ChatRepository

    public init(chatRepository: ChatRepository) {
        self.chatRepository = chatRepository
    }

    public func execute(
        sessionID: String,
        modelProfileID: String?,
        thinkingEnabled: Bool,
        thinkingEffort: LLMThinkingEffort = .defaultEffort,
        selectedSkillID: String?
    ) async throws {
        try await chatRepository.updateSessionConfiguration(
            sessionID: sessionID,
            modelProfileID: modelProfileID,
            thinkingEnabled: thinkingEnabled,
            thinkingEffort: thinkingEffort,
            selectedSkillID: selectedSkillID
        )
    }
}

private func defaultChatTitle(paperTitle _: String) -> String {
    ChatSessionTitlePolicy.defaultTitle
}
