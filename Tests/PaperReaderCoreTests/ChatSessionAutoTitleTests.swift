//
//  ChatSessionAutoTitleTests.swift
//  PaperReaderCoreTests
//
//  作用：测试对话历史标题自动总结策略、SQLite 原子条件更新与 GenerateChatSessionTitleUseCase（含 LLM 生成、失败降级、并发重命名保护与旧版历史标题回填）。
//  运行：通过 swift test 运行。
//  输入：模拟消息、Mock LLMGateway 与临时 SQLite 数据库。
//  输出：验证标题清洗、持久化边界与防覆盖语义。
//  注意事项：不依赖外部网络，所有测试临时数据库在结束时自动清理。
//

import Foundation
import PaperReaderCore

#if canImport(XCTest)
import XCTest

final class ChatSessionAutoTitleTests: XCTestCase {
    func testPolicyDetectsDefaultAndLegacyDefaultTitles() {
        XCTAssertTrue(ChatSessionTitlePolicy.isDefaultTitle(""))
        XCTAssertTrue(ChatSessionTitlePolicy.isDefaultTitle("  "))
        XCTAssertTrue(ChatSessionTitlePolicy.isDefaultTitle("新对话"))
        XCTAssertTrue(ChatSessionTitlePolicy.isDefaultTitle("Chat about AutoScientists: Self-Organizing Agent Teams"))
        XCTAssertTrue(ChatSessionTitlePolicy.isDefaultTitle("项目对话：Agent 研究"))
        XCTAssertTrue(ChatSessionTitlePolicy.isLegacyDefaultTitle("Chat about Paper"))
        XCTAssertTrue(ChatSessionTitlePolicy.isLegacyDefaultTitle("项目对话：测试"))
        XCTAssertFalse(ChatSessionTitlePolicy.isLegacyDefaultTitle("新对话"))
        XCTAssertFalse(ChatSessionTitlePolicy.isDefaultTitle("公式渲染错误修复"))
        XCTAssertFalse(ChatSessionTitlePolicy.isDefaultTitle("Experiment Ablation Analysis"))
    }

    func testPolicySanitizesThinkBlocksPrefixesQuotesAndPunctuation() {
        let raw = """
        <think>先分析一下用户问题</think>
        标题：「对话界面显示错误修复。」
        这是第二行补充说明
        """
        XCTAssertEqual(ChatSessionTitlePolicy.sanitize(raw), "对话界面显示错误修复")

        XCTAssertEqual(
            ChatSessionTitlePolicy.sanitize("1. **公式渲染错误修复！**"),
            "公式渲染错误修复"
        )
        XCTAssertEqual(
            ChatSessionTitlePolicy.sanitize("Title: \"Transformer Attention Mechanism Comparison.\""),
            "Transformer Attention Mechanism"
        )
        XCTAssertNil(ChatSessionTitlePolicy.sanitize("新对话"))
        XCTAssertNil(ChatSessionTitlePolicy.sanitize("   "))
    }

    func testPolicyFallbackTitleStripsMentionsPolitePrefixesAndHandlesImageOnly() {
        let mentionMsg = ChatMessage(
            id: "m1",
            sessionID: "s1",
            role: .user,
            content: "$方法与公式推导 @read_paper_pages 请帮我解释第3页的注意力公式？并且对比基线",
            createdAt: Date()
        )
        XCTAssertEqual(
            ChatSessionTitlePolicy.fallbackTitle(from: [mentionMsg]),
            "解释第3页的注意力公式"
        )

        let imageOnlyUser = ChatMessage(
            id: "m2",
            sessionID: "s1",
            role: .user,
            content: "请结合附带的论文截图回答或解释关键信息。",
            attachments: [ChatMessageAttachment(relativePath: "img.png", mimeType: "image/png")],
            createdAt: Date()
        )
        let imageAssistant = ChatMessage(
            id: "m3",
            sessionID: "s1",
            role: .assistant,
            content: "### 图 2 系统架构拆解\n该架构包含三个模块。",
            createdAt: Date()
        )
        XCTAssertEqual(
            ChatSessionTitlePolicy.fallbackTitle(from: [imageOnlyUser, imageAssistant]),
            "图 2 系统架构拆解"
        )
        XCTAssertEqual(
            ChatSessionTitlePolicy.fallbackTitle(from: [imageOnlyUser]),
            "论文截图问答"
        )
    }

