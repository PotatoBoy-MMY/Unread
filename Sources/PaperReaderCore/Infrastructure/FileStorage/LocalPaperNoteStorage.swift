import Foundation

/// 论文笔记的本地文件存储实现
public final class LocalPaperNoteStorage: PaperNoteStorage, @unchecked Sendable {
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

    public func defaultRelativePath(paperID: String, noteID: String) -> String {
        "Library/papers/\(paperID)/notes/\(noteID).md"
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
    }

    private func resolve(relativePath: String) throws -> URL {
        try pathResolver.resolve(relativePath: relativePath)
    }
}
