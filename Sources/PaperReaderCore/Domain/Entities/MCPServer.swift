//
//  MCPServer.swift
//  PaperReaderCore
//
//  作用：定义外接 MCP（Model Context Protocol）服务的配置、工具摘要与实时运行状态实体。
//  运行：被 Infrastructure/MCP、Application/AgentUseCases 与 Presentation 层读写，用于管理本地 stdio、Streamable HTTP 与远程 SSE 服务。
//  输入：包含服务器标识、服务名称、传输类型（stdio/sse/streamableHTTP）、命令、运行参数、端点 URL、启用状态等属性。
//  输出：提供配置存储实体、MCPServerRuntimeStatus 运行态诊断模型及 AgentToolsSummary 聚合状态模型。
//  注意事项：支持本地 stdio 子进程、远程 Streamable HTTP 与 Legacy HTTP+SSE 三种传输模式。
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

public struct MCPDiscoveredToolSummary: Identifiable, Equatable, Codable, Sendable {
    public var id: String { name }
    public let name: String
    public let description: String

    public init(name: String, description: String = "") {
        self.name = name
        self.description = description
    }
}

public struct MCPServerRuntimeStatus: Identifiable, Equatable, Sendable {
    public var id: String { serverID }
    public let serverID: String
    public let serverName: String
    public let state: MCPServerConnectionState
    public let toolNames: [String]
    public let discoveredTools: [MCPDiscoveredToolSummary]
    public let lastError: String?
    public let updatedAt: Date

    public init(
        serverID: String,
        serverName: String,
        state: MCPServerConnectionState,
        toolNames: [String] = [],
        discoveredTools: [MCPDiscoveredToolSummary] = [],
        lastError: String? = nil,
        updatedAt: Date = Date()
    ) {
        self.serverID = serverID
        self.serverName = serverName
        self.state = state
        self.discoveredTools = discoveredTools
        self.toolNames = toolNames.isEmpty && !discoveredTools.isEmpty
            ? discoveredTools.map(\.name)
            : toolNames
        self.lastError = lastError
        self.updatedAt = updatedAt
    }
}

public struct AgentToolsSummary: Equatable, Sendable {
    /// 与模型收到的名称一致，包含重名时分配的 MCP 路由前缀。
    public let availableTools: [MCPDiscoveredToolSummary]
    public let builtInToolCount: Int
    public let connectedMCPServerCount: Int
    public let failedMCPServerCount: Int
    public let externalToolCount: Int
    public let hasActiveVisionMCP: Bool
    public let serverStatuses: [MCPServerRuntimeStatus]

    public init(
        builtInToolCount: Int,
        connectedMCPServerCount: Int,
        failedMCPServerCount: Int,
        externalToolCount: Int,
        hasActiveVisionMCP: Bool,
        serverStatuses: [MCPServerRuntimeStatus],
        availableTools: [MCPDiscoveredToolSummary] = []
    ) {
        self.builtInToolCount = builtInToolCount
        self.connectedMCPServerCount = connectedMCPServerCount
        self.failedMCPServerCount = failedMCPServerCount
        self.externalToolCount = externalToolCount
        self.hasActiveVisionMCP = hasActiveVisionMCP
        self.serverStatuses = serverStatuses
        self.availableTools = availableTools
    }

    public var totalAvailableToolCount: Int {
        builtInToolCount + externalToolCount
    }

    public static let empty = AgentToolsSummary(
        builtInToolCount: 0,
        connectedMCPServerCount: 0,
        failedMCPServerCount: 0,
        externalToolCount: 0,
        hasActiveVisionMCP: false,
        serverStatuses: []
    )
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
