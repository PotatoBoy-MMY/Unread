//
//  KeychainService.swift
//  PaperReaderCore
//
//  作用：定义本机密钥读写协议与各子系统的凭据 service 命名常量。
//  运行：默认运行时由 LocalFileKeychainService（Credentials/secrets.json，0600 权限）实现以避免 macOS 钥匙串授权弹窗；SystemKeychainService 保留为可选实现。
//  输入：service、account 名称与密钥文本。
//  输出：持久化的敏感凭据读取或写入结果。
//  注意事项：绝不在源码或数据库明文保存任何密钥，统一通过本协议管理本地凭据。
//

import Foundation

public protocol KeychainService: Sendable {
    func saveSecret(_ secret: String, service: String, account: String) throws
    func secretExists(service: String, account: String) throws -> Bool
    func readSecret(service: String, account: String) throws -> String?
    func deleteSecret(service: String, account: String) throws
}

public extension KeychainService {
    func secretExists(service: String, account: String) throws -> Bool {
        (try readSecret(service: service, account: account))?.isEmpty == false
    }
}

public enum KeychainConstants {
    public static let service = "PaperReader.ModelProfiles"
    public static let translationService = "PaperReader.Translation"
    public static let mcpEnvironmentService = "PaperReader.MCPServers"
    public static let embeddingService = "PaperReader.Embedding"
}
