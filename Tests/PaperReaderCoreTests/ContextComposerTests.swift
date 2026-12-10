import Foundation
import PaperReaderCore

#if canImport(XCTest)
import XCTest

final class ContextComposerTests: XCTestCase {
    func testComposerDropsLowerPrioritySourcesBeforeSelectionWhenBudgetIsSmall() {
        let composer = ContextComposer(minimumTruncatedTokens: 16)
        let budget = ContextBudget(
            contextWindowTokens: 512,
            reservedResponseTokens: 128,
            inputTokenBudget: 80,
            allocations: [
                .systemInstruction: 24,
                .paperSummary: 24,
                .currentSelection: 32,
                .currentPageNearbyText: 8,
                .projectPaper: 8,
                .retrievedPaperChunk: 24,
                .conversationHistory: 16
            ]
        )
        let userMessage = chatMessage(id: "user-current", role: .user, content: "Explain the selected passage.")

        let composed = composer.compose(
            sources: [
                ContextSource(type: .systemInstruction, title: "Rules", content: "Answer from provided context."),
                ContextSource(type: .currentSelection, title: "Selection", content: repeated("important selection", count: 4)),
                ContextSource(type: .currentPageNearbyText, title: "Nearby Page", content: repeated("nearby page text", count: 16)),
                ContextSource(type: .projectPaper, title: "Related Paper", content: repeated("related paper summary", count: 16))
            ],
            recentMessages: [],
            userMessage: userMessage,
            contextRefs: [],
            modelProfile: nil,
            budget: budget
        )

        XCTAssertEqual(entry(in: composed, type: .currentSelection)?.decision, .included)
        XCTAssertEqual(entry(in: composed, type: .currentPageNearbyText)?.decision, .dropped)
        XCTAssertEqual(entry(in: composed, type: .projectPaper)?.decision, .dropped)
        XCTAssertTrue(composed.messages.last?.content.contains("important selection") == true)
        XCTAssertFalse(composed.messages.first?.content.contains("important selection") == true)
    }

    func testComposerTruncatesLargeRetrievedChunkAndRecordsTrace() {
        let composer = ContextComposer(minimumTruncatedTokens: 16)
        let budget = ContextBudget(
            contextWindowTokens: 768,
            reservedResponseTokens: 128,
            inputTokenBudget: 120,
            allocations: [
                .systemInstruction: 24,
                .retrievedPaperChunk: 32,
                .conversationHistory: 16
            ]
        )
        let userMessage = chatMessage(id: "user-current", role: .user, content: "Where is the algorithm described?")

        let composed = composer.compose(
            sources: [
                ContextSource(type: .systemInstruction, title: "Rules", content: "Answer from provided context."),
                ContextSource(
                    type: .retrievedPaperChunk,
                    title: "Source 1",
                    content: repeated("algorithm evidence", count: 80),
                    paperTitle: "Paper A",
                    pageStart: 3,
                    pageEnd: 4,
                    score: 0.92
                )
            ],
            recentMessages: [],
            userMessage: userMessage,
            contextRefs: [],
            modelProfile: nil,
            budget: budget
        )

        XCTAssertEqual(entry(in: composed, type: .retrievedPaperChunk)?.decision, .truncated)
        XCTAssertTrue(composed.messages.first?.content.contains("[上下文组成]") == true)
        XCTAssertTrue(composed.messages.first?.content.contains("[因上下文预算截断]") == true)
    }

    func testComposerDoesNotRenderDroppedSourceMetadataInSystemPrompt() {
        let composer = ContextComposer(minimumTruncatedTokens: 16)
        let budget = ContextBudget(
            contextWindowTokens: 512,
            reservedResponseTokens: 128,
            inputTokenBudget: 64,
            allocations: [
                .systemInstruction: 24,
                .projectPaper: 0
            ]
        )
        let userMessage = chatMessage(id: "user-current", role: .user, content: "Summarize.")

        let composed = composer.compose(
            sources: [
                ContextSource(type: .systemInstruction, title: "Rules", content: "Answer from provided context."),
                ContextSource(type: .projectPaper, title: "Excluded Secret Source", content: repeated("private metadata", count: 20))
            ],
            recentMessages: [],
            userMessage: userMessage,
            contextRefs: [],
            modelProfile: nil,
            budget: budget
        )

        XCTAssertEqual(entry(in: composed, type: .projectPaper)?.decision, .dropped)
        XCTAssertFalse(composed.messages.first?.content.contains("Excluded Secret Source") == true)
        XCTAssertFalse(composed.messages.first?.content.contains("private metadata") == true)
    }


    func testComposerKeepsMostRecentHistoryWithinHistoryBudget() {
        let composer = ContextComposer(minimumTruncatedTokens: 16)
        let budget = ContextBudget(
            contextWindowTokens: 768,
            reservedResponseTokens: 128,
            inputTokenBudget: 96,
            allocations: [
                .systemInstruction: 24,
                .conversationHistory: 24
            ]
        )
        let older = chatMessage(id: "older", role: .user, content: repeated("old topic", count: 24))
        let newer = chatMessage(id: "newer", role: .assistant, content: "Recent answer that should stay.")
        let userMessage = chatMessage(id: "user-current", role: .user, content: "Continue.")

        let composed = composer.compose(
            sources: [
                ContextSource(type: .systemInstruction, title: "Rules", content: "Answer from provided context.")
            ],
            recentMessages: [older, newer],
            userMessage: userMessage,
            contextRefs: [],
            modelProfile: nil,
            budget: budget
        )

        XCTAssertTrue(composed.messages.contains { $0.role == .assistant && $0.content == newer.content })
        XCTAssertFalse(composed.messages.contains { $0.role == .user && $0.content == older.content })
        XCTAssertEqual(composed.entries.first { $0.sourceID == "history:older" }?.decision, .dropped)
    }

