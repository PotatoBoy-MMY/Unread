//
//  SendChatMessageUseCaseTests.swift
//  PaperReaderCoreTests
//
//  作用：测试发送消息用例（SendChatMessageUseCase），包含提示词组装、工具调用循环（Tool Loop）、流式事件分发与记忆写入。
//  运行：通过 swift test 运行。
//  输入：包含挂起消息、历史消息和配置的模型设置，以 Mock 仓库和 Mock 网关为输入。
//  输出：验证流式回复、工具选择、超出上下文预算的截断逻辑等关键流程。
//  注意事项：所有用例的执行都不涉及真实的 SQLite，完全通过内存 Mock 快速测试。
//

import Foundation
import PaperReaderCore

#if canImport(XCTest)
import XCTest

final class SendChatMessageUseCaseTests: XCTestCase {
    func testSendChatMessagePersistsSelectedModelAndThinkingMode() async throws {
        let now = Date()
        let session = ChatSession(
            id: "session-1",
            paperID: "paper-1",
            title: "Chat",
            createdAt: now,
            updatedAt: now
        )
        let userMessage = ChatMessage(
            id: "message-user",
            sessionID: session.id,
            role: .user,
            content: "Explain",
            createdAt: now
        )
        let chatRepository = SendUseCaseChatRepository(session: session)
        let contextBuilder = SendUseCaseContextBuilder()
        let gateway = SendUseCaseLLMGateway()
        let useCase = SendChatMessageUseCase(
            chatRepository: chatRepository,
            contextBuilder: contextBuilder,
            llmGateway: gateway
        )

        let assistant = try await useCase.execute(
            session: session,
            currentMessages: [],
            userMessage: userMessage,
            currentPage: 3,
            projectID: nil,
            modelProfileID: "model-1",
            thinkingEnabled: true
        )

        XCTAssertEqual(chatRepository.updatedModelProfileID, "model-1")
        XCTAssertEqual(chatRepository.updatedThinkingEnabled, true)
        XCTAssertEqual(contextBuilder.lastRequest?.session.modelProfileID, "model-1")
        XCTAssertEqual(contextBuilder.lastRequest?.session.thinkingEnabled, true)
        XCTAssertEqual(gateway.lastRequest?.modelProfileID, "model-1")
        XCTAssertEqual(gateway.lastRequest?.thinkingEnabled, true)
        XCTAssertEqual(assistant.content, "Assistant reply")
        XCTAssertEqual(chatRepository.appendedMessages.map(\.role), [.user, .assistant])
    }

    func testSendMessageDoesNotFailWhenMemorySummaryUpdateFails() async throws {
        let now = Date()
        let session = ChatSession(
            id: "session-memory-failure",
            paperID: "paper-1",
            title: "Chat",
            createdAt: now,
            updatedAt: now
        )
        let userMessage = ChatMessage(
            id: "message-user-memory-failure",
            sessionID: session.id,
            role: .user,
            content: "Explain",
            createdAt: now
        )
        let chatRepository = SendUseCaseChatRepository(session: session)
        let contextBuilder = SendUseCaseContextBuilder()
        let gateway = SendUseCaseLLMGateway()
        let memoryUpdater = FailingChatMemoryUpdater()
        let useCase = SendChatMessageUseCase(
            chatRepository: chatRepository,
            contextBuilder: contextBuilder,
            llmGateway: gateway,
            chatMemoryUpdater: memoryUpdater
        )

        let assistant = try await useCase.execute(
            session: session,
            currentMessages: [],
            userMessage: userMessage,
            currentPage: 0,
            projectID: nil
        )

        XCTAssertEqual(assistant.content, "Assistant reply")
        XCTAssertTrue(memoryUpdater.wasCalled)
        XCTAssertEqual(chatRepository.appendedMessages.map(\.role), [.user, .assistant])
    }

    func testSendMessagePersistsAssistantContextTrace() async throws {
        let now = Date()
        let session = ChatSession(
            id: "session-trace",
            paperID: "paper-1",
            title: "Chat",
            createdAt: now,
            updatedAt: now
        )
        let userMessage = ChatMessage(
            id: "message-user-trace",
            sessionID: session.id,
            role: .user,
            content: "Explain sources",
            createdAt: now
        )
        let traceEntry = ContextCompositionEntry(
            sourceID: "chunk-1",
            sourceType: .retrievedPaperChunk,
            title: "来源 1",
            paperID: "paper-1",
            attachmentID: "attachment-1",
            paperTitle: "Trace Paper",
            pageStart: 2,
            pageEnd: 2,
            score: 0.82,
            decision: .included,
            reason: "within budget",
            originalTokens: 20,
            usedTokens: 20
        )
        let composed = ComposedContext(
            messages: [LLMMessage(role: .user, content: "Explain sources")],
            budget: ContextBudget(
                contextWindowTokens: 4_096,
                reservedResponseTokens: 512,
                inputTokenBudget: 3_000,
                allocations: [:]
            ),
            entries: [traceEntry],
            totalInputTokens: 32
        )
        let chatRepository = SendUseCaseChatRepository(session: session)
        let contextBuilder = SendUseCaseContextBuilder(context: LLMContext(
            messages: composed.messages,
            contextRefs: [],
            composition: composed
        ))
        let gateway = SendUseCaseLLMGateway()
        let useCase = SendChatMessageUseCase(
            chatRepository: chatRepository,
            contextBuilder: contextBuilder,
            llmGateway: gateway
        )

        let assistant = try await useCase.execute(
            session: session,
            currentMessages: [],
            userMessage: userMessage,
            currentPage: 0,
            projectID: "project-1"
        )

        XCTAssertEqual(assistant.contextTrace?.totalInputTokens, 32)
        XCTAssertEqual(assistant.contextTrace?.entries.first?.paperID, "paper-1")
        XCTAssertEqual(assistant.contextTrace?.entries.first?.pageStart, 2)
        XCTAssertEqual(chatRepository.appendedMessages.last?.contextTrace, assistant.contextTrace)
    }


