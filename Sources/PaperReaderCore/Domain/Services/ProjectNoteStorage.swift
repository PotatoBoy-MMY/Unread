import Foundation

public protocol ProjectNoteStorage: Sendable {
    func defaultRelativePath(projectID: String) -> String
    func read(relativePath: String) throws -> String
    func save(content: String, relativePath: String) throws
    func delete(relativePath: String) throws
}
