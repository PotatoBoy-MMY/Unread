//
//  ChatContextTrace.swift
//  PaperReaderCore
//
//  作用：定义每次 AI 回答时上下文裁剪、来源引用与 Agent 工具调用轨迹的可追踪快照模型。
//  运行：由 ContextComposer 与 SendChatMessageUseCase 生成，持久化到 ChatMessage.contextTraceJSON 并展示于对话面板。
//  输入：ComposedContext、工具调用步骤 AgentToolStep 列表。
//  输出：ChatContextTrace、AgentToolStep 与可读引用列表 citationEntries。
//  注意事项：对 toolSteps 采用 decodeIfPresent 向后兼容历史 SQLite JSON 记录；仅 isUserVisibleCitation 为 true 的来源展示在引用徽章中。
//

import Foundation

public enum AgentToolStepStatus: String, Codable, Equatable, Sendable {
    case running
    case succeeded
    case failed
}

public struct AgentToolStep: Identifiable, Codable, Equatable, Sendable {
    public let id: String
    public let toolCallID: String
    public let toolName: String
    public let displayTitle: String
    public let argumentsSummary: String
    public let status: AgentToolStepStatus
    public let resultPreview: String?
    public let errorMessage: String?
    public let durationMilliseconds: Int?
    public let isExternalMCP: Bool

    public init(
        id: String? = nil,
        toolCallID: String,
        toolName: String,
        displayTitle: String? = nil,
        argumentsSummary: String = "",
        status: AgentToolStepStatus,
        resultPreview: String? = nil,
        errorMessage: String? = nil,
        durationMilliseconds: Int? = nil,
        isExternalMCP: Bool = false
    ) {
        self.id = id ?? toolCallID
        self.toolCallID = toolCallID
        self.toolName = toolName
        self.displayTitle = displayTitle ?? Self.displayTitle(for: toolName)
        self.argumentsSummary = argumentsSummary
        self.status = status
        self.resultPreview = resultPreview
        self.errorMessage = errorMessage
        self.durationMilliseconds = durationMilliseconds
        self.isExternalMCP = isExternalMCP
    }

    public static func displayTitle(for toolName: String) -> String {
        switch toolName {
        case "search_paper_text":
            return "搜索论文正文"
        case "read_paper_pages":
            return "阅读论文页面"
        case "get_paper_outline":
            return "获取论文目录"
        case "get_paper_notes_and_annotations":
            return "读取笔记与批注"
        case "search_library_papers":
            return "检索本地论文库"
        case "get_project_outline":
            return "读取项目概览"
        case "analyze_current_visual":
            return "视觉分析图像"
        default:
            return "外部工具：\(toolName)"
        }
    }

    public static func runningProgressText(for toolName: String, arguments: [String: LLMJSONValue]) -> String {
        switch toolName {
        case "search_paper_text":
            if let query = arguments["query"]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines),
               !query.isEmpty {
                return "正在检索「\(String(query.prefix(18)))」"
            }
            return "正在搜索论文正文"
        case "read_paper_pages":
            if let start = arguments["start_page"]?.intValue {
                let end = arguments["end_page"]?.intValue ?? start
                if start == end {
                    return "正在阅读第 \(start) 页"
                }
                return "正在阅读第 \(start)-\(end) 页"
            }
            return "正在阅读论文页面"
        case "get_paper_outline":
            return "正在获取论文目录"
        case "get_paper_notes_and_annotations":
            return "正在读取笔记与批注"
        case "search_library_papers":
            return "正在检索本地论文库"
        case "get_project_outline":
            return "正在读取项目概览"
        case "analyze_current_visual":
            return "正在分析视觉内容"
        default:
            return "正在调用 \(toolName)"
        }
    }

    public static func isBuiltInToolName(_ toolName: String) -> Bool {
        switch toolName {
        case "search_paper_text",
             "read_paper_pages",
             "get_paper_outline",
             "get_paper_notes_and_annotations",
             "search_library_papers",
             "get_project_outline",
             "analyze_current_visual":
            return true
        default:
            return false
        }
    }

    public static func summarizeArguments(_ arguments: [String: LLMJSONValue]) -> String {
        guard !arguments.isEmpty else {
            return ""
        }
        let orderedKeys = arguments.keys.sorted()
        let parts = orderedKeys.prefix(3).compactMap { key -> String? in
            guard let value = arguments[key], value != .null else {
                return nil
            }
            let rendered: String
            switch value {
            case .string(let s):
                let trimmed = s.trimmingCharacters(in: .whitespacesAndNewlines)
                rendered = trimmed.count > 28 ? "\(trimmed.prefix(28))…" : trimmed
            case .number(let n):
                rendered = n.rounded(.towardZero) == n ? String(Int(n)) : String(n)
            case .bool(let b):
                rendered = b ? "true" : "false"
            case .array(let arr):
                rendered = "[\(arr.count)]"
            case .object(let obj):
                rendered = "{\(obj.count)}"
            case .null:
                return nil
            }
            return "\(key): \(rendered)"
        }
        return parts.joined(separator: " · ")
    }
}