    func testStreamingSendPersistsUserAndFinalAssistantMessage() async throws {
        let now = Date()
        let session = ChatSession(
            id: "session-stream",
            paperID: "paper-1",
            title: "Chat",
            createdAt: now,
            updatedAt: now
        )
        let userMessage = ChatMessage(
            id: "message-user-stream",
            sessionID: session.id,
            role: .user,
            content: "Explain",
            createdAt: now
        )
        let chatRepository = SendUseCaseChatRepository(session: session)
        let contextBuilder = SendUseCaseContextBuilder()
        let gateway = SendUseCaseLLMGateway()
        gateway.streamEvents = [
            .textDelta("Assistant "),
            .textDelta("reply"),
            .completed(LLMResponse(
                content: "Assistant reply",
                finishReason: "stop",
                usage: TokenUsage(inputTokens: 4, outputTokens: 2)
            ))
        ]
        let useCase = SendChatMessageUseCase(
            chatRepository: chatRepository,
            contextBuilder: contextBuilder,
            llmGateway: gateway
        )
        let collector = SendStreamEventCollector()

        try await useCase.executeStreaming(
            session: session,
            currentMessages: [],
            userMessage: userMessage,
            currentPage: 3,
            projectID: nil,
            modelProfileID: "model-1",
            thinkingEnabled: true,
            onEvent: { event in
                collector.append(event)
            }
        )

        XCTAssertEqual(chatRepository.appendedMessages.map(\.role), [.user, .assistant])
        XCTAssertEqual(chatRepository.appendedMessages.last?.content, "Assistant reply")
        XCTAssertEqual(chatRepository.appendedMessages.last?.tokenUsage, TokenUsage(inputTokens: 4, outputTokens: 2))
        XCTAssertEqual(gateway.lastRequest?.modelProfileID, "model-1")
        XCTAssertEqual(gateway.lastRequest?.thinkingEnabled, true)
        let events = collector.events
        XCTAssertEqual(events.progressEvents, [.preparingContext, .submittingToModel, .thinking])
        XCTAssertEqual(events.count, 8)
        XCTAssertEqual(events.first, .userMessageSaved(messageID: userMessage.id))
        guard case .assistantStarted(let draft) = events[4] else {
            return XCTFail("Expected assistant started event.")
        }
        XCTAssertTrue(draft.content.isEmpty)
        XCTAssertEqual(events[5], .assistantDelta(messageID: draft.id, delta: "Assistant "))
        XCTAssertEqual(events[6], .assistantDelta(messageID: draft.id, delta: "reply"))
        XCTAssertEqual(events[7], .assistantCompleted(chatRepository.appendedMessages.last!))
    }

    func testStreamingSendPersistsPartialAssistantMessageOnCancellation() async throws {
        let now = Date()
        let session = ChatSession(
            id: "session-cancel",
            paperID: "paper-1",
            title: "Chat",
            createdAt: now,
            updatedAt: now
        )
        let userMessage = ChatMessage(
            id: "message-user-cancel",
            sessionID: session.id,
            role: .user,
            content: "Explain",
            createdAt: now
        )
        let chatRepository = SendUseCaseChatRepository(session: session)
        let contextBuilder = SendUseCaseContextBuilder()
        let gateway = SendUseCaseLLMGateway()
        gateway.streamErrorAfterEvents = CancellationError()
        gateway.streamEvents = [.textDelta("Partial reply")]
        let useCase = SendChatMessageUseCase(
            chatRepository: chatRepository,
            contextBuilder: contextBuilder,
            llmGateway: gateway
        )
        let collector = SendStreamEventCollector()

        try await useCase.executeStreaming(
            session: session,
            currentMessages: [],
            userMessage: userMessage,
            currentPage: 3,
            projectID: nil,
            onEvent: { event in
                collector.append(event)
            }
        )

        XCTAssertEqual(chatRepository.appendedMessages.map(\.role), [.user, .assistant])
        XCTAssertEqual(chatRepository.appendedMessages.last?.content, "Partial reply")
        XCTAssertEqual(chatRepository.appendedMessages.last?.tokenUsage, nil)
        guard case .assistantCompleted(let message)? = collector.events.last else {
            return XCTFail("Expected completed event for partial assistant message.")
        }
        XCTAssertEqual(message.content, "Partial reply")
    }

    func testRetryRequiresCompletedAnswerBeforeReplacingHistory() async throws {
        let now = Date()
        let session = ChatSession(
            id: UUID().uuidString, paperID: UUID().uuidString, title: "测试", createdAt: now, updatedAt: now
        )
        func message(_ role: ChatRole, _ content: String) -> ChatMessage {
            ChatMessage(id: UUID().uuidString, sessionID: session.id, role: role, content: content, createdAt: now)
        }
        let history = [message(.user, "问题"), message(.assistant, "原答案"), message(.user, "追问")]
        let repository = SendUseCaseChatRepository(session: session)
        repository.appendedMessages = history
        let gateway = SendUseCaseLLMGateway()
        let builder = SendUseCaseContextBuilder()
        let useCase = SendChatMessageUseCase(chatRepository: repository, contextBuilder: builder, llmGateway: gateway)
        let collector = SendStreamEventCollector()
        func retry() async throws {
            try await useCase.executeStreaming(
                session: session, currentMessages: [], userMessage: message(.user, "修改后"),
                currentPage: 0, projectID: nil, replacingMessageIDs: history.map(\.id),
                onEvent: { collector.append($0) }
            )
        }
        gateway.streamEvents = [.textDelta("未完成的正文")]
        gateway.streamErrorAfterEvents = CancellationError()
        try await retry()
        XCTAssertEqual(repository.appendedMessages, history)
        XCTAssertEqual(builder.lastRequest?.includeStoredSummaries, false)
        XCTAssertEqual(builder.lastRequest?.recentMessages, [])

        gateway.streamErrorAfterEvents = nil
        let failedStreams: [[LLMStreamEvent]] = [
            [.textDelta("没有结束事件")],
            [.completed(LLMResponse(content: ""))],
            [.textDelta("未配置"), .completed(LLMResponse(content: "未配置", finishReason: "missing_api_configuration"))],
            [.textDelta("截断"), .completed(LLMResponse(content: "截断", finishReason: "length"))]
        ]
        for events in failedStreams {
            gateway.streamEvents = events
            do {
                try await retry()
                XCTFail("Incomplete answers must leave the original conversation intact")
            } catch is AppError {}
            XCTAssertEqual(repository.appendedMessages, history)
        }
        XCTAssertFalse(collector.events.contains {
            if case .assistantCompleted = $0 { return true }
            return false
        })
        gateway.streamEvents = [.completed(LLMResponse(content: "新答案", finishReason: "stop"))]
        try await retry()
        XCTAssertEqual(repository.appendedMessages.map(\.content), ["修改后", "新答案"])
        XCTAssertEqual(repository.replacements, 1)
    }

