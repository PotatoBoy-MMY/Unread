import Foundation
import PaperReaderCore

#if canImport(XCTest)
import XCTest

final class ChatMemoryUseCaseTests: XCTestCase {
    func testUpdateChatMemorySummarizesOlderDialogueAndProjectMemory() async throws {
        let repository = InMemoryChatMemoryRepository()
        let useCase = UpdateChatMemoryUseCase(
            memoryRepository: repository,
            minimumMessagesBeforeSummary: 4,
            recentRawMessagesToKeep: 4,
            summaryRefreshStride: 1
        )
        let now = Date()
        let session = ChatSession(
            id: "session-1",
            paperID: "paper-1",
            projectID: "project-1",
            title: "Project chat",
            createdAt: now,
            updatedAt: now
        )
        var messages: [ChatMessage] = []
        for turn in 0..<20 {
            messages.append(ChatMessage(
                id: "user-\(turn)",
                sessionID: session.id,
                role: .user,
                content: turn == 0
                    ? "Early task objective: compare the CMP oracle argument with the project retrieval plan."
                    : "Follow-up question \(turn)",
                createdAt: now.addingTimeInterval(Double(turn * 2))
            ))
            messages.append(ChatMessage(
                id: "assistant-\(turn)",
                sessionID: session.id,
                role: .assistant,
                content: "Answer \(turn)",
                createdAt: now.addingTimeInterval(Double(turn * 2 + 1))
            ))
        }

        try await useCase.execute(session: session, messages: messages)

        let rawSessionSummary = try await repository.sessionSummary(sessionID: session.id)
        let rawProjectSummary = try await repository.projectSummary(projectID: "project-1")
        let sessionSummary = try XCTUnwrap(rawSessionSummary)
        let projectSummary = try XCTUnwrap(rawProjectSummary)
        XCTAssertTrue(sessionSummary.summary.contains("Early task objective"))
        XCTAssertEqual(sessionSummary.summarizedMessageCount, 36)
        XCTAssertEqual(sessionSummary.lastSummarizedMessageID, "assistant-17")
        XCTAssertTrue(projectSummary.summary.contains("Early task objective"))
        XCTAssertEqual(projectSummary.sourceSessionIDs, [session.id])
        let missingSessionSummary = try await repository.sessionSummary(sessionID: "new-session")
        let existingProjectSummary = try await repository.projectSummary(projectID: "project-1")
        XCTAssertNil(missingSessionSummary)
        XCTAssertNotNil(existingProjectSummary)
    }
}

private final class InMemoryChatMemoryRepository: ChatMemoryRepository, @unchecked Sendable {
    private var sessionSummaries: [String: ChatSessionSummary] = [:]
    private var projectSummaries: [String: ProjectContextSummary] = [:]

    func sessionSummary(sessionID: String) async throws -> ChatSessionSummary? {
        sessionSummaries[sessionID]
    }

    func upsertSessionSummary(_ summary: ChatSessionSummary) async throws {
        sessionSummaries[summary.sessionID] = summary
    }

    func projectSummary(projectID: String) async throws -> ProjectContextSummary? {
        projectSummaries[projectID]
    }

    func upsertProjectSummary(_ summary: ProjectContextSummary) async throws {
        projectSummaries[summary.projectID] = summary
    }
}
#endif
