//
//  SendChatMessageUseCase.swift
//  PaperReaderCore
//
//  作用：执行单轮/多工具轮对话发送与流式接收（含上下文构建、思考过程流式推送与持久化、消息记录与对话记忆更新）。
//  运行：由阅读页及项目页聊天编排调用。
//  输入：ChatSession、当前消息列表、用户消息、页码、模型配置与开关选项。
//  输出：流式 SendChatMessageStreamEvent 或完整回复 ChatMessage。
//  注意事项：同时累积并持久化模型的 reasoningContent；支持工具调用循环与取消恢复。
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
    case progress(SendChatMessageProgress)
    case contextPrepared(ChatContextTrace)
    case assistantStarted(ChatMessage)
    case assistantReasoningDelta(messageID: String, delta: String)
    case assistantDelta(messageID: String, delta: String)
    case assistantCompleted(ChatMessage)
}

public struct SendChatMessageUseCase: Sendable {
    private enum ToolLoop {
        static let maxRounds = 4
        static let maxToolCallsPerRound = 4
        static let minimumTruncatedTokens = 48
        static let forcedFinalAnswerPrompt = """
        本地检索工具调用轮次已用完。请不要继续调用任何工具；请只依据上方已有论文/项目上下文和工具结果，直接回答用户的问题。如果证据仍然不足，请明确说明缺少哪些信息，不要编造。
        """
        static let emptyForcedFinalAnswerFallback = "已停止继续检索，但模型没有基于现有上下文生成回答。请换个问法或缩小问题范围。"
    }

    private struct ToolLoopCompletion: Sendable {
        let response: LLMResponse
        let traceEntries: [ContextCompositionEntry]
    }

    private struct ToolRoundResult: Sendable {
        let messages: [LLMMessage]
        let traceEntries: [ContextCompositionEntry]
        let remainingToolTokens: Int
    }

    private let chatRepository: ChatRepository
    private let contextBuilder: ContextBuilder
    private let llmGateway: LLMGateway
    private let toolExecutor: LLMToolExecutor?
    private let chatMemoryUpdater: ChatMemoryUpdating?