    func testAssistantStorageFailureDoesNotEmitCompletionOrAttemptAnotherInsert() async throws {
        let now = Date()
        let session = ChatSession(
            id: UUID().uuidString, paperID: UUID().uuidString, title: "写入失败", createdAt: now, updatedAt: now
        )
        let repository = SendUseCaseChatRepository(session: session)
        repository.rejectAssistant = true
        let gateway = SendUseCaseLLMGateway()
        gateway.streamEvents = [.textDelta("正文"), .completed(LLMResponse(content: "正文"))]
        let useCase = SendChatMessageUseCase(
            chatRepository: repository, contextBuilder: SendUseCaseContextBuilder(), llmGateway: gateway
        )
        let collector = SendStreamEventCollector()
        let user = ChatMessage(id: UUID().uuidString, sessionID: session.id, role: .user, content: "问题", createdAt: now)
        do {
            try await useCase.executeStreaming(
                session: session, currentMessages: [], userMessage: user, currentPage: 0,
                projectID: nil, onEvent: { collector.append($0) }
            )
            XCTFail("Expected the write error")
        } catch AppError.database {}
        XCTAssertEqual(repository.assistantAttempts, 1)
        XCTAssertEqual(repository.appendedMessages, [user])
        XCTAssertFalse(collector.events.contains {
            if case .assistantCompleted = $0 { return true }
            return false
        })
    }

