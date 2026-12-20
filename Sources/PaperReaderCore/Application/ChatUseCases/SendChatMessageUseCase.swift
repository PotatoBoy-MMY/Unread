//
//  SendChatMessageUseCase.swift
//  PaperReaderCore
//
//  作用：执行单轮/多工具轮对话发送与流式接收（含上下文构建、Agent 工具步骤追踪与推送、思考过程流式推送与持久化、记忆更新）。
//  运行：由阅读页及项目页聊天编排调用。
//  输入：ChatSession、当前消息列表、用户消息、页码、模型配置与工具开关选项。
//  输出：流式 SendChatMessageStreamEvent 或完整回复 ChatMessage（附带 ChatContextTrace 与 toolSteps）。
//  注意事项：同时累积并持久化模型的 reasoningContent；工具异常时透传脱敏错误而非吞错；支持工具轮次上限配置与取消恢复。
//

import Foundation

public enum SendChatMessageProgress: Equatable, Sendable {
    case preparingContext
    case submittingToModel
    case thinking
    case readingContext
    case organizingAnswer
}

public enum SendChatMessageStreamEvent: Equatable, Sendable {
    case userMessageSaved(messageID: String)
    case progress(SendChatMessageProgress)
    case contextPrepared(ChatContextTrace)
    case toolStepUpdated(AgentToolStep)
    case assistantStarted(ChatMessage)
    case assistantReasoningDelta(messageID: String, delta: String)
    case assistantDelta(messageID: String, delta: String)
    case assistantCompleted(ChatMessage)
}

public struct SendChatMessageUseCase: Sendable {
    private enum ToolLoop {
        static let defaultMaxRounds = 6
        static let defaultFallbackToolTokens = 4_096
        static let maxToolCallsPerRound = 4
        static let minimumTruncatedTokens = 48
        static let forcedFinalAnswerPrompt = """
        工具调用轮次已用完。请不要继续调用任何工具；请只依据上方已有论文/项目上下文和工具结果，直接回答用户的问题。如果证据仍然不足，请明确说明缺少哪些信息，不要编造。
        """
        static let emptyForcedFinalAnswerFallback = "已停止继续调用工具，但模型没有基于现有上下文生成回答。请换个问法或缩小问题范围。"
    }

    private struct ToolLoopCompletion: Sendable {
        let response: LLMResponse
        let traceEntries: [ContextCompositionEntry]
        let toolSteps: [AgentToolStep]
    }

    private struct ToolRoundResult: Sendable {
        let messages: [LLMMessage]
        let traceEntries: [ContextCompositionEntry]
        let toolSteps: [AgentToolStep]
        let remainingToolTokens: Int
    }

    private let chatRepository: ChatRepository
    private let contextBuilder: ContextBuilder
    private let llmGateway: LLMGateway
    private let toolExecutor: LLMToolExecutor?
    private let chatMemoryUpdater: ChatMemoryUpdating?
    private let maxToolRounds: Int

    public init(
        chatRepository: ChatRepository,
        contextBuilder: ContextBuilder,
        llmGateway: LLMGateway,
        toolExecutor: LLMToolExecutor? = nil,
        chatMemoryUpdater: ChatMemoryUpdating? = nil,
        maxToolRounds: Int = 6
    ) {
        self.chatRepository = chatRepository
        self.contextBuilder = contextBuilder
        self.llmGateway = llmGateway
        self.toolExecutor = toolExecutor
        self.chatMemoryUpdater = chatMemoryUpdater
        self.maxToolRounds = max(1, maxToolRounds)
    }

    public func execute(
        session: ChatSession,
        currentMessages: [ChatMessage],
        content: String,
        contextRefs: [ContextReference],
        attachments: [ChatMessageAttachment] = [],
        currentPage: Int,
        currentAttachmentID: String? = nil,
        projectID: String?,
        modelProfileID: String? = nil,
        thinkingEnabled: Bool = false,
        thinkingEffort: LLMThinkingEffort = .defaultEffort,
        includeAutomaticContext: Bool = true,
        allowToolCalls: Bool = true
    ) async throws -> [ChatMessage] {
        let trimmed = content.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty || !attachments.isEmpty else {
            return currentMessages
        }

        let userMessage = ChatMessage(
            id: UUID().uuidString,
            sessionID: session.id,
            role: .user,
            content: trimmed,
            contextRefs: contextRefs,
            attachments: attachments,
            createdAt: Date()
        )
        let assistantMessage = try await execute(
            session: session,
            currentMessages: currentMessages,
            userMessage: userMessage,
            currentPage: currentPage,
            currentAttachmentID: currentAttachmentID,
            projectID: projectID,
            modelProfileID: modelProfileID,
            thinkingEnabled: thinkingEnabled,
            thinkingEffort: thinkingEffort,
            includeAutomaticContext: includeAutomaticContext,
            allowToolCalls: allowToolCalls
        )

        return currentMessages + [userMessage, assistantMessage]
    }

