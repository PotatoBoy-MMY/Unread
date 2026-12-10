//
//  FileStorageService.swift
//  PaperReaderCore
//
//  作用：定义本地沙盒附件文件存储服务协议，统一管理附件导入、路径安全解析、SHA-256 校验与删除。
//  运行：由 LocalFileStorageService 实现，注入至导入、阅读、索引和存储用例。
//  输入：源文件路径、论文 ID、附件 ID 或相对路径。
//  输出：StoredFile（含相对路径、字节数与 SHA-256 checksum）或安全解析后的本地 URL。
//  注意事项：所有附件路径操作必须经由本协议执行，禁止在业务或 UI 层拼接绝对路径。
//

import Foundation

public struct StoredFile: Equatable, Sendable {
    public let relativePath: String
    public let fileSize: Int64
    public let checksum: String?

    public init(relativePath: String, fileSize: Int64, checksum: String? = nil) {
        self.relativePath = relativePath
        self.fileSize = fileSize
        self.checksum = checksum
    }
}

public struct StoredFileSignature: Equatable, Sendable {
    public let fileSize: Int64
    public let signature: String

    public init(fileSize: Int64, signature: String) {
        self.fileSize = fileSize
        self.signature = signature
    }
}

public protocol FileStorageService: Sendable {
    var baseURL: URL { get }

    func importAttachment(sourceURL: URL, paperID: String, attachmentID: String, role: AttachmentRole) throws -> StoredFile
    func resolve(relativePath: String) throws -> URL
    func computeSHA256(for url: URL) throws -> String
    func signature(relativePath: String, knownFileSize: Int64, checksum: String?) throws -> StoredFileSignature
    func delete(relativePath: String) throws
    /// 删除指定相对路径的整个目录
    func removeDirectory(relativePath: String) throws
}

public extension FileStorageService {
    func saveData(_ data: Data, relativePath: String) throws -> URL {
        let destinationURL = try resolve(relativePath: relativePath)
        let directory = destinationURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(
            at: directory,
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700]
        )
        try data.write(to: destinationURL, options: [.atomic])
        try FileManager.default.setAttributes(
            [.posixPermissions: 0o600],
            ofItemAtPath: destinationURL.path
        )
        return destinationURL
    }
}