    public init(
        chatRepository: ChatRepository,
        contextBuilder: ContextBuilder,
        llmGateway: LLMGateway,
        toolExecutor: LLMToolExecutor? = nil,
        chatMemoryUpdater: ChatMemoryUpdating? = nil
    ) {
        self.chatRepository = chatRepository
        self.contextBuilder = contextBuilder
        self.llmGateway = llmGateway
        self.toolExecutor = toolExecutor
        self.chatMemoryUpdater = chatMemoryUpdater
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
        try await chatRepository.appendMessage(userMessage)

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
                userAttachments: userMessage.attachments
            ),
            clientRequestIDBase: userMessage.id,
            allowToolCalls: allowToolCalls
        )
        let response = completion.response
        contextTrace = mergedTrace(base: contextTrace, toolEntries: completion.traceEntries)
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
        await updateChatMemoryIfNeeded(
            session: configuredSession,
            messages: currentMessages + [userMessage, assistantMessage]
        )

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
        onEvent: @Sendable @escaping (SendChatMessageStreamEvent) async -> Void
    ) async throws {
        try Task.checkCancellation()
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
        try await chatRepository.appendMessage(userMessage)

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
            automaticContextEnabled: includeAutomaticContext
        ))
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
            await startAssistantIfNeeded()
            try LLMProviderSafety.appendAssistantOutput(emptyAssistantFallback, to: &accumulatedContent)
            await onEvent(.assistantDelta(messageID: assistantID, delta: emptyAssistantFallback))
            return accumulatedContent
        }

        let toolContext = LLMToolExecutionContext(
            session: configuredSession,
            currentPage: currentPage,
            currentAttachmentID: currentAttachmentID,
            projectID: projectID ?? configuredSession.projectID,
            contextRefs: userMessage.contextRefs,
            userAttachments: userMessage.attachments
        )
        let tools = allowToolCalls ? (await toolExecutor?.getTools() ?? [] ) : []

        await onEvent(.progress(.submittingToModel))
        let stream = try await llmGateway.stream(request: LLMGatewayRequest(
            modelProfileID: modelProfileID,
            thinkingEnabled: thinkingEnabled,
            thinkingEffort: thinkingEffort,
            context: context,
            tools: tools,
            clientRequestID: "\(userMessage.id)-initial"
        ))
        await onEvent(.progress(.thinking))

        do {
            for try await event in stream {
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
                        contextTrace = mergedTrace(base: contextTrace, toolEntries: completion.traceEntries)
                        let persistedResponse: LLMResponse
                        if toolResponse.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            let fallbackContent = try await ensureVisibleAssistantContent()
                            persistedResponse = responseWithContent(toolResponse, fallbackContent)
                        } else {
                            persistedResponse = toolResponse
                        }
                        latestResponse = persistedResponse
                        let finalContent = try await ensureVisibleAssistantContent()
                        let assistantMessage = makeAssistantMessage(content: finalContent, response: persistedResponse)
                        try await chatRepository.appendMessage(assistantMessage)
                        await onEvent(.assistantCompleted(assistantMessage))
                        scheduleChatMemoryUpdate(
                            session: configuredSession,
                            messages: currentMessages + [userMessage, assistantMessage]
                        )
                        return
                    }
                    if accumulatedContent.isEmpty, !response.content.isEmpty {
                        await startAssistantIfNeeded()
                        accumulatedContent = response.content
                        await onEvent(.assistantDelta(messageID: assistantID, delta: response.content))
                    }
                    let finalContent = accumulatedContent.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                        ? try await ensureVisibleAssistantContent()
                        : accumulatedContent
                    let assistantMessage = makeAssistantMessage(content: finalContent, response: response)
                    try await chatRepository.appendMessage(assistantMessage)
                    await onEvent(.assistantCompleted(assistantMessage))
                    scheduleChatMemoryUpdate(
                        session: configuredSession,
                        messages: currentMessages + [userMessage, assistantMessage]
                    )
                    return
                }
            }
        } catch is CancellationError {
            if didStartAssistant && !accumulatedContent.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                let partialResponse = LLMResponse(
                    content: accumulatedContent,
                    finishReason: "cancelled",
                    usage: latestResponse?.usage,
                    providerMessageID: latestResponse?.providerMessageID,
                    rawModel: latestResponse?.rawModel
                )
                let assistantMessage = makeAssistantMessage(content: accumulatedContent, response: partialResponse)
                try await chatRepository.appendMessage(assistantMessage)
                await onEvent(.assistantCompleted(assistantMessage))
                scheduleChatMemoryUpdate(
                    session: configuredSession,
                    messages: currentMessages + [userMessage, assistantMessage]
                )
            }
            return
        } catch {
            if didStartAssistant && !accumulatedContent.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                let partialResponse = LLMResponse(
                    content: accumulatedContent,
                    finishReason: "stream_error",
                    usage: latestResponse?.usage,
                    providerMessageID: latestResponse?.providerMessageID,
                    rawModel: latestResponse?.rawModel
                )
                let assistantMessage = makeAssistantMessage(content: accumulatedContent, response: partialResponse)
                try? await chatRepository.appendMessage(assistantMessage)
                await onEvent(.assistantCompleted(assistantMessage))
            }
            throw error
        }

        if didStartAssistant && !accumulatedContent.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let response = LLMResponse(content: accumulatedContent, finishReason: "stream_finished")
            let assistantMessage = makeAssistantMessage(content: accumulatedContent, response: response)
            try await chatRepository.appendMessage(assistantMessage)
            await onEvent(.assistantCompleted(assistantMessage))
            scheduleChatMemoryUpdate(
                session: configuredSession,
                messages: currentMessages + [userMessage, assistantMessage]
            )
            return
        }

        throw AppError.llm("模型连接中断，未返回有效内容，请重试。")
    }

    private func streamWithToolLoop(
        modelProfileID: String?,
        thinkingEnabled: Bool,
        thinkingEffort: LLMThinkingEffort,
        context: LLMContext,
        toolContext: LLMToolExecutionContext,
        initialResponse: LLMResponse,
        initialVisibleContent: String,
        tools: [LLMTool],
        clientRequestIDBase: String,
        startAssistantIfNeeded: () async -> Void,
        onNewModelRound: () -> Void,
        onProgress: (SendChatMessageProgress) async -> Void,
        onReasoningDelta: (String) async -> Void,
        onDelta: (String) async throws -> Void
    ) async throws -> ToolLoopCompletion {
        var messages = context.messages
        var latestResponse = initialResponse
        var pendingResponse: LLMResponse? = initialResponse
        var visibleContent = initialVisibleContent
        var remainingToolTokens = context.composition?.budget.tokenLimit(for: .toolResult) ?? 1_024
        var toolTraceEntries: [ContextCompositionEntry] = []

        func emit(_ delta: String) async throws {
            guard !delta.isEmpty else {
                return
            }
            await startAssistantIfNeeded()
            try LLMProviderSafety.appendAssistantOutput(delta, to: &visibleContent)
            try await onDelta(delta)
        }

        for roundIndex in 0..<ToolLoop.maxRounds {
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
                guard let completedResponse else {
                    guard !roundContent.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                        throw AppError.llm("模型连接中断，未返回有效内容，请重试。")
                    }
                    let response = LLMResponse(content: roundContent, finishReason: "stream_finished")
                    return ToolLoopCompletion(
                        response: responseWithContent(response, visibleContent),
                        traceEntries: toolTraceEntries
                    )
                }
                if !roundReceivedReasoning, let completedReasoning = completedResponse.reasoningContent?.emptyAsNil {
                    await onReasoningDelta(completedReasoning)
                }

                let content = completedResponse.content.isEmpty ? roundContent : completedResponse.content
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
                    traceEntries: toolTraceEntries
                )
            }

            await onProgress(.readingContext)
            let round = try await executeToolRound(
                response: response,
                messages: messages,
                toolContext: toolContext,
                remainingToolTokens: remainingToolTokens
            )
            messages = round.messages
            toolTraceEntries.append(contentsOf: round.traceEntries)
            remainingToolTokens = round.remainingToolTokens
            await onProgress(.organizingAnswer)
        }

        onNewModelRound()
        await onProgress(.submittingToModel)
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
                    traceEntries: toolTraceEntries
                )
            }
        } else if finalContent.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  visibleContent.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            throw AppError.llm("模型连接中断，未返回有效内容，请重试。")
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
        return ToolLoopCompletion(response: response, traceEntries: toolTraceEntries)
    }

    private func completeWithToolLoop(
        modelProfileID: String?,
        thinkingEnabled: Bool,
        thinkingEffort: LLMThinkingEffort,
        context: LLMContext,
        toolContext: LLMToolExecutionContext,
        initialResponse: LLMResponse? = nil,
        clientRequestIDBase: String? = nil,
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
            return ToolLoopCompletion(response: response, traceEntries: [])
        }
        let executorTools = await toolExecutor.getTools()
        guard !executorTools.isEmpty else {
            let response = try await llmGateway.complete(request: LLMGatewayRequest(
                modelProfileID: modelProfileID,
                thinkingEnabled: thinkingEnabled,
                thinkingEffort: thinkingEffort,
                context: context,
                clientRequestID: clientRequestIDBase.map { "\($0)-complete" }
            ))
            return ToolLoopCompletion(response: response, traceEntries: [])
        }

        var messages = context.messages
        var latestResponse: LLMResponse?
        var pendingInitialResponse = initialResponse
        var remainingToolTokens = context.composition?.budget.tokenLimit(for: .toolResult) ?? 1_024
        var toolTraceEntries: [ContextCompositionEntry] = []
        for roundIndex in 0..<ToolLoop.maxRounds {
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
                return ToolLoopCompletion(response: response, traceEntries: toolTraceEntries)
            }

            let round = try await executeToolRound(
                response: response,
                messages: messages,
                toolContext: toolContext,
                remainingToolTokens: remainingToolTokens
            )
            messages = round.messages
            toolTraceEntries.append(contentsOf: round.traceEntries)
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
            traceEntries: toolTraceEntries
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
        messages: [LLMMessage],
        toolContext: LLMToolExecutionContext,
        remainingToolTokens: Int
    ) async throws -> ToolRoundResult {
        guard let toolExecutor else {
            return ToolRoundResult(messages: messages, traceEntries: [], remainingToolTokens: remainingToolTokens)
        }

        var messages = messages
        var remainingToolTokens = remainingToolTokens
        var toolTraceEntries: [ContextCompositionEntry] = []
        messages.append(LLMMessage(
            role: .assistant,
            content: response.content,
            toolCalls: response.toolCalls,
            reasoningContent: response.reasoningContent,
            providerPayloads: response.providerPayloads
        ))

        for (index, toolCall) in response.toolCalls.enumerated() {
            try Task.checkCancellation()
            let result: LLMToolResult
            if index >= ToolLoop.maxToolCallsPerRound {
                result = LLMToolResult(
                    toolCallID: toolCall.id,
                    toolName: toolCall.name,
                    content: #"{"schemaVersion":"paper-reader.tool.v1","error":"Too many tool calls in one round."}"#,
                    isError: true
                )
            } else {
                do {
                    result = try await toolExecutor.execute(call: toolCall, context: toolContext)
                } catch is CancellationError {
                    throw CancellationError()
                } catch {
                    result = LLMToolResult(
                        toolCallID: toolCall.id,
                        toolName: toolCall.name,
                        content: #"{"schemaVersion":"paper-reader.tool.v1","error":"Tool execution failed."}"#,
                        isError: true
                    )
                }
            }
            let budgeted = budgetedToolResult(result, remainingToolTokens: remainingToolTokens)
            remainingToolTokens = max(0, remainingToolTokens - budgeted.usedTokens)
            toolTraceEntries.append(contentsOf: traceEntries(
                for: budgeted.result,
                rawResult: result,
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
            remainingToolTokens: remainingToolTokens
        )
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

    private func budgetedToolResult(
        _ result: LLMToolResult,
        remainingToolTokens: Int
    ) -> (result: LLMToolResult, originalTokens: Int, usedTokens: Int) {
        let originalTokens = ContextBudget.estimatedTokens(for: result.content)
        guard originalTokens <= remainingToolTokens else {
            if remainingToolTokens >= ToolLoop.minimumTruncatedTokens {
                let truncated = structurallyTruncatedSearchPayload(from: result.content, tokenLimit: remainingToolTokens)
                    ?? truncatedText(result.content, tokenLimit: remainingToolTokens)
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
                return ContextCompositionEntry(
                    sourceID: "tool:\(result.toolCallID):\(item.rank)",
                    sourceType: .toolResult,
                    title: "工具检索：\(item.title)，片段 \(item.chunkIndex + 1)",
                    paperID: item.paperID,
                    attachmentID: item.attachmentID,
                    paperTitle: item.title,
                    pageStart: item.pageStart,
                    pageEnd: item.pageEnd,
                    score: item.score,
                    decision: decision,
                    reason: "returned by \(result.toolName) within global tool budget",
                    originalTokens: itemOriginalTokens,
                    usedTokens: itemUsedTokens
                )
            }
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

    private func mergedTrace(base: ChatContextTrace?, toolEntries: [ContextCompositionEntry]) -> ChatContextTrace? {
        guard !toolEntries.isEmpty else {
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
                entries: toolTraceEntries
            )
        }
        let used = toolEntries.reduce(0) { $0 + $1.usedTokens }
        return ChatContextTrace(
            contextWindowTokens: base.contextWindowTokens,
            inputTokenBudget: base.inputTokenBudget,
            reservedResponseTokens: base.reservedResponseTokens,
            totalInputTokens: base.totalInputTokens + used,
            entries: base.entries + toolTraceEntries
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