    public func execute(
        session: ChatSession,
        currentMessages: [ChatMessage],
        userMessage: ChatMessage,
        currentPage: Int,
        currentAttachmentID: String? = nil,
        projectID: String?,
        modelProfileID: String? = nil,
        thinkingEnabled: Bool = false,
        thinkingEffort: LLMThinkingEffort = .defaultEffort,
        includeAutomaticContext: Bool = true,
        allowToolCalls: Bool = true
    ) async throws -> ChatMessage {
        try Task.checkCancellation()
        let allowToolCalls = allowToolCalls && userMessage.projectTurn?.scope != .selectionsOnly
        var configuredSession = session
        configuredSession.modelProfileID = modelProfileID
        configuredSession.thinkingEnabled = thinkingEnabled
        configuredSession.thinkingEffort = thinkingEffort
        try await chatRepository.updateSessionConfiguration(
            sessionID: configuredSession.id,
            modelProfileID: modelProfileID,
            thinkingEnabled: thinkingEnabled,
            thinkingEffort: thinkingEffort,
            selectedSkillID: configuredSession.selectedSkillID
        )
        let validateSourcesFirst = session.sessionScope == .project
        if !validateSourcesFirst { try await chatRepository.appendMessage(userMessage) }

        let context = try await contextBuilder.buildContext(request: ContextBuildRequest(
            session: configuredSession,
            userMessage: userMessage,
            recentMessages: currentMessages,
            contextRefs: userMessage.contextRefs,
            currentPage: currentPage,
            currentAttachmentID: currentAttachmentID,
            projectID: projectID ?? configuredSession.projectID,
            modelProfile: nil,
            automaticContextEnabled: includeAutomaticContext
        ))
        var contextTrace = context.composition.map(ChatContextTrace.init(composition:))
        try Task.checkCancellation()
        if validateSourcesFirst { try await chatRepository.appendMessage(userMessage) }

        let completion = try await completeWithToolLoop(
            modelProfileID: modelProfileID,
            thinkingEnabled: thinkingEnabled,
            thinkingEffort: thinkingEffort,
            context: context,
            toolContext: LLMToolExecutionContext(
                session: configuredSession,
                currentPage: currentPage,
                currentAttachmentID: currentAttachmentID,
                projectID: projectID ?? configuredSession.projectID,
                contextRefs: userMessage.contextRefs,
                userAttachments: userMessage.attachments,
                projectFocus: userMessage.projectTurn?.current
            ),
            clientRequestIDBase: userMessage.id,
            userText: userMessage.content,
            allowToolCalls: allowToolCalls
        )
        let response = completion.response
        if response.finishReason == "missing_api_configuration" {
            throw AppError.validation("请先在设置中配置本地 API 与模型。")
        }
        contextTrace = mergedTrace(
            base: contextTrace,
            toolEntries: completion.traceEntries,
            toolSteps: completion.toolSteps
        )
        try Task.checkCancellation()

        let assistantMessage = ChatMessage(
            id: UUID().uuidString,
            sessionID: session.id,
            role: .assistant,
            content: response.content,
            reasoningContent: response.reasoningContent?.emptyAsNil,
            contextRefs: userMessage.contextRefs,
            tokenUsage: response.usage,
            contextTrace: contextTrace,
            createdAt: Date()
        )
        try await chatRepository.appendMessage(assistantMessage)
        if context.allowsMemoryUpdate, userMessage.projectTurn?.scope != .selectionsOnly {
            await updateChatMemoryIfNeeded(
                session: configuredSession,
                messages: currentMessages + [userMessage, assistantMessage]
            )
        }

        return assistantMessage
    }

    public func executeStreaming(
        session: ChatSession,
        currentMessages: [ChatMessage],
        userMessage: ChatMessage,
        currentPage: Int,
        currentAttachmentID: String? = nil,
        projectID: String?,
        modelProfileID: String? = nil,
        thinkingEnabled: Bool = false,
        thinkingEffort: LLMThinkingEffort = .defaultEffort,
        includeAutomaticContext: Bool = true,
        allowToolCalls: Bool = true,
        replacingMessageIDs: [String]? = nil,
        previouslyOfferedTools: Set<String> = [],
        onEvent: @Sendable @escaping (SendChatMessageStreamEvent) async -> Void
    ) async throws {
        try Task.checkCancellation()
        let allowToolCalls = allowToolCalls && userMessage.projectTurn?.scope != .selectionsOnly
        guard userMessage.sessionID == session.id, userMessage.role == .user,
              currentMessages.allSatisfy({ $0.sessionID == session.id }),
              replacingMessageIDs?.isEmpty != true else {
            throw AppError.validation("消息与当前会话不匹配。")
        }
        var configuredSession = session
        configuredSession.modelProfileID = modelProfileID
        configuredSession.thinkingEnabled = thinkingEnabled
        configuredSession.thinkingEffort = thinkingEffort
        try await chatRepository.updateSessionConfiguration(
            sessionID: configuredSession.id,
            modelProfileID: modelProfileID,
            thinkingEnabled: thinkingEnabled,
            thinkingEffort: thinkingEffort,
            selectedSkillID: configuredSession.selectedSkillID
        )
        try Task.checkCancellation()
        // 在写入问题前核对工具，服务断开时输入框仍可编辑原草稿。
        let toolContext = LLMToolExecutionContext(
            session: configuredSession,
            currentPage: currentPage,
            currentAttachmentID: currentAttachmentID,
            projectID: projectID ?? configuredSession.projectID,
            contextRefs: userMessage.contextRefs,
            userAttachments: userMessage.attachments,
            projectFocus: userMessage.projectTurn?.current
        )
        let available = allowToolCalls ? (await toolExecutor?.getTools(for: toolContext) ?? []) : []
        let tools = try ChatMention.tools(
            for: userMessage.content, available: available,
            previouslyOffered: previouslyOfferedTools, enabled: allowToolCalls
        )

        try Task.checkCancellation()
        let validateSourcesFirst = session.sessionScope == .project
        if replacingMessageIDs == nil, !validateSourcesFirst {
            try await chatRepository.appendMessage(userMessage)
            await onEvent(.userMessageSaved(messageID: userMessage.id))
        }
        try Task.checkCancellation()
        await onEvent(.progress(.preparingContext))
        let context = try await contextBuilder.buildContext(request: ContextBuildRequest(
            session: configuredSession,
            userMessage: userMessage,
            recentMessages: currentMessages,
            contextRefs: userMessage.contextRefs,
            currentPage: currentPage,
            currentAttachmentID: currentAttachmentID,
            projectID: projectID ?? configuredSession.projectID,
            modelProfile: nil,
            automaticContextEnabled: includeAutomaticContext,
            includeStoredSummaries: replacingMessageIDs == nil
        ))
        try Task.checkCancellation()
        if replacingMessageIDs == nil, validateSourcesFirst {
            try await chatRepository.appendMessage(userMessage)
            await onEvent(.userMessageSaved(messageID: userMessage.id))
        }
        var contextTrace = context.composition.map(ChatContextTrace.init(composition:))
        if let contextTrace {
            await onEvent(.contextPrepared(contextTrace))
        }
        try Task.checkCancellation()

        let assistantID = UUID().uuidString
        let startedAt = Date()
        var didStartAssistant = false
        var accumulatedReasoning = ""
        var accumulatedContent = ""
        var latestResponse: LLMResponse?
        var completedSteps: [AgentToolStep] = []
        let emptyAssistantFallback = "模型没有返回可显示内容，请重试或调整工具/模型设置。"

        func makeAssistantMessage(content: String, response: LLMResponse? = nil) -> ChatMessage {
            let persistedReasoning = accumulatedReasoning.emptyAsNil ?? response?.reasoningContent?.emptyAsNil
            return ChatMessage(
                id: assistantID,
                sessionID: session.id,
                role: .assistant,
                content: content,
                reasoningContent: persistedReasoning,
                contextRefs: userMessage.contextRefs,
                tokenUsage: response?.usage,
                contextTrace: contextTrace,
                createdAt: startedAt
            )
        }

        func startAssistantIfNeeded() async {
            guard !didStartAssistant else {
                return
            }
            didStartAssistant = true
            await onEvent(.assistantStarted(makeAssistantMessage(content: "")))
        }

        func ensureVisibleAssistantContent() async throws -> String {
            guard accumulatedContent.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                return accumulatedContent
            }
            guard replacingMessageIDs == nil else {
                throw AppError.llm(emptyAssistantFallback)
            }
            await startAssistantIfNeeded()
            try LLMProviderSafety.appendAssistantOutput(emptyAssistantFallback, to: &accumulatedContent)
            await onEvent(.assistantDelta(messageID: assistantID, delta: emptyAssistantFallback))
            return accumulatedContent
        }

