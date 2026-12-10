import Foundation

public protocol ProjectNoteRepository: Sendable {
    func find(projectID: String) async throws -> ProjectNote?
    func upsert(_ note: ProjectNote) async throws
    func delete(projectID: String) async throws
}