    func testSendMessageRunsToolLoopBeforePersistingAssistant() async throws {
        let now = Date()
        let session = ChatSession(
            id: "session-tool",
            paperID: "paper-1",
            title: "Chat",
            createdAt: now,
            updatedAt: now
        )
        let userMessage = ChatMessage(
            id: "message-user-tool",
            sessionID: session.id,
            role: .user,
            content: "Find context before answering",
            createdAt: now
        )
        let chatRepository = SendUseCaseChatRepository(session: session)
        let contextBuilder = SendUseCaseContextBuilder()
        let gateway = SendUseCaseLLMGateway()
        let toolCall = LLMToolCall(id: "call-1", name: "test_tool", arguments: ["query": .string("paper")])
        gateway.completeResponses = [
            LLMResponse(content: "", finishReason: "tool_calls", toolCalls: [toolCall]),
            LLMResponse(
                content: "Answer after tool result",
                finishReason: "stop",
                usage: TokenUsage(inputTokens: 12, outputTokens: 5)
            )
        ]
        let toolExecutor = SendUseCaseToolExecutor()
        let useCase = SendChatMessageUseCase(
            chatRepository: chatRepository,
            contextBuilder: contextBuilder,
            llmGateway: gateway,
            toolExecutor: toolExecutor
        )

        let assistant = try await useCase.execute(
            session: session,
            currentMessages: [],
            userMessage: userMessage,
            currentPage: 3,
            projectID: "project-1",
            allowToolCalls: true
        )

        XCTAssertEqual(assistant.content, "Answer after tool result")
        XCTAssertEqual(assistant.tokenUsage, TokenUsage(inputTokens: 12, outputTokens: 5))
        XCTAssertEqual(chatRepository.appendedMessages.map(\.role), [.user, .assistant])
        XCTAssertEqual(toolExecutor.calls, [toolCall])
        XCTAssertEqual(gateway.requests.count, 2)
        XCTAssertEqual(gateway.requests[0].tools.map(\.name), ["test_tool"])
        XCTAssertEqual(gateway.requests[1].context.messages.map(\.role), [.user, .assistant, .tool])
        XCTAssertEqual(gateway.requests[1].context.messages[1].toolCalls, [toolCall])
        XCTAssertEqual(gateway.requests[1].context.messages[2].toolCallID, "call-1")
        XCTAssertEqual(gateway.requests[1].context.messages[2].toolName, "test_tool")
        XCTAssertEqual(gateway.requests[1].context.messages[2].content, #"{"ok":true}"#)
    }

    func testSendMessageExposesAndExecutesToolsByDefault() async throws {
        let now = Date()
        let session = ChatSession(
            id: "session-tool-default",
            paperID: "paper-1",
            title: "Chat",
            createdAt: now,
            updatedAt: now
        )
        let userMessage = ChatMessage(
            id: "message-user-tool-default",
            sessionID: session.id,
            role: .user,
            content: "Use local tools by default",
            createdAt: now
        )
        let chatRepository = SendUseCaseChatRepository(session: session)
        let contextBuilder = SendUseCaseContextBuilder()
        let gateway = SendUseCaseLLMGateway()
        let toolCall = LLMToolCall(id: "call-default", name: "test_tool", arguments: ["query": .string("paper")])
        gateway.completeResponses = [
            LLMResponse(content: "", finishReason: "tool_calls", toolCalls: [toolCall]),
            LLMResponse(content: "Answer after default tool", finishReason: "stop")
        ]
        let toolExecutor = SendUseCaseToolExecutor()
        let useCase = SendChatMessageUseCase(
            chatRepository: chatRepository,
            contextBuilder: contextBuilder,
            llmGateway: gateway,
            toolExecutor: toolExecutor
        )

        let assistant = try await useCase.execute(
            session: session,
            currentMessages: [],
            userMessage: userMessage,
            currentPage: 3,
            projectID: "project-1"
        )

        XCTAssertEqual(assistant.content, "Answer after default tool")
        XCTAssertEqual(gateway.requests.count, 2)
        XCTAssertEqual(gateway.requests[0].tools.map(\.name), ["test_tool"])
        XCTAssertEqual(toolExecutor.calls, [toolCall])
        XCTAssertEqual(gateway.requests[1].context.messages.map(\.role), [.user, .assistant, .tool])
    }

    func testToolResultsArePersistedInContextTraceCitations() async throws {
        let now = Date()
        let session = ChatSession(
            id: "session-tool-trace",
            paperID: "paper-1",
            title: "Chat",
            createdAt: now,
            updatedAt: now
        )
        let userMessage = ChatMessage(
            id: "message-user-tool-trace",
            sessionID: session.id,
            role: .user,
            content: "Find context before answering",
            createdAt: now
        )
        let chatRepository = SendUseCaseChatRepository(session: session)
        let contextBuilder = SendUseCaseContextBuilder()
        let gateway = SendUseCaseLLMGateway()
        let toolCall = LLMToolCall(id: "call-trace", name: "search_paper_text", arguments: ["query": .string("paper")])
        gateway.completeResponses = [
            LLMResponse(content: "", finishReason: "tool_calls", toolCalls: [toolCall]),
            LLMResponse(content: "Answer after tool result", finishReason: "stop")
        ]
        let toolExecutor = SendUseCaseToolExecutor()
        toolExecutor.toolName = toolCall.name
        toolExecutor.resultContent = #"{"query":"paper","results":[{"chunkIndex":2,"pageEnd":4,"pageStart":4,"paperID":"paper-1","rank":1,"score":0.9,"text":"tool evidence","title":"Tool Paper"}],"schemaVersion":"paper-reader.tool.v1","scope":"current","tool":"search_paper_text"}"#
        let useCase = SendChatMessageUseCase(
            chatRepository: chatRepository,
            contextBuilder: contextBuilder,
            llmGateway: gateway,
            toolExecutor: toolExecutor
        )

        let assistant = try await useCase.execute(
            session: session,
            currentMessages: [],
            userMessage: userMessage,
            currentPage: 3,
            projectID: "project-1",
            allowToolCalls: true
        )

        let toolEntry = assistant.contextTrace?.entries.first { $0.sourceType == .toolResult }
        XCTAssertEqual(toolEntry?.paperID, "paper-1")
        XCTAssertEqual(toolEntry?.paperTitle, "Tool Paper")
        XCTAssertEqual(toolEntry?.pageStart, 4)
        XCTAssertTrue(assistant.contextTrace?.citationEntries.contains { $0.sourceType == .toolResult } == true)
    }

    func testToolResultsAreGloballyBudgetedBeforeFollowupRequest() async throws {
        let now = Date()
        let session = ChatSession(
            id: "session-tool-budget",
            paperID: "paper-1",
            title: "Chat",
            createdAt: now,
            updatedAt: now
        )
        let userMessage = ChatMessage(
            id: "message-user-tool-budget",
            sessionID: session.id,
            role: .user,
            content: "Find context before answering",
            createdAt: now
        )
        let budget = ContextBudget(
            contextWindowTokens: 512,
            reservedResponseTokens: 128,
            inputTokenBudget: 128,
            allocations: [.toolResult: 1]
        )
        let composed = ComposedContext(
            messages: [LLMMessage(role: .user, content: userMessage.content)],
            budget: budget,
            entries: [],
            totalInputTokens: 1
        )
        let chatRepository = SendUseCaseChatRepository(session: session)
        let contextBuilder = SendUseCaseContextBuilder(context: LLMContext(
            messages: composed.messages,
            contextRefs: [],
            composition: composed
        ))
        let gateway = SendUseCaseLLMGateway()
        let toolCall = LLMToolCall(id: "call-budget", name: "test_tool", arguments: ["query": .string("paper")])
        gateway.completeResponses = [
            LLMResponse(content: "", finishReason: "tool_calls", toolCalls: [toolCall]),
            LLMResponse(content: "Answer after budgeted tool result", finishReason: "stop")
        ]
        let toolExecutor = SendUseCaseToolExecutor()
        toolExecutor.resultContent = String(repeating: "sensitive tool text ", count: 80)
        let useCase = SendChatMessageUseCase(
            chatRepository: chatRepository,
            contextBuilder: contextBuilder,
            llmGateway: gateway,
            toolExecutor: toolExecutor
        )

        let assistant = try await useCase.execute(
            session: session,
            currentMessages: [],
            userMessage: userMessage,
            currentPage: 3,
            projectID: "project-1",
            allowToolCalls: true
        )

        XCTAssertTrue(gateway.requests[1].context.messages[2].content.contains("Tool result budget exhausted"))
        XCTAssertFalse(gateway.requests[1].context.messages[2].content.contains("sensitive tool text"))
        XCTAssertEqual(assistant.contextTrace?.entries.last?.sourceType, .toolResult)
        XCTAssertEqual(assistant.contextTrace?.entries.last?.decision, .dropped)
    }

    func testSendMessageForcesFinalAnswerWithoutToolsWhenToolRoundLimitIsReached() async throws {
        let now = Date()
        let session = ChatSession(
            id: "session-tool-limit",
            paperID: "paper-1",
            title: "Chat",
            createdAt: now,
            updatedAt: now
        )
        let userMessage = ChatMessage(
            id: "message-user-tool-limit",
            sessionID: session.id,
            role: .user,
            content: "Find context before answering",
            createdAt: now
        )
        let chatRepository = SendUseCaseChatRepository(session: session)
        let contextBuilder = SendUseCaseContextBuilder()
        let gateway = SendUseCaseLLMGateway()
        let toolCalls = (1...6).map { index in
            LLMToolCall(id: "call-limit-\(index)", name: "test_tool", arguments: ["query": .string("paper \(index)")])
        }
        gateway.completeResponses = toolCalls.map {
            LLMResponse(content: "", finishReason: "tool_calls", toolCalls: [$0])
        } + [
            LLMResponse(content: "Answer from existing evidence", finishReason: "stop")
        ]
        let toolExecutor = SendUseCaseToolExecutor()
        let useCase = SendChatMessageUseCase(
            chatRepository: chatRepository,
            contextBuilder: contextBuilder,
            llmGateway: gateway,
            toolExecutor: toolExecutor
        )

        let assistant = try await useCase.execute(
            session: session,
            currentMessages: [],
            userMessage: userMessage,
            currentPage: 3,
            projectID: "project-1",
            allowToolCalls: true
        )

        XCTAssertEqual(assistant.content, "Answer from existing evidence")
        XCTAssertEqual(gateway.completeCallCount, 7)
        XCTAssertEqual(gateway.requests.last?.tools, [])
        XCTAssertEqual(gateway.requests.last?.context.messages.last?.role, .user)
        XCTAssertTrue(gateway.requests.last?.context.messages.last?.content.contains("请不要继续调用任何工具") == true)
        XCTAssertEqual(toolExecutor.calls, toolCalls)
        XCTAssertEqual(assistant.contextTrace?.toolSteps.count, 6)
        XCTAssertFalse(assistant.content.contains("工具调用次数过多"))
    }

    func testStreamingSendUsesToolLoopAndEmitsFinalAssistant() async throws {
        let now = Date()
        let session = ChatSession(
            id: "session-stream-tool",
            paperID: "paper-1",
            title: "Chat",
            createdAt: now,
            updatedAt: now
        )
        let userMessage = ChatMessage(
            id: "message-user-stream-tool",
            sessionID: session.id,
            role: .user,
            content: "Find context before answering",
            createdAt: now
        )
        let chatRepository = SendUseCaseChatRepository(session: session)
        let contextBuilder = SendUseCaseContextBuilder()
        let gateway = SendUseCaseLLMGateway()
        let toolCall = LLMToolCall(id: "call-stream-1", name: "test_tool", arguments: ["query": .string("paper")])
        gateway.streamEventBatches = [
            [
                .completed(LLMResponse(content: "", finishReason: "tool_calls", toolCalls: [toolCall]))
            ],
            [
                .textDelta("Tool-assisted "),
                .textDelta("streamed answer"),
                .completed(LLMResponse(
                    content: "Tool-assisted streamed answer",
                    finishReason: "stop",
                    usage: TokenUsage(inputTokens: 4, outputTokens: 3)
                ))
            ]
        ]
        let toolExecutor = SendUseCaseToolExecutor()
        let useCase = SendChatMessageUseCase(
            chatRepository: chatRepository,
            contextBuilder: contextBuilder,
            llmGateway: gateway,
            toolExecutor: toolExecutor
        )
        let collector = SendStreamEventCollector()

        try await useCase.executeStreaming(
            session: session,
            currentMessages: [],
            userMessage: userMessage,
            currentPage: 3,
            projectID: "project-1",
            allowToolCalls: true,
            onEvent: { event in
                collector.append(event)
            }
        )

        XCTAssertEqual(gateway.streamCallCount, 2)
        XCTAssertEqual(gateway.completeCallCount, 0)
        XCTAssertEqual(gateway.requests.count, 2)
        XCTAssertEqual(gateway.requests[0].tools.map(\.name), ["test_tool"])
        XCTAssertEqual(gateway.requests[1].context.messages.map(\.role), [.user, .assistant, .tool])
        XCTAssertEqual(toolExecutor.calls, [toolCall])
        XCTAssertEqual(chatRepository.appendedMessages.map(\.role), [.user, .assistant])
        XCTAssertEqual(chatRepository.appendedMessages.last?.content, "Tool-assisted streamed answer")
        let events = collector.events
        XCTAssertEqual(events.progressEvents, [
            .preparingContext,
            .submittingToModel,
            .thinking,
            .readingContext,
            .organizingAnswer,
            .submittingToModel,
            .thinking
        ])
        XCTAssertEqual(events.count, 14)
        XCTAssertEqual(events.toolStepEvents.map(\.status), [.running, .succeeded])
        XCTAssertEqual(events.toolStepEvents.last?.toolName, "test_tool")
        XCTAssertEqual(chatRepository.appendedMessages.last?.contextTrace?.toolSteps.count, 1)
        XCTAssertEqual(chatRepository.appendedMessages.last?.contextTrace?.toolSteps.first?.status, .succeeded)
        guard case .assistantStarted(let draft) = events[10] else {
            return XCTFail("Expected assistant started event.")
        }
        XCTAssertEqual(events[11], .assistantDelta(messageID: draft.id, delta: "Tool-assisted "))
        XCTAssertEqual(events[12], .assistantDelta(messageID: draft.id, delta: "streamed answer"))
        XCTAssertEqual(events[13], .assistantCompleted(chatRepository.appendedMessages.last!))
    }

    func testStreamingToolLoopPersistsFallbackWhenFinalAnswerIsEmpty() async throws {
        let now = Date()
        let session = ChatSession(
            id: "session-stream-tool-empty-final",
            paperID: "paper-1",
            title: "Chat",
            createdAt: now,
            updatedAt: now
        )
        let userMessage = ChatMessage(
            id: "message-user-stream-tool-empty-final",
            sessionID: session.id,
            role: .user,
            content: "Find context before answering",
            createdAt: now
        )
        let chatRepository = SendUseCaseChatRepository(session: session)
        let contextBuilder = SendUseCaseContextBuilder()
        let gateway = SendUseCaseLLMGateway()
        let toolCall = LLMToolCall(id: "call-empty-final", name: "test_tool", arguments: ["query": .string("paper")])
        gateway.streamEventBatches = [
            [
                .completed(LLMResponse(content: "", finishReason: "tool_calls", toolCalls: [toolCall]))
            ],
            [
                .completed(LLMResponse(content: "", finishReason: "stop"))
            ]
        ]
        let toolExecutor = SendUseCaseToolExecutor()
        let useCase = SendChatMessageUseCase(
            chatRepository: chatRepository,
            contextBuilder: contextBuilder,
            llmGateway: gateway,
            toolExecutor: toolExecutor
        )
        let collector = SendStreamEventCollector()

        try await useCase.executeStreaming(
            session: session,
            currentMessages: [],
            userMessage: userMessage,
            currentPage: 3,
            projectID: "project-1",
            allowToolCalls: true,
            onEvent: { event in
                collector.append(event)
            }
        )

        XCTAssertEqual(toolExecutor.calls, [toolCall])
        XCTAssertEqual(chatRepository.appendedMessages.map(\.role), [.user, .assistant])
        XCTAssertEqual(chatRepository.appendedMessages.last?.content, "模型没有返回可显示内容，请重试或调整工具/模型设置。")
        guard case .assistantCompleted(let message)? = collector.events.last else {
            return XCTFail("Expected completed fallback assistant message.")
        }
        XCTAssertEqual(message.content, "模型没有返回可显示内容，请重试或调整工具/模型设置。")
    }

    func testStreamingToolProgressRepeatsForMultipleToolRounds() async throws {
        let now = Date()
        let session = ChatSession(
            id: "session-stream-multi-tool",
            paperID: "paper-1",
            title: "Chat",
            createdAt: now,
            updatedAt: now
        )
        let userMessage = ChatMessage(
            id: "message-user-stream-multi-tool",
            sessionID: session.id,
            role: .user,
            content: "Use multiple tool rounds",
            createdAt: now
        )
        let chatRepository = SendUseCaseChatRepository(session: session)
        let contextBuilder = SendUseCaseContextBuilder()
        let gateway = SendUseCaseLLMGateway()
        let firstToolCall = LLMToolCall(id: "call-stream-1", name: "test_tool", arguments: ["query": .string("first")])
        let secondToolCall = LLMToolCall(id: "call-stream-2", name: "test_tool", arguments: ["query": .string("second")])
        gateway.streamEventBatches = [
            [
                .completed(LLMResponse(content: "", finishReason: "tool_calls", toolCalls: [firstToolCall]))
            ],
            [
                .completed(LLMResponse(content: "", finishReason: "tool_calls", toolCalls: [secondToolCall]))
            ],
            [
                .textDelta("Final answer"),
                .completed(LLMResponse(content: "Final answer", finishReason: "stop"))
            ]
        ]
        let toolExecutor = SendUseCaseToolExecutor()
        let useCase = SendChatMessageUseCase(
            chatRepository: chatRepository,
            contextBuilder: contextBuilder,
            llmGateway: gateway,
            toolExecutor: toolExecutor
        )
        let collector = SendStreamEventCollector()

        try await useCase.executeStreaming(
            session: session,
            currentMessages: [],
            userMessage: userMessage,
            currentPage: 3,
            projectID: "project-1",
            allowToolCalls: true,
            onEvent: { event in
                collector.append(event)
            }
        )

        XCTAssertEqual(gateway.streamCallCount, 3)
        XCTAssertEqual(toolExecutor.calls, [firstToolCall, secondToolCall])
        XCTAssertEqual(chatRepository.appendedMessages.map(\.role), [.user, .assistant])
        XCTAssertEqual(chatRepository.appendedMessages.last?.content, "Final answer")
        XCTAssertEqual(collector.events.progressEvents, [
            .preparingContext,
            .submittingToModel,
            .thinking,
            .readingContext,
            .organizingAnswer,
            .submittingToModel,
            .thinking,
            .readingContext,
            .organizingAnswer,
            .submittingToModel,
            .thinking
        ])
        XCTAssertEqual(collector.events.filter { event in
            if case .assistantStarted = event {
                return true
            }
            return false
        }.count, 1)
    }

    func testStreamingToolRoundLimitForcesFinalAnswerWithoutExposingToolsAgain() async throws {
        let now = Date()
        let session = ChatSession(
            id: "session-stream-tool-limit",
            paperID: "paper-1",
            title: "Chat",
            createdAt: now,
            updatedAt: now
        )
        let userMessage = ChatMessage(
            id: "message-user-stream-tool-limit",
            sessionID: session.id,
            role: .user,
            content: "Use tools until limit",
            createdAt: now
        )
        let chatRepository = SendUseCaseChatRepository(session: session)
        let contextBuilder = SendUseCaseContextBuilder()
        let gateway = SendUseCaseLLMGateway()
        let toolCalls = (1...6).map { index in
            LLMToolCall(id: "call-stream-limit-\(index)", name: "test_tool", arguments: ["query": .string("paper \(index)")])
        }
        gateway.streamEventBatches = toolCalls.map {
            [.completed(LLMResponse(content: "", finishReason: "tool_calls", toolCalls: [$0]))]
        } + [
            [
                .textDelta("Answer after forced final request"),
                .completed(LLMResponse(content: "Answer after forced final request", finishReason: "stop"))
            ]
        ]
        let toolExecutor = SendUseCaseToolExecutor()
        let useCase = SendChatMessageUseCase(
            chatRepository: chatRepository,
            contextBuilder: contextBuilder,
            llmGateway: gateway,
            toolExecutor: toolExecutor
        )
        let collector = SendStreamEventCollector()

        try await useCase.executeStreaming(
            session: session,
            currentMessages: [],
            userMessage: userMessage,
            currentPage: 3,
            projectID: "project-1",
            allowToolCalls: true,
            onEvent: { event in
                collector.append(event)
            }
        )

        XCTAssertEqual(gateway.streamCallCount, 7)
        XCTAssertEqual(gateway.requests.last?.tools, [])
        XCTAssertEqual(gateway.requests.last?.context.messages.last?.role, .user)
        XCTAssertTrue(gateway.requests.last?.context.messages.last?.content.contains("请不要继续调用任何工具") == true)
        XCTAssertEqual(toolExecutor.calls, toolCalls)
        XCTAssertEqual(chatRepository.appendedMessages.last?.content, "Answer after forced final request")
        XCTAssertEqual(chatRepository.appendedMessages.last?.contextTrace?.toolSteps.count, 6)
        XCTAssertEqual(collector.events.progressEvents.filter { $0 == .readingContext }.count, 6)
        XCTAssertFalse(chatRepository.appendedMessages.last?.content.contains("工具调用次数过多") == true)
    }

    func testStreamingSendWithToolsKeepsTextStreamingWhenNoToolCallIsReturned() async throws {
        let now = Date()
        let session = ChatSession(
            id: "session-stream-no-tool",
            paperID: "paper-1",
            title: "Chat",
            createdAt: now,
            updatedAt: now
        )
        let userMessage = ChatMessage(
            id: "message-user-stream-no-tool",
            sessionID: session.id,
            role: .user,
            content: "Answer directly",
            createdAt: now
        )
        let chatRepository = SendUseCaseChatRepository(session: session)
        let contextBuilder = SendUseCaseContextBuilder()
        let gateway = SendUseCaseLLMGateway()
        gateway.streamEvents = [
            .textDelta("Direct "),
            .textDelta("answer"),
            .completed(LLMResponse(content: "Direct answer", finishReason: "stop"))
        ]
        let toolExecutor = SendUseCaseToolExecutor()
        let useCase = SendChatMessageUseCase(
            chatRepository: chatRepository,
            contextBuilder: contextBuilder,
            llmGateway: gateway,
            toolExecutor: toolExecutor
        )
        let collector = SendStreamEventCollector()

        try await useCase.executeStreaming(
            session: session,
            currentMessages: [],
            userMessage: userMessage,
            currentPage: 3,
            projectID: "project-1",
            allowToolCalls: true,
            onEvent: { event in
                collector.append(event)
            }
        )

        XCTAssertEqual(gateway.streamCallCount, 1)
        XCTAssertEqual(gateway.completeCallCount, 0)
        XCTAssertEqual(gateway.requests.first?.tools.map(\.name), ["test_tool"])
        XCTAssertTrue(toolExecutor.calls.isEmpty)
        XCTAssertEqual(chatRepository.appendedMessages.map(\.role), [.user, .assistant])
        XCTAssertEqual(chatRepository.appendedMessages.last?.content, "Direct answer")
        let events = collector.events
        XCTAssertEqual(events.progressEvents, [.preparingContext, .submittingToModel, .thinking])
        XCTAssertEqual(events.count, 8)
        guard case .assistantStarted(let draft) = events[4] else {
            return XCTFail("Expected assistant started event.")
        }
        XCTAssertEqual(events[5], .assistantDelta(messageID: draft.id, delta: "Direct "))
        XCTAssertEqual(events[6], .assistantDelta(messageID: draft.id, delta: "answer"))
        XCTAssertEqual(events[7], .assistantCompleted(chatRepository.appendedMessages.last!))
    }

    func testStreamingSendExposesAndExecutesToolsByDefault() async throws {
        let now = Date()
        let session = ChatSession(
            id: "session-stream-tools-default",
            paperID: "paper-1",
            title: "Chat",
            createdAt: now,
            updatedAt: now
        )
        let userMessage = ChatMessage(
            id: "message-user-stream-tools-default",
            sessionID: session.id,
            role: .user,
            content: "Answer with stream tools",
            createdAt: now
        )
        let chatRepository = SendUseCaseChatRepository(session: session)
        let contextBuilder = SendUseCaseContextBuilder()
        let gateway = SendUseCaseLLMGateway()
        let toolCall = LLMToolCall(id: "call-stream-default", name: "test_tool", arguments: ["query": .string("paper")])
        gateway.streamEventBatches = [
            [
                .completed(LLMResponse(content: "", finishReason: "tool_calls", toolCalls: [toolCall]))
            ],
            [
                .textDelta("Stream answer "),
                .textDelta("after default tool"),
                .completed(LLMResponse(content: "Stream answer after default tool", finishReason: "stop"))
            ]
        ]
        let toolExecutor = SendUseCaseToolExecutor()
        let useCase = SendChatMessageUseCase(
            chatRepository: chatRepository,
            contextBuilder: contextBuilder,
            llmGateway: gateway,
            toolExecutor: toolExecutor
        )
        let collector = SendStreamEventCollector()

        try await useCase.executeStreaming(
            session: session,
            currentMessages: [],
            userMessage: userMessage,
            currentPage: 3,
            projectID: "project-1",
            onEvent: { event in
                collector.append(event)
            }
        )

        XCTAssertEqual(gateway.streamCallCount, 2)
        XCTAssertEqual(gateway.completeCallCount, 0)
        XCTAssertEqual(gateway.requests.first?.tools.map(\.name), ["test_tool"])
        XCTAssertEqual(toolExecutor.calls, [toolCall])
        XCTAssertEqual(chatRepository.appendedMessages.map(\.role), [.user, .assistant])
        XCTAssertEqual(chatRepository.appendedMessages.last?.content, "Stream answer after default tool")
    }

    func testSendMessageSanitizesToolErrorAndRecordsFailedToolStep() async throws {
        let now = Date()
        let session = ChatSession(
            id: "session-stream-tool-error",
            paperID: "paper-1",
            title: "Chat",
            createdAt: now,
            updatedAt: now
        )
        let userMessage = ChatMessage(
            id: "message-user-stream-tool-error",
            sessionID: session.id,
            role: .user,
            content: "Trigger tool failure",
            createdAt: now
        )
        let chatRepository = SendUseCaseChatRepository(session: session)
        let contextBuilder = SendUseCaseContextBuilder()
        let gateway = SendUseCaseLLMGateway()
        let failingToolCall = LLMToolCall(id: "call-fail-1", name: "test_tool", arguments: ["query": .string("secret")])
        gateway.streamEventBatches = [
            [
                .completed(LLMResponse(content: "", finishReason: "tool_calls", toolCalls: [failingToolCall]))
            ],
            [
                .textDelta("Recovered response"),
                .completed(LLMResponse(content: "Recovered response", finishReason: "stop"))
            ]
        ]
        let toolExecutor = SendUseCaseToolExecutor()
        toolExecutor.errorToThrow = AppError.database("HTTP 500 Authorization: Bearer sk-secret-token-1234567890")
        let useCase = SendChatMessageUseCase(
            chatRepository: chatRepository,
            contextBuilder: contextBuilder,
            llmGateway: gateway,
            toolExecutor: toolExecutor
        )
        let collector = SendStreamEventCollector()

        try await useCase.executeStreaming(
            session: session,
            currentMessages: [],
            userMessage: userMessage,
            currentPage: 1,
            projectID: nil,
            allowToolCalls: true,
            onEvent: { event in
                collector.append(event)
            }
        )

        XCTAssertEqual(collector.events.toolStepEvents.map(\.status), [.running, .failed])
        let toolResultMessage = gateway.requests.last?.context.messages.last(where: { $0.role == .tool })
        XCTAssertEqual(toolResultMessage?.toolResultIsError, true)
        XCTAssertFalse(toolResultMessage?.content.contains("sk-secret-token") == true)
        let savedStep = chatRepository.appendedMessages.last?.contextTrace?.toolSteps.first
        XCTAssertEqual(savedStep?.status, .failed)
        XCTAssertFalse(savedStep?.errorMessage?.contains("sk-secret-token") == true)
    }
}

private final class SendUseCaseChatRepository: ChatRepository, @unchecked Sendable {
    var replacements = 0
    var assistantAttempts = 0
    var rejectAssistant = false
    var session: ChatSession
    var appendedMessages: [ChatMessage] = []
    var updatedModelProfileID: String?
    var updatedThinkingEnabled: Bool?