    func testGenerateTitleUsesLLMWithThinkingDisabledAndPreservesUpdatedAt() async throws {
        let (db, url) = try makeTemporaryDatabase()
        defer { try? FileManager.default.removeItem(at: url) }

        let paperRepo = SQLitePaperRepository(database: db)
        let chatRepo = SQLiteChatRepository(database: db)
        let paper = makePaper(id: "paper-auto-title")
        try await paperRepo.insert(paper)

        let originalUpdatedAt = Date(timeIntervalSince1970: 1_765_000_000)
        let session = ChatSession(
            id: "session-1",
            paperID: paper.id,
            title: ChatSessionTitlePolicy.defaultTitle,
            createdAt: originalUpdatedAt,
            updatedAt: originalUpdatedAt
        )
        try await chatRepo.createSession(session)

        let messages = [
            ChatMessage(id: "u1", sessionID: session.id, role: .user, content: "请分析这篇论文的消融实验设计有哪些缺陷？", createdAt: originalUpdatedAt),
            ChatMessage(id: "a1", sessionID: session.id, role: .assistant, content: "消融实验缺少对多智能体通信成本的单独隔离。", createdAt: originalUpdatedAt.addingTimeInterval(2))
        ]
        for msg in messages {
            try await chatRepo.appendMessage(msg)
        }
        let persistedBeforeTitle = try await chatRepo.findSession(id: session.id)
        let timestampBeforeTitle = try XCTUnwrap(persistedBeforeTitle?.updatedAt)

        let gateway = RecordingTitleLLMGateway(mode: .success("标题：《消融实验设计缺陷分析。》"))
        let useCase = GenerateChatSessionTitleUseCase(chatRepository: chatRepo, llmGateway: gateway)

        let generated = await useCase.executeIfNeeded(
            session: session,
            messages: messages,
            preferredModelProfileID: "profile-1"
        )

        XCTAssertEqual(generated, "消融实验设计缺陷分析")
        let recorded = await gateway.lastRequest()
        XCTAssertEqual(recorded?.thinkingEnabled, false)
        XCTAssertEqual(recorded?.modelProfileID, "profile-1")

        let persistedAfterTitle = try await chatRepo.findSession(id: session.id)
        XCTAssertEqual(persistedAfterTitle?.title, "消融实验设计缺陷分析")
        XCTAssertEqual(
            persistedAfterTitle?.updatedAt.timeIntervalSince1970 ?? 0,
            timestampBeforeTitle.timeIntervalSince1970,
            accuracy: 0.01
        )
    }

    func testGenerateTitleFallsBackLocallyWhenLLMUnavailable() async throws {
        let (db, url) = try makeTemporaryDatabase()
        defer { try? FileManager.default.removeItem(at: url) }

        let paperRepo = SQLitePaperRepository(database: db)
        let chatRepo = SQLiteChatRepository(database: db)
        let paper = makePaper(id: "paper-fallback")
        try await paperRepo.insert(paper)

        let now = Date()
        let session = ChatSession(
            id: "session-fallback",
            paperID: paper.id,
            title: ChatSessionTitlePolicy.defaultTitle,
            createdAt: now,
            updatedAt: now
        )
        try await chatRepo.createSession(session)
        let messages = [
            ChatMessage(id: "u1", sessionID: session.id, role: .user, content: "请帮我总结这篇论文的核心架构和创新点", createdAt: now),
            ChatMessage(id: "a1", sessionID: session.id, role: .assistant, content: "本文提出自组织多智能体实验框架。", createdAt: now.addingTimeInterval(1))
        ]

        let gateway = RecordingTitleLLMGateway(mode: .missingConfig)
        let useCase = GenerateChatSessionTitleUseCase(chatRepository: chatRepo, llmGateway: gateway)

        let generated = await useCase.executeIfNeeded(session: session, messages: messages)
        XCTAssertEqual(generated, "总结这篇论文的核心架构和创新点")
        let persisted = try await chatRepo.findSession(id: session.id)
        XCTAssertEqual(persisted?.title, "总结这篇论文的核心架构和创新点")
    }

    func testGenerateTitleNeverOverwritesManualRename() async throws {
        let (db, url) = try makeTemporaryDatabase()
        defer { try? FileManager.default.removeItem(at: url) }

        let paperRepo = SQLitePaperRepository(database: db)
        let chatRepo = SQLiteChatRepository(database: db)
        let paper = makePaper(id: "paper-manual")
        try await paperRepo.insert(paper)

        let now = Date()
        let session = ChatSession(
            id: "session-manual",
            paperID: paper.id,
            title: ChatSessionTitlePolicy.defaultTitle,
            createdAt: now,
            updatedAt: now
        )
        try await chatRepo.createSession(session)

        // 模拟模型请求期间用户已手动重命名
        let gateway = RecordingTitleLLMGateway(mode: .hookedSuccess("自动生成标题") {
            try? await chatRepo.renameSession(sessionID: session.id, title: "用户自定义标题")
        })
        let useCase = GenerateChatSessionTitleUseCase(chatRepository: chatRepo, llmGateway: gateway)
        let messages = [
            ChatMessage(id: "u1", sessionID: session.id, role: .user, content: "解释实验指标", createdAt: now),
            ChatMessage(id: "a1", sessionID: session.id, role: .assistant, content: "主要指标为准确率与成本。", createdAt: now.addingTimeInterval(1))
        ]

        let generated = await useCase.executeIfNeeded(session: session, messages: messages)
        XCTAssertNil(generated)
        let persisted = try await chatRepo.findSession(id: session.id)
        XCTAssertEqual(persisted?.title, "用户自定义标题")
    }

