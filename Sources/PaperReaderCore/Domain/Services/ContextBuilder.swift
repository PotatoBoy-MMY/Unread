//
//  ContextBuilder.swift
//  PaperReaderCore
//
//  作用：定义 AI 对话上下文构建协议、来源类型（ContextSourceType）、Token 预算分配与检索裁剪策略。
//  运行：由 DefaultContextBuilder、ContextComposer 及 SendChatMessageUseCase 共同遵循。
//  输入：ContextBuildRequest 与候选 ContextSource 列表。
//  输出：ContextBudget、ComposedContext 与最终的 LLMContext。
//  注意事项：新增 ContextSourceType 时需同步更新 priority、allocations 与 ChatContextTrace 中的可见性映射。
//

import Foundation

public struct ContextBuildRequest: Sendable {
    public let session: ChatSession
    public let userMessage: ChatMessage
    public let recentMessages: [ChatMessage]
    public let contextRefs: [ContextReference]
    public let currentPage: Int
    public let currentAttachmentID: String?
    public let projectID: String?
    public let modelProfile: ModelProfile?
    public let automaticContextEnabled: Bool
    public let includeStoredSummaries: Bool

    public init(
        session: ChatSession,
        userMessage: ChatMessage,
        recentMessages: [ChatMessage],
        contextRefs: [ContextReference],
        currentPage: Int,
        currentAttachmentID: String? = nil,
        projectID: String?,
        modelProfile: ModelProfile?,
        automaticContextEnabled: Bool = true,
        includeStoredSummaries: Bool = true
    ) {
        self.session = session
        self.userMessage = userMessage
        self.recentMessages = recentMessages
        self.contextRefs = contextRefs
        self.currentPage = userMessage.projectTurn?.current?.pageIndex ?? currentPage
        self.currentAttachmentID = userMessage.projectTurn?.current?.attachmentID ?? currentAttachmentID
        self.projectID = projectID
        self.modelProfile = modelProfile
        self.automaticContextEnabled = automaticContextEnabled && userMessage.projectTurn?.scope != .selectionsOnly
        self.includeStoredSummaries = includeStoredSummaries
    }
}

public enum ContextSourceType: String, Codable, CaseIterable, Hashable, Sendable {
    case systemInstruction
    case paperSummary
    case projectDescription
    case projectSummary
    case projectNote
    case projectPaper
    case paperAnnotations
    case currentSelection
    case currentPageNearbyText
    case retrievedPaperChunk
    case toolResult
    case conversationHistory
    case conversationSummary

    public var displayName: String {
        switch self {
        case .systemInstruction:
            return "系统指令"
        case .paperSummary:
            return "当前论文"
        case .projectDescription:
            return "项目描述"
        case .projectSummary:
            return "项目长期摘要"
        case .projectNote:
            return "项目笔记"
        case .projectPaper:
            return "项目论文"
        case .paperAnnotations:
            return "论文高亮与批注"
        case .currentSelection:
            return "当前选区"
        case .currentPageNearbyText:
            return "当前页附近文本"
        case .retrievedPaperChunk:
            return "检索片段"
        case .toolResult:
            return "工具检索结果"
        case .conversationHistory:
            return "最近对话"
        case .conversationSummary:
            return "会话摘要"
        }
    }

    public var priority: Int {
        switch self {
        case .systemInstruction:
            return 100
        case .paperSummary:
            return 95
        case .currentSelection:
            return 90
        case .retrievedPaperChunk:
            return 80
        case .paperAnnotations:
            return 78
        case .toolResult:
            return 75
        case .projectNote:
            return 70
        case .projectSummary:
            return 68
        case .currentPageNearbyText:
            return 60
        case .projectPaper:
            return 50
        case .projectDescription:
            return 45
        case .conversationSummary:
            return 40
        case .conversationHistory:
            return 30
        }
    }
}

public struct ContextBudget: Equatable, Sendable {
    public static let conservativeDefaultContextWindowTokens = 16_000