    init(session: ChatSession) {
        self.session = session
    }

    func latestSession(for paperID: String) async throws -> ChatSession? {
        session
    }

    func latestSession(for paperID: String, projectID: String?) async throws -> ChatSession? {
        session
    }

    func listSessions(for paperID: String, projectID: String?) async throws -> [ChatSession] {
        session.paperID == paperID && session.projectID == projectID ? [session] : []
    }

    func findSession(id: String) async throws -> ChatSession? {
        session.id == id ? session : nil
    }

    func createSession(_ session: ChatSession) async throws {
        self.session = session
    }

    func updateSessionConfiguration(sessionID: String, modelProfileID: String?, thinkingEnabled: Bool, selectedSkillID: String?) async throws {
        updatedModelProfileID = modelProfileID
        updatedThinkingEnabled = thinkingEnabled
        session.modelProfileID = modelProfileID
        session.thinkingEnabled = thinkingEnabled
        session.selectedSkillID = selectedSkillID
    }

    func messages(for sessionID: String) async throws -> [ChatMessage] {
        appendedMessages
    }

    func appendMessage(_ message: ChatMessage) async throws {
        if message.role == .assistant {
            assistantAttempts += 1
            if rejectAssistant { throw AppError.database("测试写入失败") }
        }
        appendedMessages.append(message)
    }

