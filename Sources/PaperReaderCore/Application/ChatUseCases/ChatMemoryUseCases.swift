//
//  ChatMemoryUseCases.swift
//  PaperReaderCore
//
//  作用：将超出最近消息窗口的早期对话历史压缩为会话摘要与项目长期记忆，优先调用已配置 LLM 提炼，离线时自动回退本地规则摘要。
//  运行：每轮对话完成后由 SendChatMessageUseCase 触发调用。
//  输入：当前 ChatSession 与完整历史消息列表。
//  输出：持久化到 chat_session_summaries 与 project_context_summaries。
//  注意事项：LLM 摘要采用可选依赖与低温度参数，任何网络/密钥失败均安全回退为本地摘要。
//

import Foundation

public protocol ChatMemoryUpdating: Sendable {
    func execute(session: ChatSession, messages: [ChatMessage]) async throws
}

public struct UpdateChatMemoryUseCase: ChatMemoryUpdating {
    private let memoryRepository: ChatMemoryRepository
    private let llmGateway: LLMGateway?
    private let modelProfileRepository: ModelProfileRepository?
    private let chatPreferencesRepository: ChatPreferencesRepository?
    private let minimumMessagesBeforeSummary: Int
    private let recentRawMessagesToKeep: Int
    private let summaryRefreshStride: Int
    private let maxSummaryCharacters: Int

    public init(
        memoryRepository: ChatMemoryRepository,
        llmGateway: LLMGateway? = nil,
        modelProfileRepository: ModelProfileRepository? = nil,
        chatPreferencesRepository: ChatPreferencesRepository? = nil,
        minimumMessagesBeforeSummary: Int = 8,
        recentRawMessagesToKeep: Int = 6,
        summaryRefreshStride: Int = 4,
        maxSummaryCharacters: Int = 1_600
    ) {
        self.memoryRepository = memoryRepository
        self.llmGateway = llmGateway
        self.modelProfileRepository = modelProfileRepository
        self.chatPreferencesRepository = chatPreferencesRepository
        self.minimumMessagesBeforeSummary = max(2, minimumMessagesBeforeSummary)
        self.recentRawMessagesToKeep = max(2, recentRawMessagesToKeep)
        self.summaryRefreshStride = max(1, summaryRefreshStride)
        self.maxSummaryCharacters = max(400, maxSummaryCharacters)
    }

    public func execute(session: ChatSession, messages: [ChatMessage]) async throws {
        let summarizableMessages = eligibleMessages(from: messages)
        let summarizableCount = max(0, summarizableMessages.count - recentRawMessagesToKeep)
        guard summarizableCount >= minimumMessagesBeforeSummary else {
            return
        }

        let existingSessionSummary = try await memoryRepository.sessionSummary(sessionID: session.id)
        let lastSummarizedMessageID = summarizableMessages[summarizableCount - 1].id
        if existingSessionSummary?.lastSummarizedMessageID == lastSummarizedMessageID {
            return
        }
        if let existingSessionSummary,
           summarizableCount < existingSessionSummary.summarizedMessageCount + summaryRefreshStride {
            return
        }

        let now = Date()
        let summarizedMessages = Array(summarizableMessages.prefix(summarizableCount))
        let llmSummaryText = await generateLLMRollingSummaryIfAvailable(
            session: session,
            existingSummary: existingSessionSummary?.summary,
            messages: summarizedMessages
        )
        let sessionSummaryText = llmSummaryText ?? makeSessionSummary(
            session: session,
            messages: summarizedMessages,
            summarizedMessageCount: summarizableCount
        )
        let sessionSummary = ChatSessionSummary(
            id: existingSessionSummary?.id ?? UUID().uuidString,
            sessionID: session.id,
            summary: limited(sessionSummaryText, maxCharacters: maxSummaryCharacters),
            summarizedMessageCount: summarizableCount,
            lastSummarizedMessageID: lastSummarizedMessageID,
            createdAt: existingSessionSummary?.createdAt ?? now,
            updatedAt: now
        )
        try await memoryRepository.upsertSessionSummary(sessionSummary)

        guard let projectID = session.projectID else {
            return
        }
        let existingProjectSummary = try await memoryRepository.projectSummary(projectID: projectID)
        let projectSummaryText = makeProjectSummary(
            session: session,
            sessionSummary: sessionSummary,
            existingProjectSummary: existingProjectSummary
        )
        var sourceSessionIDs = existingProjectSummary?.sourceSessionIDs ?? []
        if !sourceSessionIDs.contains(session.id) {
            sourceSessionIDs.append(session.id)
        }
        let projectSummary = ProjectContextSummary(
            id: existingProjectSummary?.id ?? UUID().uuidString,
            projectID: projectID,
            summary: limited(projectSummaryText, maxCharacters: maxSummaryCharacters * 2),
            sourceSessionIDs: sourceSessionIDs,
            createdAt: existingProjectSummary?.createdAt ?? now,
            updatedAt: now
        )
        try await memoryRepository.upsertProjectSummary(projectSummary)
    }

