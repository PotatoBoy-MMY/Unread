//
//  ChatPreferencesUseCases.swift
//  PaperReaderCore
//
//  作用：提供全局对话偏好（最近使用的对话模型与推理强度）的读取与更新用例。
//  运行：由 AppContainer 注入至 ReaderViewModel 与 ProjectDetailViewModel，在打开对话面板、切换模型/推理强度或发送消息时调用。
//  输入：ChatPreferencesRepository 仓储以及可选的 lastModelProfileID / lastThinkingEffort。
//  输出：读取或持久化更新后的 ChatPreferences 实体。
//  注意事项：update() 采用读取-合并-保存模式，允许单独更新模型或推理强度而不覆盖另一项；清除模型偏好需传明确的新值或使用 execute(_:)。
//

import Foundation

public struct LoadChatPreferencesUseCase: Sendable {
    private let repository: ChatPreferencesRepository

    public init(repository: ChatPreferencesRepository) {
        self.repository = repository
    }

    public func execute() async throws -> ChatPreferences {
        try await repository.load()
    }
}

public struct SaveChatPreferencesUseCase: Sendable {
    private let repository: ChatPreferencesRepository

    public init(repository: ChatPreferencesRepository) {
        self.repository = repository
    }

    public func execute(_ preferences: ChatPreferences) async throws {
        try await repository.save(preferences)
    }

    @discardableResult
    public func update(
        lastModelProfileID: String? = nil,
        updateModelProfileID: Bool = false,
        lastThinkingEffort: LLMThinkingEffort? = nil
    ) async throws -> ChatPreferences {
        var current = (try? await repository.load()) ?? .default
        if updateModelProfileID {
            current.lastModelProfileID = lastModelProfileID
        } else if let lastModelProfileID {
            current.lastModelProfileID = lastModelProfileID
        }
        if let lastThinkingEffort {
            current.lastThinkingEffort = lastThinkingEffort
        }
        try await repository.save(current)
        return current
    }
}
