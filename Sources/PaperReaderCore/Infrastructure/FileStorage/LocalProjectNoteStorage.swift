import Foundation

public final class LocalProjectNoteStorage: ProjectNoteStorage, @unchecked Sendable {
    private let baseURL: URL
    private let fileManager: FileManager
    private let pathResolver: SafeStoragePathResolver

    public init(baseURL: URL, fileManager: FileManager = .default) {
        self.baseURL = baseURL.standardizedFileURL
        self.fileManager = fileManager
        self.pathResolver = SafeStoragePathResolver(baseURL: baseURL)
    }

    public convenience init(fileStorageService: FileStorageService, fileManager: FileManager = .default) {
        self.init(baseURL: fileStorageService.baseURL, fileManager: fileManager)
    }

    public func defaultRelativePath(projectID: String) -> String {
        "Library/projects/\(projectID)/notes/project.md"
    }

    public func validatePath(relativePath: String) throws {
        _ = try resolve(relativePath: relativePath)
    }

    public func read(relativePath: String) throws -> String {
        try String(contentsOf: try resolve(relativePath: relativePath), encoding: .utf8)
    }

    public func save(content: String, relativePath: String) throws {
        let url = try resolve(relativePath: relativePath)
        try fileManager.createDirectory(
            at: url.deletingLastPathComponent(),
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700]
        )
        try content.write(to: url, atomically: true, encoding: .utf8)
        try fileManager.setAttributes(
            [.posixPermissions: 0o600],
            ofItemAtPath: url.path
        )
    }

    public func delete(relativePath: String) throws {
        let url = try resolve(relativePath: relativePath)
        if fileManager.fileExists(atPath: url.path) {
            try fileManager.removeItem(at: url)
        }
        removeEmptyAncestorDirectories(startingAt: url.deletingLastPathComponent())
    }

    private func removeEmptyAncestorDirectories(startingAt directoryURL: URL) {
        let projectsRoot = baseURL.appendingPathComponent("Library/projects", isDirectory: true).standardizedFileURL
        var current = directoryURL.standardizedFileURL
        while current.path != projectsRoot.path && current.path.hasPrefix(projectsRoot.path + "/") {
            guard let contents = try? fileManager.contentsOfDirectory(atPath: current.path),
                  contents.isEmpty else {
                break
            }
            do {
                try fileManager.removeItem(at: current)
            } catch {
                break
            }
            current = current.deletingLastPathComponent().standardizedFileURL
        }
    }

    private func resolve(relativePath: String) throws -> URL {
        try pathResolver.resolve(relativePath: relativePath)
    }
}