    public let contextWindowTokens: Int
    public let reservedResponseTokens: Int
    public let inputTokenBudget: Int
    public let allocations: [ContextSourceType: Int]

    public init(
        contextWindowTokens: Int,
        reservedResponseTokens: Int,
        inputTokenBudget: Int,
        allocations: [ContextSourceType: Int]
    ) {
        let clampedContextWindow = Self.clampedContextWindowTokens(contextWindowTokens)
        self.contextWindowTokens = clampedContextWindow
        self.reservedResponseTokens = min(max(0, reservedResponseTokens), clampedContextWindow)
        self.inputTokenBudget = min(max(128, inputTokenBudget), clampedContextWindow)
        self.allocations = allocations.mapValues { min(max(0, $0), clampedContextWindow) }
    }

    public static func estimatedTokens(for text: String) -> Int {
        var asciiScalars = 0
        var nonASCIIScalars = 0
        for scalar in text.unicodeScalars {
            if scalar.value < 128 {
                asciiScalars += 1
            } else {
                nonASCIIScalars += 1
            }
        }
        return max(1, ((asciiScalars + 3) / 4) + nonASCIIScalars)
    }

    public static func truncatedText(_ text: String, tokenLimit: Int, suffix: String) -> String {
        guard estimatedTokens(for: text) > tokenLimit else {
            return text
        }
        let safeLimit = max(1, tokenLimit)
        var lowerBound = 0
        var upperBound = text.count
        var bestEndIndex = text.startIndex

        while lowerBound <= upperBound {
            let midpoint = (lowerBound + upperBound) / 2
            let endIndex = text.index(text.startIndex, offsetBy: midpoint)
            let candidate = String(text[..<endIndex])
            if estimatedTokens(for: candidate) <= safeLimit {
                bestEndIndex = endIndex
                lowerBound = midpoint + 1
            } else {
                upperBound = midpoint - 1
            }
        }

        let result = String(text[..<bestEndIndex])
        return result.isEmpty ? suffix : "\(result)\(suffix)"
    }

    public static func `default`(
        modelProfile: ModelProfile?,
        userMessage: String
    ) -> ContextBudget {
        let contextWindow = clampedContextWindowTokens(
            modelProfile?.effectiveContextWindowTokens ?? conservativeDefaultContextWindowTokens
        )
        let estimatedResponse = min(2_048, max(512, contextWindow / 5))
        let reservedResponse = min(estimatedResponse, max(512, contextWindow / 2))
        let userTokens = estimatedTokens(for: userMessage)
        let inputBudget = max(128, contextWindow - reservedResponse - userTokens - 128)

        return ContextBudget(
            contextWindowTokens: contextWindow,
            reservedResponseTokens: reservedResponse,
            inputTokenBudget: inputBudget,
            allocations: [
                .systemInstruction: max(96, inputBudget * 8 / 100),
                .paperSummary: max(128, inputBudget * 8 / 100),
                .projectDescription: max(64, inputBudget * 5 / 100),
                .projectSummary: max(128, inputBudget * 10 / 100),
                .projectNote: max(128, inputBudget * 12 / 100),
                .projectPaper: max(128, inputBudget * 10 / 100),
                .paperAnnotations: max(96, inputBudget * 8 / 100),
                .currentSelection: max(256, inputBudget * 16 / 100),
                .currentPageNearbyText: max(128, inputBudget * 10 / 100),
                .retrievedPaperChunk: min(1_200, max(256, inputBudget * 12 / 100)),
                .toolResult: max(1_024, inputBudget * 22 / 100),
                .conversationHistory: max(128, inputBudget * 18 / 100),
                .conversationSummary: max(128, inputBudget * 10 / 100)
            ]
        )
    }

    public func tokenLimit(for sourceType: ContextSourceType) -> Int {
        allocations[sourceType] ?? inputTokenBudget
    }