        await onEvent(.progress(.submittingToModel))
        try Task.checkCancellation()
        let stream = try await llmGateway.stream(request: LLMGatewayRequest(
            modelProfileID: modelProfileID,
            thinkingEnabled: thinkingEnabled,
            thinkingEffort: thinkingEffort,
            context: context,
            tools: tools,
            clientRequestID: "\(userMessage.id)-initial"
        ))
        await onEvent(.progress(.thinking))

        var streamFailure: Error?
        do {
            events: for try await event in stream {
                try Task.checkCancellation()
                switch event {
                case .reasoningDelta(let delta):
                    guard !delta.isEmpty else {
                        continue
                    }
                    await startAssistantIfNeeded()
                    accumulatedReasoning += delta
                    await onEvent(.assistantReasoningDelta(messageID: assistantID, delta: delta))

                case .textDelta(let delta):
                    guard !delta.isEmpty else {
                        continue
                    }
                    await startAssistantIfNeeded()
                    try LLMProviderSafety.appendAssistantOutput(delta, to: &accumulatedContent)
                    await onEvent(.assistantDelta(messageID: assistantID, delta: delta))

                case .completed(let response):
                    latestResponse = response
                    if response.finishReason == "missing_api_configuration" { break events }
                    if accumulatedReasoning.isEmpty, let responseReasoning = response.reasoningContent?.emptyAsNil {
                        await startAssistantIfNeeded()
                        accumulatedReasoning = responseReasoning
                        await onEvent(.assistantReasoningDelta(messageID: assistantID, delta: responseReasoning))
                    }
                    if allowToolCalls && !response.toolCalls.isEmpty {
                        var needsReasoningRoundSeparator = false
                        var needsTextRoundSeparator = false
                        let completion = try await streamWithToolLoop(
                            modelProfileID: modelProfileID,
                            thinkingEnabled: thinkingEnabled,
                            thinkingEffort: thinkingEffort,
                            context: context,
                            toolContext: toolContext,
                            initialResponse: response,
                            requiresCompleteAnswer: replacingMessageIDs != nil,
                            initialVisibleContent: accumulatedContent,
                            tools: tools,
                            clientRequestIDBase: userMessage.id,
                            startAssistantIfNeeded: startAssistantIfNeeded,
                            onNewModelRound: {
                                if !accumulatedReasoning.isEmpty {
                                    needsReasoningRoundSeparator = true
                                }
                                if !accumulatedContent.isEmpty {
                                    needsTextRoundSeparator = true
                                }
                            },
                            onProgress: { progress in
                                await onEvent(.progress(progress))
                            },
                            onToolStep: { step in
                                if step.status != .running { completedSteps.append(step) }
                                await onEvent(.toolStepUpdated(step))
                            },
                            onReasoningDelta: { delta in
                                guard !delta.isEmpty else {
                                    return
                                }
                                await startAssistantIfNeeded()
                                if needsReasoningRoundSeparator {
                                    needsReasoningRoundSeparator = false
                                    if !accumulatedReasoning.isEmpty && !accumulatedReasoning.hasSuffix("\n") && !delta.hasPrefix("\n") {
                                        accumulatedReasoning += "\n\n"
                                        await onEvent(.assistantReasoningDelta(messageID: assistantID, delta: "\n\n"))
                                    }
                                }
                                accumulatedReasoning += delta
                                await onEvent(.assistantReasoningDelta(messageID: assistantID, delta: delta))
                            },
                            onDelta: { delta in
                                if needsTextRoundSeparator {
                                    needsTextRoundSeparator = false
                                    if !accumulatedContent.isEmpty && !accumulatedContent.hasSuffix("\n") && !delta.hasPrefix("\n") {
                                        try LLMProviderSafety.appendAssistantOutput("\n\n", to: &accumulatedContent)
                                        await onEvent(.assistantDelta(messageID: assistantID, delta: "\n\n"))
                                    }
                                }
                                try LLMProviderSafety.appendAssistantOutput(delta, to: &accumulatedContent)
                                await onEvent(.assistantDelta(messageID: assistantID, delta: delta))
                            }
                        )
                        let toolResponse = completion.response
                        contextTrace = mergedTrace(
                            base: contextTrace,
                            toolEntries: completion.traceEntries,
                            toolSteps: completion.toolSteps
                        )
                        latestResponse = toolResponse
                    } else if accumulatedContent.isEmpty, !response.content.isEmpty {
                        await startAssistantIfNeeded()
                        try LLMProviderSafety.appendAssistantOutput(response.content, to: &accumulatedContent)
                        await onEvent(.assistantDelta(messageID: assistantID, delta: response.content))
                    }
                    break events
                }
            }
            // AsyncThrowingStream 在取消时也可能直接结束迭代。
            try Task.checkCancellation()
        } catch {
            streamFailure = error
        }

        if latestResponse?.finishReason == "missing_api_configuration" {
            throw AppError.validation("请先在设置中配置本地 API 与模型。")
        }

        // 生成失败时只保留普通发送的可见片段。写入失败不能再走一次部分回复写入。
        let cancelled = Task.isCancelled || streamFailure is CancellationError
            || (streamFailure as? URLError)?.code == .cancelled
        if replacingMessageIDs != nil, !cancelled, let reason = latestResponse?.finishReason?.lowercased(),
           ["length", "max_tokens", "incomplete", "cancelled", "failed", "error", "content_filter",
            "stream_finished", "safety", "recitation", "forced_final_answer_empty"].contains(reason) {
            throw AppError.llm("模型未返回完整回答，原对话已保留。")
        }
        if cancelled || streamFailure != nil || latestResponse == nil {
            if replacingMessageIDs != nil || accumulatedContent.emptyAsNil == nil {
                if cancelled { return }
                if let streamFailure { throw streamFailure }
                throw AppError.llm("模型连接中断，未返回完整回答，请重试。")
            }
            if contextTrace?.toolSteps.isEmpty != false, !completedSteps.isEmpty {
                contextTrace = mergedTrace(base: contextTrace, toolEntries: [], toolSteps: completedSteps)
            }
            if !cancelled, streamFailure == nil {
                streamFailure = AppError.llm("模型连接中断，已保留部分回答。")
            }
        }

