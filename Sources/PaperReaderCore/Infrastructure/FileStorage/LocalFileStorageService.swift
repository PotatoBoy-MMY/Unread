//
//  LocalFileStorageService.swift
//  PaperReaderCore
//
//  作用：实现 FileStorageService，负责将论文和附属文件安全存入本机沙盒目录并流式计算 SHA-256 校验和。
//  运行：由 AppContainer.makeLive() 创建并注入全应用。
//  输入：源文件 URL、paperID、attachmentID、相对路径。
//  输出：带 POSIX 权限控制的本机文件及 SHA-256 摘要。
//  注意事项：强制通过 SafeStoragePathResolver 拦截路径遍历攻击；文件以 64KB 分块读取计算 SHA-256。
//

import CryptoKit
import Foundation

public final class LocalFileStorageService: FileStorageService, @unchecked Sendable {
    public let baseURL: URL
    private let fileManager: FileManager
    private let pathResolver: SafeStoragePathResolver

    public init(baseURL: URL, fileManager: FileManager = .default) {
        self.baseURL = baseURL.standardizedFileURL
        self.fileManager = fileManager
        self.pathResolver = SafeStoragePathResolver(baseURL: baseURL)
    }

    public static func applicationSupport(fileManager: FileManager = .default) throws -> LocalFileStorageService {
        guard let supportURL = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else {
            throw AppError.fileStorage("Application Support directory is unavailable.")
        }
        let baseURL = supportURL.appendingPathComponent(AppBranding.applicationSupportDirectoryName, isDirectory: true)
        return LocalFileStorageService(baseURL: baseURL, fileManager: fileManager)
    }

    public func importAttachment(sourceURL: URL, paperID: String, attachmentID: String, role: AttachmentRole) throws -> StoredFile {
        let originalName = sanitizeFileName(sourceURL.lastPathComponent)
        let storedName = "\(attachmentID)_\(originalName)"
        let directoryName = role == .paper ? "paper" : "attachments"
        let relativePath = "Library/papers/\(paperID)/\(directoryName)/\(storedName)"
        let destinationURL = try resolve(relativePath: relativePath)
        let destinationDirectory = destinationURL.deletingLastPathComponent()

        // 创建目录时显式设置权限为 0o700（仅用户可读写执行）
        try fileManager.createDirectory(
            at: destinationDirectory,
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700]
        )

        if fileManager.fileExists(atPath: destinationURL.path) {
            try fileManager.removeItem(at: destinationURL)
        }
        try fileManager.copyItem(at: sourceURL, to: destinationURL)

        // 设置文件权限为 0o600（仅用户可读写）
        try fileManager.setAttributes(
            [.posixPermissions: 0o600],
            ofItemAtPath: destinationURL.path
        )