public struct ChatContextTrace: Codable, Equatable, Sendable {
    public let contextWindowTokens: Int
    public let inputTokenBudget: Int
    public let reservedResponseTokens: Int
    public let totalInputTokens: Int
    public let entries: [ChatContextTraceEntry]
    public let toolSteps: [AgentToolStep]

    private enum CodingKeys: String, CodingKey {
        case contextWindowTokens
        case inputTokenBudget
        case reservedResponseTokens
        case totalInputTokens
        case entries
        case toolSteps
    }

    public init(
        contextWindowTokens: Int,
        inputTokenBudget: Int,
        reservedResponseTokens: Int,
        totalInputTokens: Int,
        entries: [ChatContextTraceEntry],
        toolSteps: [AgentToolStep] = []
    ) {
        self.contextWindowTokens = contextWindowTokens
        self.inputTokenBudget = inputTokenBudget
        self.reservedResponseTokens = reservedResponseTokens
        self.totalInputTokens = totalInputTokens
        self.entries = entries
        self.toolSteps = toolSteps
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        contextWindowTokens = try container.decode(Int.self, forKey: .contextWindowTokens)
        inputTokenBudget = try container.decode(Int.self, forKey: .inputTokenBudget)
        reservedResponseTokens = try container.decode(Int.self, forKey: .reservedResponseTokens)
        totalInputTokens = try container.decode(Int.self, forKey: .totalInputTokens)
        entries = try container.decode([ChatContextTraceEntry].self, forKey: .entries)
        toolSteps = try container.decodeIfPresent([AgentToolStep].self, forKey: .toolSteps) ?? []
    }

    public init(composition: ComposedContext) {
        self.init(
            contextWindowTokens: composition.budget.contextWindowTokens,
            inputTokenBudget: composition.budget.inputTokenBudget,
            reservedResponseTokens: composition.budget.reservedResponseTokens,
            totalInputTokens: composition.totalInputTokens,
            entries: composition.entries.map(ChatContextTraceEntry.init(entry:)),
            toolSteps: []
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

/// 仅记录实际发送片段的短摘录。编号在单条回答内有效，无法凭模型输出构造文件路径。
public struct ChatEvidence: Codable, Equatable, Sendable {
    public let number: Int
    public let excerpt: String

    public init(number: Int, excerpt: String) {
        self.number = number
        self.excerpt = String(excerpt.trimmingCharacters(in: .whitespacesAndNewlines).prefix(280))
    }

    public var marker: String { "【S\(number)】" }

    init?(marker: String?, excerpt: String) {
        guard let marker, marker.hasPrefix("【S"), marker.hasSuffix("】"),
              let number = Int(marker.dropFirst(2).dropLast()), number > 0, !excerpt.isEmpty else { return nil }
        self.init(number: number, excerpt: excerpt)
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
    public let evidence: ChatEvidence?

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
        usedTokens: Int,
        evidence: ChatEvidence? = nil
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
        self.evidence = evidence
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
            usedTokens: entry.usedTokens,
            evidence: entry.evidence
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