    func forProjectTurn(_ turn: ProjectTurnContext?, policy: ContextRetrievalPolicy) -> ContextBudget {
        guard let turn else { return self }
        var limits = allocations
        limits[.currentSelection] = max(256, inputTokenBudget * (turn.scope == .selectionsOnly ? 85 : 32) / 100)
        limits[.retrievedPaperChunk] = min(policy.maxPrefetchedTokens, max(256, inputTokenBudget / 4))
        return ContextBudget(
            contextWindowTokens: contextWindowTokens, reservedResponseTokens: reservedResponseTokens,
            inputTokenBudget: inputTokenBudget, allocations: limits
        )
    }

    private static func clampedContextWindowTokens(_ tokens: Int) -> Int {
        min(ModelProfile.maximumContextWindowTokens, max(512, tokens))
    }
}

public struct ContextRetrievalPolicy: Equatable, Sendable {
    public static let balanced = ContextRetrievalPolicy()
    /// 项目先按问题检索全部文件，预算只限制实际送入模型的片段。
    public static let project = ContextRetrievalPolicy(
        maxPrefetchedChunks: 8, relativeScoreFloor: 0.35, maxPrefetchedTokens: 3_600
    )
    public static let defaultMinimumPrefetchScore = 0.011

    public let maxPrefetchedChunks: Int
    public let minimumPrefetchScore: Double
    public let relativeScoreFloor: Double
    public let maxPrefetchedTokens: Int
    public let maxProjectPapers: Int

    public init(
        maxPrefetchedChunks: Int = 3,
        minimumPrefetchScore: Double = Self.defaultMinimumPrefetchScore,
        relativeScoreFloor: Double = 0.65,
        maxPrefetchedTokens: Int = 1_200,
        maxProjectPapers: Int = 6
    ) {
        self.maxPrefetchedChunks = max(0, maxPrefetchedChunks)
        self.minimumPrefetchScore = max(0, minimumPrefetchScore)
        self.relativeScoreFloor = min(1, max(0, relativeScoreFloor))
        self.maxPrefetchedTokens = max(0, maxPrefetchedTokens)
        self.maxProjectPapers = max(0, maxProjectPapers)
    }

    public func candidateLimit(for budget: ContextBudget) -> Int {
        guard maxPrefetchedChunks > 0, maxPrefetchedTokens(for: budget) > 0 else {
            return 0
        }
        return min(40, maxPrefetchedChunks * 4)
    }

    public func maxPrefetchedTokens(for budget: ContextBudget) -> Int {
        min(maxPrefetchedTokens, budget.tokenLimit(for: .retrievedPaperChunk))
    }

    public func prefetchedResults(
        from results: [RetrievedPaperTextChunk],
        budget: ContextBudget,
        diversify: Bool = false
    ) -> [RetrievedPaperTextChunk] {
        let tokenLimit = maxPrefetchedTokens(for: budget)
        guard maxPrefetchedChunks > 0, tokenLimit > 0 else {
            return []
        }
        let eligibleResults = results.filter { $0.score > minimumPrefetchScore }
        guard let bestScore = eligibleResults.first?.score else {
            return []
        }
        let scoreFloor = bestScore * relativeScoreFloor
        var seen = Set<PrefetchedResultKey>()
        var usedTokens = 0
        var selected: [RetrievedPaperTextChunk] = []

        var candidates = eligibleResults.filter { $0.score >= scoreFloor }
        if diversify {
            var documents = Set<String>()
            var repeats = [RetrievedPaperTextChunk]()
            let first = candidates.filter { result in
                if documents.insert(result.chunk.attachmentID).inserted { return true }
                repeats.append(result)
                return false
            }
            candidates = first + repeats
        }
        for result in candidates {
            let key = PrefetchedResultKey(result: result)
            guard seen.insert(key).inserted else {
                continue
            }
            if diversify {
                // 每份材料先保留一个代表片段，随后由 ContextComposer 统一分配并记录裁剪。
                selected.append(result)
                if selected.count == maxPrefetchedChunks { break }
                continue
            }
            let tokens = ContextBudget.estimatedTokens(for: result.chunk.text)
            if usedTokens + tokens > tokenLimit {
                if selected.isEmpty {
                    selected.append(result)
                }
                break
            }
            selected.append(result)
            usedTokens += tokens
            guard selected.count < maxPrefetchedChunks else {
                break
            }
        }

        return selected
    }
}