        let attributes = try fileManager.attributesOfItem(atPath: destinationURL.path)
        let fileSize = (attributes[.size] as? NSNumber)?.int64Value ?? 0
        let checksum = try? computeSHA256(for: destinationURL)
        return StoredFile(relativePath: relativePath, fileSize: fileSize, checksum: checksum)
    }

    public func resolve(relativePath: String) throws -> URL {
        try pathResolver.resolve(relativePath: relativePath)
    }

    /// 生成阅读器临时快照，不重复计算导入时已生成的校验和。
    func replaceSnapshot(from source: URL, relativePath: String) throws {
        let destination = try resolve(relativePath: relativePath)
        try fileManager.createDirectory(
            at: destination.deletingLastPathComponent(), withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700]
        )
        if fileManager.fileExists(atPath: destination.path) {
            try fileManager.removeItem(at: destination)
        }
        try fileManager.copyItem(at: source, to: destination)
    }

    func mappedResource(relativePath: String, maximumBytes: UInt64) throws -> (url: URL, data: Data) {
        let url = try resolve(relativePath: relativePath).resolvingSymlinksInPath()
        let attributes = try fileManager.attributesOfItem(atPath: url.path)
        guard attributes[.type] as? FileAttributeType == .typeRegular else {
            throw CocoaError(.fileReadNoPermission)
        }
        guard let size = attributes[.size] as? NSNumber, size.uint64Value <= maximumBytes else {
            throw CocoaError(.fileReadTooLarge)
        }
        return (url, try Data(contentsOf: url, options: .mappedIfSafe))
    }

    static func browserConnectorExtensionURL() -> URL? {
        let fm = FileManager.default
        var candidates: [URL] = []

        if let resourceURL = Bundle.main.resourceURL {
            candidates.append(resourceURL.appendingPathComponent("ChromeExtension/PaperReaderConnector", isDirectory: true))
        }
        candidates.append(
            URL(fileURLWithPath: fm.currentDirectoryPath, isDirectory: true)
                .appendingPathComponent("ChromeExtension/PaperReaderConnector", isDirectory: true)
        )

        var cursor = URL(fileURLWithPath: #filePath)
        for _ in 0..<6 {
            cursor = cursor.deletingLastPathComponent()
            candidates.append(cursor.appendingPathComponent("ChromeExtension/PaperReaderConnector", isDirectory: true))
        }

        for candidate in candidates where fm.fileExists(atPath: candidate.appendingPathComponent("manifest.json").path) {
            return candidate
        }
        return nil
    }

    static func readAttachment(at url: URL, limit: Int) throws -> Data {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        guard try handle.seekToEnd() <= UInt64(limit) else { throw CocoaError(.fileReadTooLarge) }
        try handle.seek(toOffset: 0)
        let data = try handle.read(upToCount: limit + 1) ?? Data()
        guard data.count <= limit else { throw CocoaError(.fileReadTooLarge) }
        return data
    }

    public func computeSHA256(for url: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hasher = SHA256()
        while let chunk = try handle.read(upToCount: 65_536), !chunk.isEmpty {
            try Task.checkCancellation()
            hasher.update(data: chunk)
        }
        let digest = hasher.finalize()
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    public func signature(relativePath: String, knownFileSize: Int64, checksum: String?) throws -> StoredFileSignature {
        let url = try resolve(relativePath: relativePath)
        let attributes = try? fileManager.attributesOfItem(atPath: url.path)
        let fileSize = (attributes?[.size] as? NSNumber)?.int64Value ?? knownFileSize

        if let checksum = checksum?.trimmingCharacters(in: .whitespacesAndNewlines), !checksum.isEmpty {
            return StoredFileSignature(fileSize: fileSize, signature: "checksum:\(checksum)")
        }

        if let modifiedAt = attributes?[.modificationDate] as? Date {
            let modifiedMilliseconds = Int64((modifiedAt.timeIntervalSince1970 * 1_000).rounded())
            return StoredFileSignature(fileSize: fileSize, signature: "metadata:size=\(fileSize);mtime_ms=\(modifiedMilliseconds)")
        }

        return StoredFileSignature(fileSize: fileSize, signature: "metadata:size=\(knownFileSize)")
    }

    public func delete(relativePath: String) throws {
        let url = try resolve(relativePath: relativePath)
        if fileManager.fileExists(atPath: url.path) {
            try fileManager.removeItem(at: url)
        }
    }

    public func removeDirectory(relativePath: String) throws {
        let url = try resolve(relativePath: relativePath)
        var isDirectory: ObjCBool = false
        if fileManager.fileExists(atPath: url.path, isDirectory: &isDirectory), isDirectory.boolValue {
            try fileManager.removeItem(at: url)
        }
    }

    private func sanitizeFileName(_ fileName: String) -> String {
        let invalid = CharacterSet(charactersIn: "/:\\")
        var sanitized = ""
        for scalar in fileName.unicodeScalars {
            if invalid.contains(scalar) ||
                CharacterSet.controlCharacters.contains(scalar) ||
                isInvisibleOrBidiControl(scalar) {
                sanitized.append("_")
            } else {
                sanitized.unicodeScalars.append(scalar)
            }
        }
        let normalized = sanitized
            .split(separator: "_", omittingEmptySubsequences: true)
            .joined(separator: "_")
        return normalized.isEmpty ? "attachment.pdf" : normalized
    }

    private func isInvisibleOrBidiControl(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.value {
        case 0x200B...0x200F, 0x202A...0x202E, 0x2060...0x206F, 0xFEFF:
            return true
        default:
            return false
        }
    }
}
