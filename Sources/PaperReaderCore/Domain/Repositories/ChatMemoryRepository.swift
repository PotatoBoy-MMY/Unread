import Foundation

public protocol ChatMemoryRepository: Sendable {
    func sessionSummary(sessionID: String) async throws -> ChatSessionSummary?
    func upsertSessionSummary(_ summary: ChatSessionSummary) async throws
    func projectSummary(projectID: String) async throws -> ProjectContextSummary?
    func upsertProjectSummary(_ summary: ProjectContextSummary) async throws
}