    func testBackfillSummarizesLegacyDefaultTitlesAndNormalizesEmptyLegacySessions() async throws {
        let (db, url) = try makeTemporaryDatabase()
        defer { try? FileManager.default.removeItem(at: url) }

        let paperRepo = SQLitePaperRepository(database: db)
        let chatRepo = SQLiteChatRepository(database: db)
        let paper = makePaper(id: "paper-legacy")
        try await paperRepo.insert(paper)

        let t1 = Date(timeIntervalSince1970: 1_765_100_000)
        let t2 = Date(timeIntervalSince1970: 1_765_200_000)
        let legacyWithMessages = ChatSession(
            id: "legacy-1",
            paperID: paper.id,
            title: "Chat about AutoScientists: Self-Organizing Agent Teams",
            createdAt: t1,
            updatedAt: t1
        )
        let legacyEmpty = ChatSession(
            id: "legacy-2",
            paperID: paper.id,
            title: "Chat about AutoScientists: Self-Organizing Agent Teams",
            createdAt: t2,
            updatedAt: t2
        )
        try await chatRepo.createSession(legacyWithMessages)
        try await chatRepo.createSession(legacyEmpty)
        try await chatRepo.appendMessage(ChatMessage(
            id: "lm1",
            sessionID: legacyWithMessages.id,
            role: .user,
            content: "这套多智能体协作流程如何避免实验死循环？",
            createdAt: t1
        ))
        try await chatRepo.appendMessage(ChatMessage(
            id: "lm2",
            sessionID: legacyWithMessages.id,
            role: .assistant,
            content: "通过周期性监督者和预算上限避免死循环。",
            createdAt: t1.addingTimeInterval(3)
        ))

        let gateway = RecordingTitleLLMGateway(mode: .success("多智能体防死循环机制"))
        let useCase = GenerateChatSessionTitleUseCase(chatRepository: chatRepo, llmGateway: gateway)

        let sessions = try await chatRepo.listSessions(for: paper.id, projectID: nil)
        let updated = await useCase.backfillDefaultTitlesIfNeeded(
            sessions: sessions,
            preferredModelProfileID: nil,
            maxCount: 8,
            onTitleUpdated: nil
        )

        XCTAssertEqual(updated[legacyWithMessages.id], "多智能体防死循环机制")
        XCTAssertEqual(updated[legacyEmpty.id], ChatSessionTitlePolicy.defaultTitle)

        let listedAfter = try await chatRepo.listSessions(for: paper.id, projectID: nil)
        XCTAssertEqual(listedAfter.first(where: { $0.id == legacyWithMessages.id })?.title, "多智能体防死循环机制")
        XCTAssertEqual(listedAfter.first(where: { $0.id == legacyEmpty.id })?.title, "新对话")
    }

    private func makeTemporaryDatabase() throws -> (SQLiteDatabase, URL) {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("paperreader-autotitle-\(UUID().uuidString).sqlite")
        let database = try SQLiteDatabase(url: url)
        return (database, url)
    }

    private func makePaper(id: String) -> Paper {
        let now = Date()
        return Paper(
            id: id,
            title: "AutoScientists: Self-Organizing Agent Teams",
            authors: ["Alice"],
            year: 2026,
            venue: "NeurIPS",
            doi: nil,
            abstract: "Abstract",
            tags: [],
            mainAttachmentID: nil,
            createdAt: now,
            updatedAt: now
        )
    }
}

private actor RecordingTitleLLMGateway: LLMGateway {
    enum Mode {
        case success(String)
        case missingConfig
        case hookedSuccess(String, @Sendable () async -> Void)
    }

    private let mode: Mode
    private var capturedRequests: [LLMGatewayRequest] = []

    init(mode: Mode) {
        self.mode = mode
    }

    func lastRequest() -> LLMGatewayRequest? {
        capturedRequests.last
    }

    func complete(request: LLMGatewayRequest) async throws -> LLMResponse {
        capturedRequests.append(request)
        switch mode {
        case .success(let content):
            return LLMResponse(content: content, finishReason: "stop")
        case .missingConfig:
            return LLMResponse(
                content: DefaultLLMGateway.missingAPIConfigurationMessage,
                finishReason: "missing_api_configuration"
            )
        case .hookedSuccess(let content, let hook):
            await hook()
            return LLMResponse(content: content, finishReason: "stop")
        }
    }

    func stream(request: LLMGatewayRequest) async throws -> LLMStream {
        let response = try await complete(request: request)
        return LLMStream { continuation in
            continuation.yield(.completed(response))
            continuation.finish()
        }
    }
}
#endif