    func replaceTurn(expectedSuffix: [String], user: ChatMessage, assistant: ChatMessage) async throws {
        guard appendedMessages.suffix(expectedSuffix.count).map(\.id) == expectedSuffix else {
            throw AppError.validation("会话已更改")
        }
        replacements += 1
        appendedMessages.removeLast(expectedSuffix.count)
        appendedMessages += [user, assistant]
    }
}

private final class SendUseCaseContextBuilder: ContextBuilder, @unchecked Sendable {
    var lastRequest: ContextBuildRequest?
    var context: LLMContext?

    init(context: LLMContext? = nil) {
        self.context = context
    }

    func buildContext(request: ContextBuildRequest) async throws -> LLMContext {
        lastRequest = request
        if let context {
            return context
        }
        return LLMContext(messages: [LLMMessage(role: .user, content: request.userMessage.content)], contextRefs: [])
    }
}

private final class SendUseCaseLLMGateway: LLMGateway, @unchecked Sendable {
    var lastRequest: LLMGatewayRequest?
    var requests: [LLMGatewayRequest] = []
    var completeResponses: [LLMResponse] = []
    var streamEvents: [LLMStreamEvent] = []
    var streamEventBatches: [[LLMStreamEvent]] = []
    var streamErrorAfterEvents: Error?
    var completeCallCount = 0
    var streamCallCount = 0