    private func generateLLMRollingSummaryIfAvailable(
        session: ChatSession,
        existingSummary: String?,
        messages: [ChatMessage]
    ) async -> String? {
        guard let llmGateway else {
            return nil
        }
        let targetProfileID: String?
        if let sessionProfileID = session.modelProfileID {
            targetProfileID = sessionProfileID
        } else if let lastID = try? await chatPreferencesRepository?.load().lastModelProfileID {
            targetProfileID = lastID
        } else if let profiles = try? await modelProfileRepository?.list(),
                  let fallback = profiles.first(where: { $0.isDefault }) ?? profiles.first {
            targetProfileID = fallback.id
        } else {
            targetProfileID = nil
        }

        let recentWindow = messages.suffix(12).map { msg -> String in
            let roleLabel = msg.role == .user ? "用户" : "助手"
            return "\(roleLabel)：\(excerpt(msg.content, maxCharacters: 260))"
        }.joined(separator: "\n")

        var promptParts: [String] = []
        if let existingSummary, !existingSummary.isEmpty {
            promptParts.append("已有早期记忆：\n\(existingSummary)")
        }
        promptParts.append("需要压缩的新增历史对话：\n\(recentWindow)")
        promptParts.append("请用 3-6 条简洁中文要点提炼核心研究问题、已验证结论、重要数据与待跟进项（不超过 450 字）。只输出要点列表，不要开场白。")

        let llmContext = LLMContext(
            messages: [
                LLMMessage(role: .system, content: "你是学术阅读对话的滚动记忆压缩器。请准确保留论文章节号、实验结论与用户核心需求，不编造事实。"),
                LLMMessage(role: .user, content: promptParts.joined(separator: "\n\n"))
            ],
            contextRefs: [],
            composition: nil
        )
        guard let response = try? await llmGateway.complete(request: LLMGatewayRequest(
            modelProfileID: targetProfileID,
            thinkingEnabled: false,
            context: llmContext,
            clientRequestID: "memory-summary-\(session.id)-\(messages.count)"
        )) else {
            return nil
        }
        if response.finishReason == "missing_api_configuration" {
            return nil
        }
        let cleaned = response.content.trimmingCharacters(in: .whitespacesAndNewlines)
        if cleaned.isEmpty || cleaned == DefaultLLMGateway.missingAPIConfigurationMessage {
            return nil
        }
        return cleaned
    }

    private func eligibleMessages(from messages: [ChatMessage]) -> [ChatMessage] {
        messages.filter { message in
            (message.role == .user || message.role == .assistant)
                && !message.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
    }

    private func makeSessionSummary(
        session: ChatSession,
        messages: [ChatMessage],
        summarizedMessageCount: Int
    ) -> String {
        let userMessages = messages.filter { $0.role == .user }.map(\.content)
        let assistantMessages = messages.filter { $0.role == .assistant }.map(\.content)
        let recentUserFocus = userMessages.suffix(3).map { excerpt($0, maxCharacters: 180) }
        let latestAssistant = assistantMessages.last.map { excerpt($0, maxCharacters: 220) }

        var lines = [
            "会话摘要（\(session.title)，已压缩 \(summarizedMessageCount) 条早期消息）："
        ]
        if let firstGoal = userMessages.first {
            lines.append("- 早期目标：\(excerpt(firstGoal, maxCharacters: 240))")
        }
        if !recentUserFocus.isEmpty {
            lines.append("- 后续用户关注：\(recentUserFocus.joined(separator: "；"))")
        }
        if let latestAssistant {
            lines.append("- 最近助手结论：\(latestAssistant)")
        }
        return lines.joined(separator: "\n")
    }

    private func makeProjectSummary(
        session: ChatSession,
        sessionSummary: ChatSessionSummary,
        existingProjectSummary: ProjectContextSummary?
    ) -> String {
        let startMarker = "<session-memory id=\"\(session.id)\">"
        let endMarker = "</session-memory>"
        let sessionBlock = """
        \(startMarker)
        会话：\(session.title)
        \(sessionSummary.summary)
        \(endMarker)
        """

        guard let existing = existingProjectSummary?.summary,
              !existing.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return """
            项目长期摘要：
            \(sessionBlock)
            """
        }

        if let startRange = existing.range(of: startMarker),
           let endRange = existing.range(of: endMarker, range: startRange.upperBound..<existing.endIndex) {
            var updated = existing
            updated.replaceSubrange(startRange.lowerBound..<endRange.upperBound, with: sessionBlock)
            return updated
        }

        return """
        \(existing.trimmingCharacters(in: .whitespacesAndNewlines))

        \(sessionBlock)
        """
    }

    private func excerpt(_ text: String, maxCharacters: Int) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count > maxCharacters else {
            return trimmed
        }
        let index = trimmed.index(trimmed.startIndex, offsetBy: maxCharacters, limitedBy: trimmed.endIndex) ?? trimmed.endIndex
        return "\(trimmed[..<index])..."
    }

    private func limited(_ text: String, maxCharacters: Int) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count > maxCharacters else {
            return trimmed
        }
        let index = trimmed.index(trimmed.endIndex, offsetBy: -maxCharacters, limitedBy: trimmed.startIndex) ?? trimmed.startIndex
        return "[前文项目记忆因长度限制截断]\n\(trimmed[index...])"
    }
}