        let finalContent = try await ensureVisibleAssistantContent()
        let assistant = makeAssistantMessage(content: finalContent, response: latestResponse)
        if let replacingMessageIDs {
            try Task.checkCancellation()
            try await chatRepository.replaceTurn(
                expectedSuffix: replacingMessageIDs, user: userMessage, assistant: assistant
            )
        } else {
            try await chatRepository.appendMessage(assistant)
        }
        await onEvent(.assistantCompleted(assistant))
        if !cancelled, let streamFailure { throw streamFailure }
        if !cancelled, context.allowsMemoryUpdate, userMessage.projectTurn?.scope != .selectionsOnly {
            scheduleChatMemoryUpdate(
                session: configuredSession,
                messages: currentMessages + [userMessage, assistant]
            )
        }
    }

    private func streamWithToolLoop(
        modelProfileID: String?,
        thinkingEnabled: Bool,
        thinkingEffort: LLMThinkingEffort,
        context: LLMContext,
        toolContext: LLMToolExecutionContext,
        initialResponse: LLMResponse,
        requiresCompleteAnswer: Bool,
        initialVisibleContent: String,
        tools: [LLMTool],
        clientRequestIDBase: String,
        startAssistantIfNeeded: () async -> Void,
        onNewModelRound: () -> Void,
        onProgress: (SendChatMessageProgress) async -> Void,
        onToolStep: (AgentToolStep) async -> Void,
        onReasoningDelta: (String) async -> Void,
        onDelta: (String) async throws -> Void
    ) async throws -> ToolLoopCompletion {
        var messages = context.messages
        var latestResponse = initialResponse
        var pendingResponse: LLMResponse? = initialResponse
        var visibleContent = initialVisibleContent
        var remainingToolTokens = context.composition?.budget.tokenLimit(for: .toolResult) ?? ToolLoop.defaultFallbackToolTokens
        var toolTraceEntries: [ContextCompositionEntry] = []
        var toolSteps: [AgentToolStep] = []

        func emit(_ delta: String) async throws {
            guard !delta.isEmpty else {
                return
            }
            await startAssistantIfNeeded()
            try LLMProviderSafety.appendAssistantOutput(delta, to: &visibleContent)
            try await onDelta(delta)
        }

        for roundIndex in 0..<maxToolRounds {
            try Task.checkCancellation()
            let response: LLMResponse
            if let pendingResponse {
                response = pendingResponse
                if visibleContent.isEmpty, !response.content.isEmpty {
                    try await emit(response.content)
                }
            } else {
                onNewModelRound()
                await onProgress(.submittingToModel)
                try Task.checkCancellation()
                let stream = try await llmGateway.stream(request: LLMGatewayRequest(
                    modelProfileID: modelProfileID,
                    thinkingEnabled: thinkingEnabled,
                    thinkingEffort: thinkingEffort,
                    context: LLMContext(messages: messages, contextRefs: context.contextRefs),
                    tools: tools,
                    clientRequestID: "\(clientRequestIDBase)-tool-\(roundIndex)"
                ))
                await onProgress(.thinking)
                var roundContent = ""
                var roundReceivedReasoning = false
                var completedResponse: LLMResponse?
                for try await event in stream {
                    try Task.checkCancellation()
                    switch event {
                    case .reasoningDelta(let delta):
                        if !delta.isEmpty {
                            roundReceivedReasoning = true
                            await onReasoningDelta(delta)
                        }
                    case .textDelta(let delta):
                        try LLMProviderSafety.appendAssistantOutput(delta, to: &roundContent)
                        try await emit(delta)
                    case .completed(let completed):
                        completedResponse = completed
                    }
                }
                try Task.checkCancellation()
                guard let completedResponse else {
                    guard !requiresCompleteAnswer, !roundContent.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                        throw AppError.llm("模型连接中断，未返回有效内容，请重试。")
                    }
                    let response = LLMResponse(content: roundContent, finishReason: "stream_finished")
                    return ToolLoopCompletion(
                        response: responseWithContent(response, visibleContent),
                        traceEntries: toolTraceEntries,
                        toolSteps: toolSteps
                    )
                }
                if !roundReceivedReasoning, let completedReasoning = completedResponse.reasoningContent?.emptyAsNil {
                    await onReasoningDelta(completedReasoning)
                }

                let content = completedResponse.content.isEmpty ? roundContent : completedResponse.content
                if requiresCompleteAnswer, completedResponse.toolCalls.isEmpty, content.emptyAsNil == nil {
                    throw AppError.llm("模型未返回回答，原对话已保留。")
                }
                response = responseWithContent(completedResponse, content)
                if roundContent.isEmpty, !content.isEmpty {
                    try await emit(content)
                }
            }
            pendingResponse = nil
            latestResponse = response

            guard !response.toolCalls.isEmpty else {
                return ToolLoopCompletion(
                    response: responseWithContent(response, visibleContent.isEmpty ? response.content : visibleContent),
                    traceEntries: toolTraceEntries,
                    toolSteps: toolSteps
                )
            }

            await onProgress(.readingContext)
            let round = try await executeToolRound(
                response: response,
                allowedTools: tools,
                messages: messages,
                toolContext: toolContext,
                remainingToolTokens: remainingToolTokens,
                firstEvidenceNumber: (context.composition?.entries.compactMap { $0.evidence?.number }.max() ?? 0) + toolTraceEntries.count + 1,
                onToolStep: onToolStep
            )
            messages = round.messages
            toolTraceEntries.append(contentsOf: round.traceEntries)
            toolSteps.append(contentsOf: round.toolSteps)
            remainingToolTokens = round.remainingToolTokens
            await onProgress(.organizingAnswer)
        }

        onNewModelRound()
        await onProgress(.submittingToModel)
        try Task.checkCancellation()
        let stream = try await llmGateway.stream(request: LLMGatewayRequest(
            modelProfileID: modelProfileID,
            thinkingEnabled: thinkingEnabled,
            thinkingEffort: thinkingEffort,
            context: LLMContext(
                messages: forcedFinalAnswerMessages(from: messages),
                contextRefs: context.contextRefs
            ),
            tools: [],
            clientRequestID: "\(clientRequestIDBase)-final"
        ))
        await onProgress(.thinking)
        var finalContent = ""
        var finalReceivedReasoning = false
        var finalResponse: LLMResponse?
        for try await event in stream {
            try Task.checkCancellation()
            switch event {
            case .reasoningDelta(let delta):
                if !delta.isEmpty {
                    finalReceivedReasoning = true
                    await onReasoningDelta(delta)
                }
            case .textDelta(let delta):
                try LLMProviderSafety.appendAssistantOutput(delta, to: &finalContent)
                try await emit(delta)
            case .completed(let completed):
                finalResponse = completed
            }
        }

        try Task.checkCancellation()
        if let finalResponse {
            if !finalReceivedReasoning, let completedReasoning = finalResponse.reasoningContent?.emptyAsNil {
                await onReasoningDelta(completedReasoning)
            }
            let responseContent = finalResponse.content.isEmpty ? finalContent : finalResponse.content
            if finalContent.isEmpty, !responseContent.isEmpty {
                try await emit(responseContent)
            }
            if !responseContent.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return ToolLoopCompletion(
                    response: responseWithContent(
                        finalResponse,
                        visibleContent.isEmpty ? responseContent : visibleContent
                    ),
                    traceEntries: toolTraceEntries,
                    toolSteps: toolSteps
                )
            }
        } else if finalContent.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  visibleContent.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            throw AppError.llm("模型连接中断，未返回有效内容，请重试。")
        }

        if requiresCompleteAnswer {
            throw AppError.llm("模型未返回完整回答，原对话已保留。")
        }
        if visibleContent.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            try await emit(ToolLoop.emptyForcedFinalAnswerFallback)
        }
        let response = LLMResponse(
            content: visibleContent,
            finishReason: "forced_final_answer_empty",
            usage: finalResponse?.usage ?? latestResponse.usage,
            providerMessageID: finalResponse?.providerMessageID ?? latestResponse.providerMessageID,
            rawModel: finalResponse?.rawModel ?? latestResponse.rawModel,
            reasoningContent: finalResponse?.reasoningContent ?? latestResponse.reasoningContent,
            providerPayloads: finalResponse?.providerPayloads ?? latestResponse.providerPayloads
        )
        return ToolLoopCompletion(response: response, traceEntries: toolTraceEntries, toolSteps: toolSteps)
    }

    private func completeWithToolLoop(
        modelProfileID: String?,
        thinkingEnabled: Bool,
        thinkingEffort: LLMThinkingEffort,
        context: LLMContext,
        toolContext: LLMToolExecutionContext,
        initialResponse: LLMResponse? = nil,
        clientRequestIDBase: String? = nil,
        userText: String,
        allowToolCalls: Bool
    ) async throws -> ToolLoopCompletion {
        guard allowToolCalls, let toolExecutor else {
            let response = try await llmGateway.complete(request: LLMGatewayRequest(
                modelProfileID: modelProfileID,
                thinkingEnabled: thinkingEnabled,
                thinkingEffort: thinkingEffort,
                context: context,
                clientRequestID: clientRequestIDBase.map { "\($0)-complete" }
            ))
            return ToolLoopCompletion(response: response, traceEntries: [], toolSteps: [])
        }
        let available = await toolExecutor.getTools(for: toolContext)
        let executorTools = try ChatMention.tools(for: userText, available: available)
        guard !executorTools.isEmpty else {
            let response = try await llmGateway.complete(request: LLMGatewayRequest(
                modelProfileID: modelProfileID,
                thinkingEnabled: thinkingEnabled,
                thinkingEffort: thinkingEffort,
                context: context,
                clientRequestID: clientRequestIDBase.map { "\($0)-complete" }
            ))
            return ToolLoopCompletion(response: response, traceEntries: [], toolSteps: [])
        }

        var messages = context.messages
        var latestResponse: LLMResponse?
        var pendingInitialResponse = initialResponse
        var remainingToolTokens = context.composition?.budget.tokenLimit(for: .toolResult) ?? ToolLoop.defaultFallbackToolTokens
        var toolTraceEntries: [ContextCompositionEntry] = []
        var toolSteps: [AgentToolStep] = []
        for roundIndex in 0..<maxToolRounds {
            try Task.checkCancellation()
            let response: LLMResponse
            if let pendingInitialResponse {
                response = pendingInitialResponse
            } else {
                response = try await llmGateway.complete(request: LLMGatewayRequest(
                    modelProfileID: modelProfileID,
                    thinkingEnabled: thinkingEnabled,
                    thinkingEffort: thinkingEffort,
                    context: LLMContext(messages: messages, contextRefs: context.contextRefs),
                    tools: executorTools,
                    clientRequestID: clientRequestIDBase.map { "\($0)-tool-\(roundIndex)" }
                ))
            }
            pendingInitialResponse = nil
            latestResponse = response
            guard !response.toolCalls.isEmpty else {
                return ToolLoopCompletion(response: response, traceEntries: toolTraceEntries, toolSteps: toolSteps)
            }

            let round = try await executeToolRound(
                response: response,
                allowedTools: executorTools,
                messages: messages,
                toolContext: toolContext,
                remainingToolTokens: remainingToolTokens,
                firstEvidenceNumber: (context.composition?.entries.compactMap { $0.evidence?.number }.max() ?? 0) + toolTraceEntries.count + 1,
                onToolStep: { _ in }
            )
            messages = round.messages
            toolTraceEntries.append(contentsOf: round.traceEntries)
            toolSteps.append(contentsOf: round.toolSteps)
            remainingToolTokens = round.remainingToolTokens
        }

        let finalResponse = try await llmGateway.complete(request: LLMGatewayRequest(
            modelProfileID: modelProfileID,
            thinkingEnabled: thinkingEnabled,
            thinkingEffort: thinkingEffort,
            context: LLMContext(
                messages: forcedFinalAnswerMessages(from: messages),
                contextRefs: context.contextRefs
            ),
            tools: [],
            clientRequestID: clientRequestIDBase.map { "\($0)-final" }
        ))
        let content = finalResponse.content.emptyAsNil ??
            latestResponse?.content.emptyAsNil ??
            ToolLoop.emptyForcedFinalAnswerFallback
        return ToolLoopCompletion(
            response: responseWithContent(finalResponse, content),
            traceEntries: toolTraceEntries,
            toolSteps: toolSteps
        )
    }

    private func forcedFinalAnswerMessages(from messages: [LLMMessage]) -> [LLMMessage] {
        messages + [
            LLMMessage(
                role: .user,
                content: ToolLoop.forcedFinalAnswerPrompt
            )
        ]
    }

    private func executeToolRound(
        response: LLMResponse,
        allowedTools: [LLMTool],
        messages: [LLMMessage],
        toolContext: LLMToolExecutionContext,
        remainingToolTokens: Int,
        firstEvidenceNumber: Int,
        onToolStep: (AgentToolStep) async -> Void
    ) async throws -> ToolRoundResult {
        guard let toolExecutor else {
            return ToolRoundResult(messages: messages, traceEntries: [], toolSteps: [], remainingToolTokens: remainingToolTokens)
        }

        var messages = messages
        var remainingToolTokens = remainingToolTokens
        var toolTraceEntries: [ContextCompositionEntry] = []
        var toolSteps: [AgentToolStep] = []
        messages.append(LLMMessage(
            role: .assistant,
            content: response.content,
            toolCalls: response.toolCalls,
            reasoningContent: response.reasoningContent,
            providerPayloads: response.providerPayloads
        ))

        for (index, toolCall) in response.toolCalls.enumerated() {
            try Task.checkCancellation()
            let argsSummary = AgentToolStep.summarizeArguments(toolCall.arguments)
            let isExternal = !AgentToolStep.isBuiltInToolName(toolCall.name)
            let runningStep = AgentToolStep(
                id: toolCall.id,
                toolCallID: toolCall.id,
                toolName: toolCall.name,
                argumentsSummary: argsSummary,
                status: .running,
                isExternalMCP: isExternal
            )
            await onToolStep(runningStep)
            try Task.checkCancellation()

            let startedAt = Date()
            let result: LLMToolResult
            if !allowedTools.contains(where: { $0.name == toolCall.name }) {
                result = LLMToolResult(
                    toolCallID: toolCall.id,
                    toolName: toolCall.name,
                    content: encodeToolError(tool: toolCall.name, error: "本轮未启用该工具。"),
                    isError: true
                )
            } else if index >= ToolLoop.maxToolCallsPerRound {
                result = LLMToolResult(
                    toolCallID: toolCall.id,
                    toolName: toolCall.name,
                    content: encodeToolError(tool: toolCall.name, error: "Too many tool calls in one round."),
                    isError: true
                )
            } else {
                do {
                    result = try await toolExecutor.execute(call: toolCall, context: toolContext)
                } catch is CancellationError {
                    throw CancellationError()
                } catch {
                    let sanitized = LLMProviderSafety.sanitizedProviderMessage(error.localizedDescription)
                    result = LLMToolResult(
                        toolCallID: toolCall.id,
                        toolName: toolCall.name,
                        content: encodeToolError(tool: toolCall.name, error: sanitized),
                        isError: true
                    )
                }
            }
            let elapsedMs = max(0, Int((Date().timeIntervalSince(startedAt) * 1_000).rounded()))
            let number = firstEvidenceNumber + toolTraceEntries.count
            let labeled = toolContext.session.sessionScope == .project
                ? labelSourceResult(result, startingAt: number) : result
            let budgeted = budgetedToolResult(labeled, remainingToolTokens: remainingToolTokens)
            remainingToolTokens = max(0, remainingToolTokens - budgeted.usedTokens)

            let finishedStep = makeFinishedToolStep(
                toolCall: toolCall,
                argsSummary: argsSummary,
                isExternal: isExternal,
                result: budgeted.result,
                durationMs: elapsedMs
            )
            toolSteps.append(finishedStep)
            await onToolStep(finishedStep)

            toolTraceEntries.append(contentsOf: traceEntries(
                for: budgeted.result,
                rawResult: labeled,
                originalTokens: budgeted.originalTokens,
                usedTokens: budgeted.usedTokens
            ))
            messages.append(LLMMessage(
                role: .tool,
                content: budgeted.result.content,
                toolCallID: budgeted.result.toolCallID,
                toolName: budgeted.result.toolName,
                toolResultIsError: budgeted.result.isError
            ))
        }

        return ToolRoundResult(
            messages: messages,
            traceEntries: toolTraceEntries,
            toolSteps: toolSteps,
            remainingToolTokens: remainingToolTokens
        )
    }

    private func encodeToolError(tool: String, error: String) -> String {
        let payload: [String: LLMJSONValue] = [
            "schemaVersion": .string("paper-reader.tool.v1"),
            "tool": .string(tool),
            "error": .string(error)
        ]
        return LLMJSONValue.object(payload).jsonString
    }

    private func makeFinishedToolStep(
        toolCall: LLMToolCall,
        argsSummary: String,
        isExternal: Bool,
        result: LLMToolResult,
        durationMs: Int
    ) -> AgentToolStep {
        let extractedError = extractErrorString(from: result.content)
        let isFailure = result.isError || extractedError != nil
        let preview = isFailure ? nil : makeResultPreview(toolName: toolCall.name, rawContent: result.content)
        return AgentToolStep(
            id: toolCall.id,
            toolCallID: toolCall.id,
            toolName: toolCall.name,
            argumentsSummary: argsSummary,
            status: isFailure ? .failed : .succeeded,
            resultPreview: preview,
            errorMessage: isFailure ? (extractedError ?? String(result.content.prefix(240))) : nil,
            durationMilliseconds: durationMs,
            isExternalMCP: isExternal
        )
    }

    private func extractErrorString(from content: String) -> String? {
        guard let data = content.data(using: .utf8),
              let json = try? JSONDecoder().decode(LLMJSONValue.self, from: data),
              let obj = json.objectValue,
              let err = obj["error"]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines),
              !err.isEmpty else {
            return nil
        }
        return err
    }

    private func makeResultPreview(toolName: String, rawContent: String) -> String? {
        guard let data = rawContent.data(using: .utf8),
              let json = try? JSONDecoder().decode(LLMJSONValue.self, from: data),
              let obj = json.objectValue else {
            let trimmed = rawContent.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? nil : String(trimmed.prefix(160))
        }
        switch toolName {
        case "search_paper_text":
            let count = obj["results"]?.arrayValue?.count ?? 0
            return "命中 \(count) 个片段"
        case "read_paper_pages":
            let start = obj["startPage"]?.intValue ?? 1
            let end = obj["endPage"]?.intValue ?? start
            return start == end ? "已读取第 \(start) 页" : "已读取第 \(start)-\(end) 页"
        case "get_paper_outline":
            let secCount = obj["sections"]?.arrayValue?.count ?? 0
            return "获取 \(secCount) 个章节条目"
        case "get_paper_notes_and_annotations":
            let annCount = obj["annotations"]?.arrayValue?.count ?? 0
            let noteCount = obj["notes"]?.arrayValue?.count ?? 0
            return "读取 \(annCount) 条标注、\(noteCount) 篇笔记"
        case "search_library_papers":
            let paperCount = obj["papers"]?.arrayValue?.count ?? 0
            return "找到 \(paperCount) 篇相关论文"
        case "get_project_outline":
            let paperCount = obj["papers"]?.arrayValue?.count ?? 0
            return "读取项目下 \(paperCount) 篇论文"
        case "analyze_current_visual":
            if let text = obj["result"]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty {
                return String(text.prefix(160))
            }
            return "视觉分析完成"
        default:
            let trimmed = rawContent.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? "执行成功" : String(trimmed.prefix(160))
        }
    }

    private func responseWithContent(_ response: LLMResponse, _ content: String) -> LLMResponse {
        LLMResponse(
            content: content,
            finishReason: response.finishReason,
            usage: response.usage,
            providerMessageID: response.providerMessageID,
            rawModel: response.rawModel,
            toolCalls: response.toolCalls,
            reasoningContent: response.reasoningContent,
            providerPayloads: response.providerPayloads
        )
    }

    /// 只给内置检索、精读工具的真实返回值编号。先注入再裁剪，避免为未提供给模型的结果生成可点击引用。
    private func labelSourceResult(_ result: LLMToolResult, startingAt number: Int) -> LLMToolResult {
        guard !result.isError, ["read_paper_pages", "search_paper_text"].contains(result.toolName),
              var object = try? JSONSerialization.jsonObject(with: Data(result.content.utf8)) as? [String: Any],
              object["tool"] as? String == result.toolName else { return result }
        if var hits = object["results"] as? [[String: Any]] {
            for index in hits.indices { hits[index]["citation"] = "【S\(number + index)】" }
            object["results"] = hits
        } else if let text = object["text"] as? String, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            object["citation"] = "【S\(number)】"
        }
        guard let data = try? JSONSerialization.data(withJSONObject: object, options: .sortedKeys),
              let content = String(data: data, encoding: .utf8) else { return result }
        return LLMToolResult(toolCallID: result.toolCallID, toolName: result.toolName, content: content)
    }

    private func budgetedToolResult(
        _ result: LLMToolResult,
        remainingToolTokens: Int
    ) -> (result: LLMToolResult, originalTokens: Int, usedTokens: Int) {
        let originalTokens = ContextBudget.estimatedTokens(for: result.content)
        guard originalTokens <= remainingToolTokens else {
            if remainingToolTokens >= ToolLoop.minimumTruncatedTokens,
               let truncated = trimmedToolContent(result, tokenLimit: remainingToolTokens) {
                return (
                    LLMToolResult(
                        toolCallID: result.toolCallID,
                        toolName: result.toolName,
                        content: truncated,
                        isError: result.isError
                    ),
                    originalTokens,
                    ContextBudget.estimatedTokens(for: truncated)
                )
            }
            let denied = #"{"schemaVersion":"paper-reader.tool.v1","error":"Tool result budget exhausted."}"#
            return (
                LLMToolResult(
                    toolCallID: result.toolCallID,
                    toolName: result.toolName,
                    content: denied,
                    isError: true
                ),
                originalTokens,
                0
            )
        }
        return (result, originalTokens, originalTokens)
    }

    /// 保持可引用的工具结果为合法 JSON。连元数据也放不下时，整条走预算耗尽分支。
    private func trimmedToolContent(_ result: LLMToolResult, tokenLimit: Int) -> String? {
        if !result.isError, result.toolName == "search_paper_text" {
            return structurallyTruncatedSearchPayload(from: result.content, tokenLimit: tokenLimit)
        }
        guard !result.isError, result.toolName == "read_paper_pages",
              var object = try? JSONSerialization.jsonObject(with: Data(result.content.utf8)) as? [String: Any],
              let text = object["text"] as? String else {
            return truncatedText(result.content, tokenLimit: tokenLimit)
        }
        object["truncated"] = true
        var best: String?
        var lower = 1
        var upper = min(text.count, tokenLimit * 4)
        while lower <= upper {
            let midpoint = (lower + upper) / 2
            object["text"] = String(text.prefix(midpoint))
            guard let data = try? JSONSerialization.data(withJSONObject: object, options: .sortedKeys) else { break }
            let json = String(decoding: data, as: UTF8.self)
            if ContextBudget.estimatedTokens(for: json) <= tokenLimit {
                best = json
                lower = midpoint + 1
            } else {
                upper = midpoint - 1
            }
        }
        return best
    }

    private func structurallyTruncatedSearchPayload(from rawJSON: String, tokenLimit: Int) -> String? {
        guard let payload = try? JSONDecoder().decode(ToolSearchTracePayload.self, from: Data(rawJSON.utf8)),
              payload.tool == "search_paper_text",
              !payload.results.isEmpty else {
            return nil
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]

        func encodedJSON(results: [ToolSearchTraceResult]) -> String? {
            var copy = payload
            copy.truncated = true
            copy.results = results
            guard let data = try? encoder.encode(copy) else {
                return nil
            }
            return String(data: data, encoding: .utf8)
        }

        var kept: [ToolSearchTraceResult] = []
        var bestEncoded: String?
        for item in payload.results {
            let candidate = kept + [item]
            if let encoded = encodedJSON(results: candidate),
               ContextBudget.estimatedTokens(for: encoded) <= tokenLimit {
                kept = candidate
                bestEncoded = encoded
            } else if kept.isEmpty {
                var trimmedItem = item
                let emptyShellTokens = encodedJSON(results: []).map(ContextBudget.estimatedTokens(for:)) ?? 0
                var itemShell = item
                itemShell.text = ""
                let overheadTokens = encodedJSON(results: [itemShell]).map(ContextBudget.estimatedTokens(for:)) ?? emptyShellTokens
                let textBudget = tokenLimit - overheadTokens - 8
                if textBudget >= 8 {
                    trimmedItem.text = ContextBudget.truncatedText(item.text, tokenLimit: textBudget, suffix: "...[因预算截断]")
                    if let encoded = encodedJSON(results: [trimmedItem]),
                       ContextBudget.estimatedTokens(for: encoded) <= tokenLimit {
                        bestEncoded = encoded
                    }
                }
                break
            } else {
                break
            }
        }
        return bestEncoded
    }

    private func traceEntries(
        for result: LLMToolResult,
        rawResult: LLMToolResult,
        originalTokens: Int,
        usedTokens: Int
    ) -> [ContextCompositionEntry] {
        let decodedBudgeted = try? JSONDecoder().decode(ToolSearchTracePayload.self, from: Data(result.content.utf8))
        let decodedRaw = try? JSONDecoder().decode(ToolSearchTracePayload.self, from: Data(rawResult.content.utf8))
        if let rawPayload = decodedRaw, rawPayload.tool == "search_paper_text" {
            let keptByRank: [Int: ToolSearchTraceResult] = {
                guard let budgetedPayload = decodedBudgeted, budgetedPayload.tool == "search_paper_text" else {
                    return [:]
                }
                return Dictionary(uniqueKeysWithValues: budgetedPayload.results.map { ($0.rank, $0) })
            }()
            var remaining = usedTokens
            return rawPayload.results.map { item in
                let itemOriginalTokens = ContextBudget.estimatedTokens(for: item.text)
                let itemUsedTokens: Int
                let decision: ContextSourceDecision
                if !keptByRank.isEmpty {
                    if let kept = keptByRank[item.rank] {
                        itemUsedTokens = min(itemOriginalTokens, ContextBudget.estimatedTokens(for: kept.text))
                        decision = kept.text.count < item.text.count ? .truncated : .included
                    } else {
                        itemUsedTokens = 0
                        decision = .dropped
                    }
                } else {
                    itemUsedTokens = min(itemOriginalTokens, remaining)
                    remaining = max(0, remaining - itemUsedTokens)
                    if itemUsedTokens <= 0 {
                        decision = .dropped
                    } else if itemUsedTokens < itemOriginalTokens {
                        decision = .truncated
                    } else {
                        decision = .included
                    }
                }
                let hasPages = item.sourceKind == nil || item.sourceKind == PaperTextSourceKind.paperPDF.rawValue
                    || item.sourceKind == PaperTextSourceKind.supplementaryPDF.rawValue
                return ContextCompositionEntry(
                    sourceID: "tool:\(result.toolCallID):\(item.rank)",
                    sourceType: .toolResult,
                    title: "工具检索：\(item.title)，片段 \(item.chunkIndex + 1)",
                    paperID: item.paperID,
                    attachmentID: item.attachmentID,
                    paperTitle: item.title,
                    pageStart: hasPages ? item.pageStart : nil,
                    pageEnd: hasPages ? item.pageEnd : nil,
                    score: item.score,
                    decision: decision,
                    reason: "returned by \(result.toolName) within global tool budget",
                    originalTokens: itemOriginalTokens,
                    usedTokens: itemUsedTokens,
                    evidence: keptByRank[item.rank].flatMap { ChatEvidence(marker: $0.citation, excerpt: $0.text.commonPrefix(with: item.text)) }
                )
            }
        }

        if let readPayload = try? JSONDecoder().decode(ReadPagesTracePayload.self, from: Data(rawResult.content.utf8)),
           readPayload.tool == "read_paper_pages" {
            let sent = try? JSONDecoder().decode(ReadPagesTracePayload.self, from: Data(result.content.utf8))
            let decision: ContextSourceDecision = result.isError || sent == nil || usedTokens == 0
                ? .dropped : (usedTokens < originalTokens ? .truncated : .included)
            let pageText = readPayload.startPage == readPayload.endPage
                ? "第 \(readPayload.startPage) 页"
                : "第 \(readPayload.startPage)-\(readPayload.endPage) 页"
            return [
                ContextCompositionEntry(
                    sourceID: "tool:\(result.toolCallID)",
                    sourceType: .toolResult,
                    title: "精读页面：\(readPayload.paperTitle)，\(pageText)",
                    paperID: readPayload.paperID,
                    attachmentID: readPayload.attachmentID,
                    paperTitle: readPayload.paperTitle,
                    pageStart: readPayload.pageStart,
                    pageEnd: readPayload.pageEnd,
                    decision: decision,
                    reason: "returned by \(result.toolName) within global tool budget",
                    originalTokens: originalTokens,
                    usedTokens: usedTokens,
                    evidence: sent.flatMap { ChatEvidence(marker: $0.citation, excerpt: $0.text ?? "") }
                )
            ]
        }

        return [
            ContextCompositionEntry(
                sourceID: "tool:\(result.toolCallID)",
                sourceType: .toolResult,
                title: result.toolName,
                decision: usedTokens > 0 ? .included : .dropped,
                reason: result.isError ? "tool returned an error or was budget-limited" : "tool result within global tool budget",
                originalTokens: originalTokens,
                usedTokens: usedTokens
            )
        ]
    }

    private func mergedTrace(
        base: ChatContextTrace?,
        toolEntries: [ContextCompositionEntry],
        toolSteps: [AgentToolStep] = []
    ) -> ChatContextTrace? {
        guard !toolEntries.isEmpty || !toolSteps.isEmpty else {
            return base
        }
        let toolTraceEntries = toolEntries.map(ChatContextTraceEntry.init(entry:))
        guard let base else {
            let used = toolEntries.reduce(0) { $0 + $1.usedTokens }
            return ChatContextTrace(
                contextWindowTokens: 0,
                inputTokenBudget: 0,
                reservedResponseTokens: 0,
                totalInputTokens: used,
                entries: toolTraceEntries,
                toolSteps: toolSteps
            )
        }
        let used = toolEntries.reduce(0) { $0 + $1.usedTokens }
        return ChatContextTrace(
            contextWindowTokens: base.contextWindowTokens,
            inputTokenBudget: base.inputTokenBudget,
            reservedResponseTokens: base.reservedResponseTokens,
            totalInputTokens: base.totalInputTokens + used,
            entries: base.entries + toolTraceEntries,
            toolSteps: base.toolSteps + toolSteps
        )
    }

    private func truncatedText(_ text: String, tokenLimit: Int) -> String {
        ContextBudget.truncatedText(text, tokenLimit: tokenLimit, suffix: "\n...[因工具结果预算截断]")
    }

    private func scheduleChatMemoryUpdate(session: ChatSession, messages: [ChatMessage]) {
        guard let chatMemoryUpdater else {
            return
        }
        Task.detached(priority: .utility) {
            do {
                try await chatMemoryUpdater.execute(session: session, messages: messages)
            } catch {
                #if DEBUG
                print("[SendChatMessageUseCase] 聊天内存更新失败: \(error)")
                #endif
            }
        }
    }

    private func updateChatMemoryIfNeeded(session: ChatSession, messages: [ChatMessage]) async {
        guard let chatMemoryUpdater else {
            return
        }
        do {
            try await chatMemoryUpdater.execute(session: session, messages: messages)
        } catch {
            // 内存更新失败不应中断对话，但需记录
            #if DEBUG
            print("[SendChatMessageUseCase] 聊天内存更新失败: \(error)")
            #endif
            return
        }
    }
}

private extension String {
    var emptyAsNil: String? {
        let trimmed = trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}

private struct ToolSearchTracePayload: Codable {
    let schemaVersion: String?
    let tool: String
    let query: String?
    let scope: String?
    let requestedPage: Int?
    var truncated: Bool?
    var results: [ToolSearchTraceResult]
}

private struct ToolSearchTraceResult: Codable {
    var citation: String?
    let rank: Int
    let paperID: String
    let attachmentID: String?
    let title: String
    let sourceKind: String?
    let sourceFileName: String?
    let sectionKey: String?
    let sectionTitle: String?
    let chunkIndex: Int
    let pageLabel: String?
    let pageStart: Int
    let pageEnd: Int
    let score: Double
    var text: String
}

private struct ReadPagesTracePayload: Codable {
    let citation: String?
    let text: String?
    let tool: String
    let paperID: String
    let paperTitle: String
    let attachmentID: String?
    let startPage: Int
    let endPage: Int
    let pageStart: Int
    let pageEnd: Int
}