    func complete(request: LLMGatewayRequest) async throws -> LLMResponse {
        lastRequest = request
        requests.append(request)
        completeCallCount += 1
        guard !completeResponses.isEmpty else {
            return LLMResponse(content: "Assistant reply")
        }
        return completeResponses.removeFirst()
    }

    func stream(request: LLMGatewayRequest) async throws -> AsyncThrowingStream<LLMStreamEvent, Error> {
        lastRequest = request
        requests.append(request)
        streamCallCount += 1
        let events = streamEventBatches.isEmpty ? streamEvents : streamEventBatches.removeFirst()
        let error = streamErrorAfterEvents
        return AsyncThrowingStream { continuation in
            for event in events {
                continuation.yield(event)
            }
            if let error {
                continuation.finish(throwing: error)
            } else {
                continuation.finish()
            }
        }
    }
}

private final class SendUseCaseToolExecutor: LLMToolExecutor, @unchecked Sendable {
    var toolName = "test_tool"
    var calls: [LLMToolCall] = []
    var resultContent = #"{"ok":true}"#
    var errorToThrow: Error?

    func getTools() async -> [LLMTool] {
        [
            LLMTool(
                name: toolName,
                description: "Test tool.",
                parameters: .object(["type": .string("object")])
            )
        ]
    }

    func execute(call: LLMToolCall, context: LLMToolExecutionContext) async throws -> LLMToolResult {
        calls.append(call)
        if let errorToThrow {
            throw errorToThrow
        }
        return LLMToolResult(
            toolCallID: call.id,
            toolName: call.name,
            content: resultContent
        )
    }
}

private final class FailingChatMemoryUpdater: ChatMemoryUpdating, @unchecked Sendable {
    private(set) var wasCalled = false

    func execute(session: ChatSession, messages: [ChatMessage]) async throws {
        wasCalled = true
        throw AppError.database("summary failure")
    }
}

private final class SendStreamEventCollector: @unchecked Sendable {
    private(set) var events: [SendChatMessageStreamEvent] = []

    func append(_ event: SendChatMessageStreamEvent) {
        events.append(event)
    }
}

private extension Array where Element == SendChatMessageStreamEvent {
    var progressEvents: [SendChatMessageProgress] {
        compactMap { event in
            guard case .progress(let progress) = event else {
                return nil
            }
            return progress
        }
    }

    var toolStepEvents: [AgentToolStep] {
        compactMap { event in
            guard case .toolStepUpdated(let step) = event else {
                return nil
            }
            return step
        }
    }
}
#endif
