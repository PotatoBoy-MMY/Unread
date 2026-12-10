//
//  ChatContextTrace.swift
//  PaperReaderCore
//
//  作用：定义每次 AI 回答时上下文裁剪与来源引用的可追踪快照模型，便于向用户展示参考依据与跨论文/页码跳转。
//  运行：由 ContextComposer 生成，通过 SendChatMessageUseCase 持久化到 ChatMessage.contextTraceJSON 并展示于对话面板。
//  输入：ComposedContext。
//  输出：ChatContextTrace 与可读引用列表 citationEntries。
//  注意事项：仅 isUserVisibleCitation 为 true 的来源会展示在回答底部的可点击引用徽章中。
//

import Foundation

public struct ChatContextTrace: Codable, Equatable, Sendable {
    public let contextWindowTokens: Int
    public let inputTokenBudget: Int
    public let reservedResponseTokens: Int
    public let totalInputTokens: Int
    public let entries: [ChatContextTraceEntry]

    public init(
        contextWindowTokens: Int,
        inputTokenBudget: Int,
        reservedResponseTokens: Int,
        totalInputTokens: Int,
        entries: [ChatContextTraceEntry]
    ) {
        self.contextWindowTokens = contextWindowTokens
        self.inputTokenBudget = inputTokenBudget
        self.reservedResponseTokens = reservedResponseTokens
        self.totalInputTokens = totalInputTokens
        self.entries = entries
    }

    public init(composition: ComposedContext) {
        self.init(
            contextWindowTokens: composition.budget.contextWindowTokens,
            inputTokenBudget: composition.budget.inputTokenBudget,
            reservedResponseTokens: composition.budget.reservedResponseTokens,
            totalInputTokens: composition.totalInputTokens,
            entries: composition.entries.map(ChatContextTraceEntry.init(entry:))
        )
    }

    public var includedCount: Int {
        entries.filter { $0.decision == .included }.count
    }

    public var truncatedCount: Int {
        entries.filter { $0.decision == .truncated }.count
    }

    public var droppedCount: Int {
        entries.filter { $0.decision == .dropped }.count
    }

    public var citationEntries: [ChatContextTraceEntry] {
        entries.filter { entry in
            (entry.decision == .included || entry.decision == .truncated)
                && entry.sourceType.isUserVisibleCitation
        }
    }
}

public struct ChatContextTraceEntry: Identifiable, Codable, Equatable, Sendable {
    public let id: String
    public let sourceType: ContextSourceType
    public let title: String
    public let paperID: String?
    public let attachmentID: String?
    public let paperTitle: String?
    public let pageStart: Int?
    public let pageEnd: Int?
    public let score: Double?
    public let decision: ContextSourceDecision
    public let reason: String
    public let originalTokens: Int
    public let usedTokens: Int

    public init(
        id: String,
        sourceType: ContextSourceType,
        title: String,
        paperID: String?,
        attachmentID: String?,
        paperTitle: String?,
        pageStart: Int?,
        pageEnd: Int?,
        score: Double?,
        decision: ContextSourceDecision,
        reason: String,
        originalTokens: Int,
        usedTokens: Int
    ) {
        self.id = id
        self.sourceType = sourceType
        self.title = title
        self.paperID = paperID
        self.attachmentID = attachmentID
        self.paperTitle = paperTitle
        self.pageStart = pageStart
        self.pageEnd = pageEnd
        self.score = score
        self.decision = decision
        self.reason = reason
        self.originalTokens = originalTokens
        self.usedTokens = usedTokens
    }

    public init(entry: ContextCompositionEntry) {
        self.init(
            id: entry.sourceID,
            sourceType: entry.sourceType,
            title: entry.title,
            paperID: entry.paperID,
            attachmentID: entry.attachmentID,
            paperTitle: entry.paperTitle,
            pageStart: entry.pageStart,
            pageEnd: entry.pageEnd,
            score: entry.score,
            decision: entry.decision,
            reason: entry.reason,
            originalTokens: entry.originalTokens,
            usedTokens: entry.usedTokens
        )
    }
}

private extension ContextSourceType {
    var isUserVisibleCitation: Bool {
        switch self {
        case .systemInstruction, .conversationHistory:
            return false
        case .paperSummary,
             .projectDescription,
             .projectSummary,
             .projectNote,
             .projectPaper,
             .paperAnnotations,
             .currentSelection,
             .currentPageNearbyText,
             .retrievedPaperChunk,
             .toolResult,
             .conversationSummary:
            return true
        }
    }
}