    func testComposerReservesHistoryBudgetBeforeLargeSourcesConsumeGlobalBudget() {
        let composer = ContextComposer(minimumTruncatedTokens: 16)
        let budget = ContextBudget(
            contextWindowTokens: 768,
            reservedResponseTokens: 128,
            inputTokenBudget: 96,
            allocations: [
                .systemInstruction: 16,
                .paperSummary: 96,
                .conversationHistory: 24
            ]
        )
        let recent = chatMessage(id: "recent", role: .assistant, content: "Remember this exact phrase.")
        let userMessage = chatMessage(id: "user-current", role: .user, content: "Continue.")

        let composed = composer.compose(
            sources: [
                ContextSource(type: .systemInstruction, title: "Rules", content: "Answer from context."),
                ContextSource(type: .paperSummary, title: "Large Paper", content: repeated("dense evidence", count: 120))
            ],
            recentMessages: [recent],
            userMessage: userMessage,
            contextRefs: [],
            modelProfile: nil,
            budget: budget
        )

        XCTAssertTrue(composed.messages.contains { $0.role == .assistant && $0.content == recent.content })
        XCTAssertNotEqual(entry(in: composed, type: .paperSummary)?.decision, .included)
    }

    func testBalancedRetrievalPolicyKeepsHighConfidenceDedupedPrefetches() {
        let policy = ContextRetrievalPolicy.balanced
        let budget = ContextBudget(
            contextWindowTokens: 4_096,
            reservedResponseTokens: 512,
            inputTokenBudget: 2_400,
            allocations: [.retrievedPaperChunk: 2_000]
        )

        let selected = policy.prefetchedResults(from: [
            retrievedHit(id: "top", pageStart: 0, score: 1.0),
            retrievedHit(id: "duplicate-page", pageStart: 0, score: 0.95),
            retrievedHit(id: "second", pageStart: 1, score: 0.8),
            retrievedHit(id: "third", pageStart: 2, score: 0.66),
            retrievedHit(id: "fourth", pageStart: 3, score: 0.66),
            retrievedHit(id: "low-relative-score", pageStart: 4, score: 0.64),
            retrievedHit(id: "fallback", pageStart: 5, score: 0.01)
        ], budget: budget)

        XCTAssertEqual(selected.map(\.chunk.id), ["top", "second", "third"])
    }

    func testRetrievalPolicyAppliesTokenCap() {
        let policy = ContextRetrievalPolicy(
            maxPrefetchedChunks: 3,
            minimumPrefetchScore: 0.011,
            relativeScoreFloor: 0.65,
            maxPrefetchedTokens: 100
        )
        let budget = ContextBudget(
            contextWindowTokens: 4_096,
            reservedResponseTokens: 512,
            inputTokenBudget: 2_400,
            allocations: [.retrievedPaperChunk: 90]
        )
        let text = String(repeating: "abcd", count: 60)

        let selected = policy.prefetchedResults(from: [
            retrievedHit(id: "first", pageStart: 0, score: 1.0, text: text),
            retrievedHit(id: "second", pageStart: 1, score: 0.9, text: text),
            retrievedHit(id: "third", pageStart: 2, score: 0.8, text: text)
        ], budget: budget)

        XCTAssertEqual(selected.map(\.chunk.id), ["first"])
    }

    func testModelProfileUsesConfiguredContextWindowBeforeProviderDefault() {
        let now = Date()
        let profile = ModelProfile(
            id: "model",
            displayName: "Configured",
            providerKind: .openAI,
            baseURL: nil,
            modelName: "custom-model",
            apiKeyRef: nil,
            temperature: nil,
            maxTokens: 1_024,
            contextWindowTokens: 12_345,
            isDefault: true,
            createdAt: now,
            updatedAt: now
        )

        XCTAssertEqual(profile.effectiveContextWindowTokens, 12_345)
        XCTAssertEqual(LLMProviderKind.deepSeek.conservativeContextWindowTokens(modelName: "deepseek-chat"), 32_000)
    }

    private func entry(in context: ComposedContext, type: ContextSourceType) -> ContextCompositionEntry? {
        context.entries.first { $0.sourceType == type }
    }

    private func chatMessage(id: String, role: ChatRole, content: String) -> ChatMessage {
        ChatMessage(
            id: id,
            sessionID: "session",
            role: role,
            content: content,
            createdAt: Date()
        )
    }

    private func repeated(_ text: String, count: Int) -> String {
        Array(repeating: text, count: count).joined(separator: " ")
    }

    private func retrievedHit(
        id: String,
        paperID: String = "paper",
        attachmentID: String = "attachment",
        pageStart: Int,
        score: Double,
        text: String = "retrieved evidence"
    ) -> RetrievedPaperTextChunk {
        let now = Date()
        let paper = Paper(
            id: paperID,
            title: "Policy Paper",
            authors: [],
            year: nil,
            venue: nil,
            doi: nil,
            abstract: nil,
            tags: [],
            mainAttachmentID: attachmentID,
            createdAt: now,
            updatedAt: now
        )
        let chunk = PaperTextChunk(
            id: id,
            paperID: paperID,
            attachmentID: attachmentID,
            chunkIndex: pageStart,
            text: text,
            searchableText: text,
            pageStart: pageStart,
            pageEnd: pageStart,
            createdAt: now,
            updatedAt: now
        )
        return RetrievedPaperTextChunk(paper: paper, chunk: chunk, score: score)
    }
}
#endif
