//
//  MCPServer.swift
//  PaperReaderCore
//
//  作用：定义外接 MCP（Model Context Protocol）服务的配置与实时运行状态实体。
//  运行：被 Infrastructure/MCP 与 Settings/Agent 模块读写，用于管理本地 stdio 与远程 Streamable HTTP 服务。
//  输入：包含服务器标识、服务名称、传输类型（stdio/sse/streamableHTTP）、命令、运行参数、端点 URL、启用状态等属性。
//  输出：提供配置存储实体及 MCPServerRuntimeStatus 运行态诊断模型。
//  注意事项：支持本地 stdio 子进程与远程 Streamable HTTP，保留 .sse 枚举兼容历史记录。
//

import Foundation

public enum MCPTransportType: String, Codable, Sendable, CaseIterable {
    case stdio
    case sse
    case streamableHTTP
}

public enum MCPServerConnectionState: String, Codable, Sendable {
    case disconnected
    case connecting
    case connected
    case failed

    public var displayName: String {
        switch self {
        case .disconnected:
            return "未连接"
        case .connecting:
            return "连接中"
        case .connected:
            return "已连接"
        case .failed:
            return "连接失败"
        }
    }
}

public struct MCPServerRuntimeStatus: Identifiable, Equatable, Sendable {
    public var id: String { serverID }
    public let serverID: String
    public let serverName: String
    public let state: MCPServerConnectionState
    public let toolNames: [String]
    public let lastError: String?
    public let updatedAt: Date

    public init(
        serverID: String,
        serverName: String,
        state: MCPServerConnectionState,
        toolNames: [String] = [],
        lastError: String? = nil,
        updatedAt: Date = Date()
    ) {
        self.serverID = serverID
        self.serverName = serverName
        self.state = state
        self.toolNames = toolNames
        self.lastError = lastError
        self.updatedAt = updatedAt
    }
}

public enum MCPServerCapability: String, Codable, Sendable, CaseIterable {
    case generic
    case vision
}

public struct MCPServer: Identifiable, Equatable, Sendable, Codable {
    public let id: String
    public var name: String
    public var transportType: MCPTransportType
    public var capability: MCPServerCapability
    public var command: String?
    public var arguments: String?
    public var url: String?
    public var preferredToolName: String?
    public var environmentSecretRefs: [String: String]
    public var isEnabled: Bool
    public var createdAt: Date
    public var updatedAt: Date

    public init(
        id: String,
        name: String,
        transportType: MCPTransportType,
        capability: MCPServerCapability = .generic,
        command: String? = nil,
        arguments: String? = nil,
        url: String? = nil,
        preferredToolName: String? = nil,
        environmentSecretRefs: [String: String] = [:],
        isEnabled: Bool = true,
        createdAt: Date,
        updatedAt: Date
    ) {
        self.id = id
        self.name = name
        self.transportType = transportType
        self.capability = capability
        self.command = command
        self.arguments = arguments
        self.url = url
        self.preferredToolName = preferredToolName
        self.environmentSecretRefs = environmentSecretRefs
        self.isEnabled = isEnabled
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }
}
