import Foundation

public protocol FolderRepository: Sendable {
    func insert(_ folder: Folder) async throws
    func update(_ folder: Folder) async throws
    func delete(id: String) async throws
    func find(id: String) async throws -> Folder?
    func list() async throws -> [Folder]
    func children(of parentID: String?) async throws -> [Folder]
    func addPaper(folderID: String, paperID: String) async throws
    func removePaper(folderID: String, paperID: String) async throws
    func reassignPaper(_ paperID: String, removingFrom sources: [String], addingTo destination: String?) async throws
    func paperIDs(folderID: String) async throws -> [String]
}

public extension FolderRepository {
    func reassignPaper(_ paperID: String, removingFrom sources: [String], addingTo destination: String?) async throws {
        if let destination { try await addPaper(folderID: destination, paperID: paperID) }
        for source in sources where source != destination {
            try await removePaper(folderID: source, paperID: paperID)
        }
    }
}