private struct PrefetchedResultKey: Hashable {
    let paperID: String
    let attachmentID: String
    let pageStart: Int
    let pageEnd: Int

    init(result: RetrievedPaperTextChunk) {
        self.paperID = result.paper.id
        self.attachmentID = result.chunk.attachmentID
        self.pageStart = result.chunk.pageStart
        self.pageEnd = result.chunk.pageEnd
    }
}

public enum ContextSourceDecision: String, Codable, Equatable, Sendable {
    case included
    case truncated
    case dropped
}

public struct ContextSource: Identifiable, Equatable, Sendable {
    public let id: String
    public let type: ContextSourceType
    public let title: String
    public let content: String
    public let paperID: String?
    public let attachmentID: String?
    public let paperTitle: String?
    public let pageStart: Int?
    public let pageEnd: Int?
    public let score: Double?
    public let createdOrder: Int

    public init(
        id: String = UUID().uuidString,
        type: ContextSourceType,
        title: String,
        content: String,
        paperID: String? = nil,
        attachmentID: String? = nil,
        paperTitle: String? = nil,
        pageStart: Int? = nil,
        pageEnd: Int? = nil,
        score: Double? = nil,
        createdOrder: Int = 0
    ) {
        self.id = id
        self.type = type
        self.title = title
        self.content = content
        self.paperID = paperID
        self.attachmentID = attachmentID
        self.paperTitle = paperTitle
        self.pageStart = pageStart
        self.pageEnd = pageEnd
        self.score = score
        self.createdOrder = createdOrder
    }

    public var tokenEstimate: Int {
        ContextBudget.estimatedTokens(for: content)
    }
}

public struct ContextCompositionEntry: Equatable, Sendable {
    public let sourceID: String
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
    public var evidence: ChatEvidence?

    public init(
        sourceID: String,
        sourceType: ContextSourceType,
        title: String,
        paperID: String? = nil,
        attachmentID: String? = nil,
        paperTitle: String? = nil,
        pageStart: Int? = nil,
        pageEnd: Int? = nil,
        score: Double? = nil,
        decision: ContextSourceDecision,
        reason: String,
        originalTokens: Int,
        usedTokens: Int,
        evidence: ChatEvidence? = nil
    ) {
        self.sourceID = sourceID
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
        self.evidence = evidence
    }
}

public struct ComposedContext: Equatable, Sendable {
    public let messages: [LLMMessage]
    public let budget: ContextBudget
    public let entries: [ContextCompositionEntry]
    public let totalInputTokens: Int

    public init(
        messages: [LLMMessage],
        budget: ContextBudget,
        entries: [ContextCompositionEntry],
        totalInputTokens: Int
    ) {
        self.messages = messages
        self.budget = budget
        self.entries = entries
        self.totalInputTokens = totalInputTokens
    }
}

public struct LLMContext: Equatable, Sendable {
    public let messages: [LLMMessage]
    public let contextRefs: [ContextReference]
    public let composition: ComposedContext?
    /// 历史中含失效来源或本轮禁用历史时，后台摘要也必须遵守同一限制。
    public let allowsMemoryUpdate: Bool

    public init(
        messages: [LLMMessage],
        contextRefs: [ContextReference],
        composition: ComposedContext? = nil,
        allowsMemoryUpdate: Bool = true
    ) {
        self.messages = messages
        self.contextRefs = contextRefs
        self.composition = composition
        self.allowsMemoryUpdate = allowsMemoryUpdate
    }
}

public protocol ContextBuilder: Sendable {
    func buildContext(request: ContextBuildRequest) async throws -> LLMContext
}
