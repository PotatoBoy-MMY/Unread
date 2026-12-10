//
//  MCPServerRepository.swift
//  PaperReaderCore
//
//  作用：定义 MCP 服务端配置（MCPServer）的仓储协议接口。
//  运行：由 Application 层和 Presentation 层通过 UseCase 调用，具体实现在 Infrastructure/Database。
//  输入：方法参数包含 MCP 服务器实体、服务器 ID 等。
//  输出：返回 MCP 服务器配置、配置列表。
//  注意事项：由于是领域仓储协议，必须是不依赖具体存储实现（如 SQLite）的纯 Swift 协议。
//

import Foundation

public protocol MCPServerRepository: Sendable {
    func list() async throws -> [MCPServer]
    func find(id: String) async throws -> MCPServer?
    func save(_ server: MCPServer) async throws
    func delete(id: String) async throws
}
