import Foundation

public struct ContextComposer: Sendable {
    private let minimumTruncatedTokens: Int

    public init(minimumTruncatedTokens: Int = 48) {
        self.minimumTruncatedTokens = max(16, minimumTruncatedTokens)
    }

    public func compose(
        sources: [ContextSource],
        recentMessages: [ChatMessage],
        userMessage: ChatMessage,
        contextRefs: [ContextReference],
        modelProfile: ModelProfile?,
        budget explicitBudget: ContextBudget? = nil
    ) -> ComposedContext {
        let budget = explicitBudget ?? ContextBudget.default(
            modelProfile: modelProfile,
            userMessage: userMessage.content
        )
        var remainingInputTokens = budget.inputTokenBudget
        var remainingByType = Dictionary(
            uniqueKeysWithValues: ContextSourceType.allCases.map { ($0, budget.tokenLimit(for: $0)) }
        )
        var entries: [ContextCompositionEntry] = []
        var systemSections: [String] = []
        var userContextSections: [String] = []
        var reservedHistoryTokens = reservedConversationHistoryTokens(
            recentMessages: recentMessages,
            remainingInputTokens: remainingInputTokens,
            historyTokenLimit: remainingByType[.conversationHistory] ?? budget.tokenLimit(for: .conversationHistory)
        )

        let orderedSources = sources
            .filter { !$0.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            .sorted { lhs, rhs in
                if lhs.type.priority == rhs.type.priority {
                    return lhs.createdOrder < rhs.createdOrder
                }
                return lhs.type.priority > rhs.type.priority
            }

        for source in orderedSources {
            let sourceInputTokens = source.type == .conversationHistory
                ? remainingInputTokens
                : max(0, remainingInputTokens - reservedHistoryTokens)
            let result = composeSource(
                source,
                remainingInputTokens: sourceInputTokens,
                remainingTypeTokens: remainingByType[source.type] ?? budget.inputTokenBudget
            )
            entries.append(result.entry)

            guard let renderedSection = result.renderedSection else {
                continue
            }
            if source.type == .currentSelection {
                userContextSections.append(renderedSection)
            } else {
                systemSections.append(renderedSection)
            }
            remainingInputTokens = max(0, remainingInputTokens - result.entry.usedTokens)
            remainingByType[source.type] = max(0, (remainingByType[source.type] ?? 0) - result.entry.usedTokens)
            reservedHistoryTokens = min(reservedHistoryTokens, remainingInputTokens)
        }

        let historyResult = composeHistory(
            recentMessages: recentMessages,
            remainingInputTokens: remainingInputTokens,
            remainingHistoryTokens: remainingByType[.conversationHistory] ?? budget.tokenLimit(for: .conversationHistory)
        )
        entries.append(contentsOf: historyResult.entries)
        remainingInputTokens = max(0, remainingInputTokens - historyResult.usedTokens)

        if !entries.isEmpty {
            let trace = traceSummary(entries: entries, budget: budget)
            let traceTokens = ContextBudget.estimatedTokens(for: trace)
            if traceTokens <= remainingInputTokens {
                systemSections.append(trace)
                remainingInputTokens = max(0, remainingInputTokens - traceTokens)
            } else if remainingInputTokens >= minimumTruncatedTokens {
                let truncatedTrace = truncatedText(trace, tokenLimit: remainingInputTokens)
                systemSections.append(truncatedTrace)
                remainingInputTokens = max(0, remainingInputTokens - ContextBudget.estimatedTokens(for: truncatedTrace))
            }
        }

        var messages = [LLMMessage(role: .system, content: systemSections.joined(separator: "\n\n"))]
        messages.append(contentsOf: historyResult.messages)
        messages.append(LLMMessage(
            role: .user,
            content: userMessageContent(userMessage.content, explicitContextSections: userContextSections)
        ))

        let totalInputTokens = budget.inputTokenBudget - remainingInputTokens
            + ContextBudget.estimatedTokens(for: userMessage.content)

        return ComposedContext(
            messages: messages,
            budget: budget,
            entries: entries,
            totalInputTokens: totalInputTokens
        )
    }

    private func composeSource(
        _ source: ContextSource,
        remainingInputTokens: Int,
        remainingTypeTokens: Int
    ) -> SourceComposeResult {
        let originalTokens = source.tokenEstimate
        let allowedTokens = min(remainingInputTokens, remainingTypeTokens)
        guard allowedTokens > 0 else {
            return SourceComposeResult(
                renderedSection: nil,
                entry: entry(
                    for: source,
                    decision: .dropped,
                    reason: "global or category budget exhausted",
                    originalTokens: originalTokens,
                    usedTokens: 0
                )
            )
        }

        if originalTokens <= allowedTokens {
            return SourceComposeResult(
                renderedSection: render(source: source, content: source.content),
                entry: entry(
                    for: source,
                    decision: .included,
                    reason: "within \(source.type.displayName) budget",
                    originalTokens: originalTokens,
                    usedTokens: originalTokens
                )
            )
        }

        guard allowedTokens >= minimumTruncatedTokens else {
            return SourceComposeResult(
                renderedSection: nil,
                entry: entry(
                    for: source,
                    decision: .dropped,
                    reason: "only \(allowedTokens) tokens remained for \(source.type.displayName)",
                    originalTokens: originalTokens,
                    usedTokens: 0
                )
            )
        }

        let truncated = truncatedText(source.content, tokenLimit: allowedTokens)
        let usedTokens = ContextBudget.estimatedTokens(for: truncated)
        return SourceComposeResult(
            renderedSection: render(source: source, content: truncated),
            entry: entry(
                for: source,
                decision: .truncated,
                reason: "trimmed to \(allowedTokens) token budget for \(source.type.displayName)",
                originalTokens: originalTokens,
                usedTokens: usedTokens
            )
        )
    }

    private func reservedConversationHistoryTokens(
        recentMessages: [ChatMessage],
        remainingInputTokens: Int,
        historyTokenLimit: Int
    ) -> Int {
        guard recentMessages.contains(where: { $0.role == .user || $0.role == .assistant }) else {
            return 0
        }
        return min(remainingInputTokens, max(0, historyTokenLimit))
    }

    private func composeHistory(
        recentMessages: [ChatMessage],
        remainingInputTokens: Int,
        remainingHistoryTokens: Int
    ) -> HistoryComposeResult {
        let candidates = recentMessages.filter { $0.role == .user || $0.role == .assistant }
        var remaining = min(remainingInputTokens, remainingHistoryTokens)
        var messages: [LLMMessage] = []
        var entries: [ContextCompositionEntry] = []

        for message in candidates.reversed() {
            let originalTokens = ContextBudget.estimatedTokens(for: message.content)
            let sourceID = "history:\(message.id)"
            let title = message.role == .assistant ? "上一轮助手回复" : "上一轮用户消息"
            guard remaining > 0 else {
                entries.append(historyEntry(
                    sourceID: sourceID,
                    title: title,
                    decision: .dropped,
                    reason: "conversation history budget exhausted",
                    originalTokens: originalTokens,
                    usedTokens: 0
                ))
                continue
            }

            if originalTokens <= remaining {
                messages.insert(LLMMessage(
                    role: message.role == .assistant ? .assistant : .user,
                    content: message.content
                ), at: 0)
                entries.append(historyEntry(
                    sourceID: sourceID,
                    title: title,
                    decision: .included,
                    reason: "within conversation history budget",
                    originalTokens: originalTokens,
                    usedTokens: originalTokens
                ))
                remaining -= originalTokens
                continue
            }

            guard messages.isEmpty, remaining >= minimumTruncatedTokens else {
                entries.append(historyEntry(
                    sourceID: sourceID,
                    title: title,
                    decision: .dropped,
                    reason: "older history exceeded remaining budget",
                    originalTokens: originalTokens,
                    usedTokens: 0
                ))
                continue
            }

            let truncated = truncatedText(message.content, tokenLimit: remaining)
            let usedTokens = ContextBudget.estimatedTokens(for: truncated)
            messages.insert(LLMMessage(
                role: message.role == .assistant ? .assistant : .user,
                content: truncated
            ), at: 0)
            entries.append(historyEntry(
                sourceID: sourceID,
                title: title,
                decision: .truncated,
                reason: "most recent history trimmed to remaining budget",
                originalTokens: originalTokens,
                usedTokens: usedTokens
            ))
            remaining = max(0, remaining - usedTokens)
        }

        return HistoryComposeResult(
            messages: messages,
            entries: entries.reversed(),
            usedTokens: min(remainingInputTokens, remainingHistoryTokens) - remaining
        )
    }

    private func render(source: ContextSource, content: String) -> String {
        var heading = "[\(source.type.displayName)] \(source.title)"
        var details: [String] = []
        if let paperTitle = source.paperTitle {
            details.append("论文：\(paperTitle)")
        }
        if let pageStart = source.pageStart, let pageEnd = source.pageEnd {
            let pageLabel = pageStart == pageEnd
                ? "第 \(pageStart + 1) 页"
                : "第 \(pageStart + 1)-\(pageEnd + 1) 页"
            details.append(pageLabel)
        }
        if let score = source.score {
            details.append("相关度 \(String(format: "%.2f", score))")
        }
        if !details.isEmpty {
            heading += "（\(details.joined(separator: "，"))）"
        }
        return "\(heading)\n\(content)"
    }

    private func traceSummary(entries: [ContextCompositionEntry], budget: ContextBudget) -> String {
        let included = entries.filter { $0.decision == .included }.count
        let truncated = entries.filter { $0.decision == .truncated }.count
        let dropped = entries.filter { $0.decision == .dropped }.count
        let used = entries.reduce(0) { $0 + $1.usedTokens }
        let visibleEntries = entries.filter { $0.decision == .included || $0.decision == .truncated }
        let lines = visibleEntries.prefix(12).map { entry -> String in
            let tokenText = entry.usedTokens > 0
                ? "\(entry.usedTokens)/\(entry.originalTokens) tokens"
                : "0/\(entry.originalTokens) tokens"
            return "- \(entry.sourceType.displayName)：\(entry.title) -> \(entry.decision.rawValue)，\(tokenText)，\(entry.reason)"
        }
        return """
        [上下文组成]
        预算窗口：\(budget.contextWindowTokens) tokens；输入预算：\(budget.inputTokenBudget) tokens；预计已用：\(used) tokens；保留输出：\(budget.reservedResponseTokens) tokens。
        已纳入 \(included) 项，截断 \(truncated) 项，丢弃 \(dropped) 项。
        \(lines.joined(separator: "\n"))
        """
    }

    private func userMessageContent(_ content: String, explicitContextSections: [String]) -> String {
        guard !explicitContextSections.isEmpty else {
            return content
        }

        return """
        [用户显式加入的上下文]
        \(explicitContextSections.joined(separator: "\n\n"))

        [用户问题]
        \(content)
        """
    }

    private func entry(
        for source: ContextSource,
        decision: ContextSourceDecision,
        reason: String,
        originalTokens: Int,
        usedTokens: Int
    ) -> ContextCompositionEntry {
        ContextCompositionEntry(
            sourceID: source.id,
            sourceType: source.type,
            title: source.title,
            paperID: source.paperID,
            attachmentID: source.attachmentID,
            paperTitle: source.paperTitle,
            pageStart: source.pageStart,
            pageEnd: source.pageEnd,
            score: source.score,
            decision: decision,
            reason: reason,
            originalTokens: originalTokens,
            usedTokens: usedTokens
        )
    }

    private func historyEntry(
        sourceID: String,
        title: String,
        decision: ContextSourceDecision,
        reason: String,
        originalTokens: Int,
        usedTokens: Int
    ) -> ContextCompositionEntry {
        ContextCompositionEntry(
            sourceID: sourceID,
            sourceType: .conversationHistory,
            title: title,
            paperID: nil,
            attachmentID: nil,
            decision: decision,
            reason: reason,
            originalTokens: originalTokens,
            usedTokens: usedTokens
        )
    }

    private func truncatedText(_ text: String, tokenLimit: Int) -> String {
        ContextBudget.truncatedText(text, tokenLimit: tokenLimit, suffix: "\n...[因上下文预算截断]")
    }
}

private struct SourceComposeResult {
    let renderedSection: String?
    let entry: ContextCompositionEntry
}

private struct HistoryComposeResult {
    let messages: [LLMMessage]
    let entries: [ContextCompositionEntry]
    let usedTokens: Int
}
