import Foundation

public protocol ProjectNoteStorage: Sendable {
    func defaultRelativePath(projectID: String) -> String
    func validatePath(relativePath: String) throws
    func read(relativePath: String) throws -> String
    func save(content: String, relativePath: String) throws
    func delete(relativePath: String) throws
}

public extension ProjectNoteStorage {
    func validatePath(relativePath: String) throws {}
}
