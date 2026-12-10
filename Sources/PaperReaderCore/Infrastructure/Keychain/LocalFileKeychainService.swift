//
//  LocalFileKeychainService.swift
//  PaperReaderCore
//
//  作用：将各子系统的 API 密钥保存至本机应用数据目录的受限 JSON 凭据文件（Credentials/secrets.json），替代会触发系统弹窗的 macOS 钥匙串。
//  运行：由 AppContainer.makeLive() 创建并作为默认 KeychainService 注入模型配置、翻译、MCP 与向量检索模块。
//  输入：service 命名空间、account 槽位名与密钥字符串。
//  输出：读写或删除后的密钥状态；文件不存在时按未配置处理。
//  注意事项：全程使用 NSLock 保证线程安全；每次原子写入后强制将目录权限设为 0700、文件权限设为 0600，绝不回退读取系统钥匙串。
//

import Foundation

public final class LocalFileKeychainService: KeychainService, @unchecked Sendable {
    public static let defaultRelativePath = "Credentials/secrets.json"

    private struct Payload: Codable {
        var version: Int
        var secrets: [String: [String: String]]
    }

    public let fileURL: URL
    private let fileManager: FileManager
    private let lock = NSLock()

    public init(
        fileStorageService: FileStorageService,
        relativePath: String = LocalFileKeychainService.defaultRelativePath,
        fileManager: FileManager = .default
    ) throws {
        self.fileURL = try fileStorageService.resolve(relativePath: relativePath).standardizedFileURL
        self.fileManager = fileManager
    }

    public init(fileURL: URL, fileManager: FileManager = .default) {
        self.fileURL = fileURL.standardizedFileURL
        self.fileManager = fileManager
    }

    public func saveSecret(_ secret: String, service: String, account: String) throws {
        lock.lock()
        defer { lock.unlock() }

        var payload = try loadPayloadOrEmpty()
        var serviceSecrets = payload.secrets[service] ?? [:]
        serviceSecrets[account] = secret
        payload.secrets[service] = serviceSecrets
        try persistPayload(payload)
    }

    public func secretExists(service: String, account: String) throws -> Bool {
        lock.lock()
        defer { lock.unlock() }

        guard fileManager.fileExists(atPath: fileURL.path) else {
            return false
        }
        let payload = try loadExistingPayload()
        return payload.secrets[service]?[account]?.isEmpty == false
    }

    public func readSecret(service: String, account: String) throws -> String? {
        lock.lock()
        defer { lock.unlock() }

        guard fileManager.fileExists(atPath: fileURL.path) else {
            return nil
        }
        let payload = try loadExistingPayload()
        return payload.secrets[service]?[account]
    }

    public func deleteSecret(service: String, account: String) throws {
        lock.lock()
        defer { lock.unlock() }

        guard fileManager.fileExists(atPath: fileURL.path) else {
            return
        }
        var payload = try loadExistingPayload()
        guard var serviceSecrets = payload.secrets[service] else {
            return
        }
        guard serviceSecrets.removeValue(forKey: account) != nil else {
            return
        }
        if serviceSecrets.isEmpty {
            payload.secrets.removeValue(forKey: service)
        } else {
            payload.secrets[service] = serviceSecrets
        }
        try persistPayload(payload)
    }

    private func loadPayloadOrEmpty() throws -> Payload {
        guard fileManager.fileExists(atPath: fileURL.path) else {
            return Payload(version: 1, secrets: [:])
        }
        return try loadExistingPayload()
    }

    private func loadExistingPayload() throws -> Payload {
        let data: Data
        do {
            data = try Data(contentsOf: fileURL)
        } catch {
            throw AppError.credential("无法读取本地凭据文件。")
        }

        do {
            return try JSONDecoder().decode(Payload.self, from: data)
        } catch {
            throw AppError.credential("本地凭据文件格式无效，请在设置中重新保存 API 密钥。")
        }
    }

    private func persistPayload(_ payload: Payload) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]

        let data: Data
        do {
            data = try encoder.encode(payload)
        } catch {
            throw AppError.credential("无法编码本地凭据数据。")
        }

        let directoryURL = fileURL.deletingLastPathComponent()
        do {
            try fileManager.createDirectory(
                at: directoryURL,
                withIntermediateDirectories: true,
                attributes: [.posixPermissions: 0o700]
            )
            try fileManager.setAttributes(
                [.posixPermissions: 0o700],
                ofItemAtPath: directoryURL.path
            )
            try data.write(to: fileURL, options: [.atomic])
            try fileManager.setAttributes(
                [.posixPermissions: 0o600],
                ofItemAtPath: fileURL.path
            )
        } catch {
            throw AppError.credential("无法写入本地凭据文件。")
        }
    }
}
