//
//  DefaultMCPService.swift
//  PaperReaderCore
//
//  作用：实现 MCPService 协议，统筹管理所有配置的 MCP 客户端连接与工具调用分发。
//  运行：由 AppContainer 初始化并注入，被 DefaultLLMToolExecutor 依赖以运行动态 MCP 工具。
//  输入：从 MCPServerRepository 获取配置好的服务器列表，并在调用工具时传入工具名称与参数。
//  输出：汇总后的 LLMTool 列表，以及工具调用执行后的 LLMToolResult。
//  注意事项：由于 reloadServers 与 activeTools 涉及多进程异步操作，本类使用 actor 或线程安全机制进行同步。
//

import Foundation

public final class DefaultMCPService: MCPService, @unchecked Sendable {
    private struct ServerFingerprint: Equatable {
        let transportType: MCPTransportType
        let capability: MCPServerCapability
        let command: String?
        let arguments: String?
        let url: String?
        let preferredToolName: String?
        let environment: [String: String]
    }

    private struct ManagedClient {
        let client: MCPClient
        let fingerprint: ServerFingerprint
    }

    private let serverRepository: MCPServerRepository
    private let keychainService: KeychainService?
    private let queue = DispatchQueue(label: "PaperReader.DefaultMCPService")
    private var clients: [String: ManagedClient] = [:]

    public init(serverRepository: MCPServerRepository, keychainService: KeychainService? = nil) {
        self.serverRepository = serverRepository
        self.keychainService = keychainService
    }

    public func activeTools(capability: MCPServerCapability?) async -> [LLMTool] {
        var allTools: [LLMTool] = []
        let activeClients = queue.sync { clients.values.map(\.client) }
        for client in activeClients {
            let status = await client.status
            let matchesCapability: Bool
            if let capability {
                let clientCapability = await client.capability
                matchesCapability = clientCapability == capability
            } else {
                matchesCapability = true
            }
            if status == "connected", matchesCapability {
                let tools = await client.toolsList
                allTools.append(contentsOf: tools)
            }
        }
        let duplicateNames = Set(Dictionary(grouping: allTools, by: \.name).filter { $0.value.count > 1 }.keys)
        return allTools.filter { !duplicateNames.contains($0.name) }
    }

    public func hasActiveServer(capability: MCPServerCapability) async -> Bool {
        let activeClients = queue.sync { clients.values.map(\.client) }
        for client in activeClients {
            let status = await client.status
            let clientCapability = await client.capability
            if status == "connected", clientCapability == capability {
                return true
            }
        }
        return false
    }

    public func preferredToolName(capability: MCPServerCapability) async -> String? {
        let activeClients = queue.sync { clients.values.map(\.client) }
        for client in activeClients {
            let status = await client.status
            let clientCapability = await client.capability
            guard status == "connected", clientCapability == capability else {
                continue
            }
            let preferredToolName = await client.preferredToolName
            if let toolName = preferredToolName?.trimmingCharacters(in: .whitespacesAndNewlines),
               !toolName.isEmpty {
                return toolName
            }
        }
        return nil
    }

    public func executeTool(name: String, arguments: [String: LLMJSONValue], capability: MCPServerCapability?) async throws -> LLMToolResult {
        let activeClients = queue.sync { clients.values.map(\.client) }
        var matches: [(client: MCPClient, tool: LLMTool)] = []
        
        for client in activeClients {
            let status = await client.status
            guard status == "connected" else {
                continue
            }
            if let capability {
                let clientCapability = await client.capability
                if clientCapability != capability {
                    continue
                }
            }
            let tools = await client.toolsList
            if let tool = tools.first(where: { $0.name == name }) {
                matches.append((client, tool))
            }
        }

        guard !matches.isEmpty else {
            throw AppError.database("未找到对应的 MCP 工具: \(name)")
        }
        guard matches.count == 1, let match = matches.first else {
            throw AppError.validation("MCP 工具名称冲突：\(name)。请禁用或重命名重复工具后重试。")
        }
        let client = match.client
        let tool = match.tool
        try validate(arguments: arguments, for: tool)

        return try await client.executeTool(name: name, arguments: arguments)
    }

    public func reloadServers() async throws {
        let servers = try await serverRepository.list()
        let enabledServers = servers.filter { $0.isEnabled }
        let enabledIDs = Set(enabledServers.map(\.id))

        let existingSnapshot = queue.sync { clients }
        var restartIDs: Set<String> = []
        for server in enabledServers {
            if let existing = existingSnapshot[server.id] {
                let status = await existing.client.status
                if status != "connected" {
                    restartIDs.insert(server.id)
                }
            }
        }

        var clientsToShutdown: [MCPClient] = []
        var clientsToStart: [MCPClient] = []

        queue.sync {
            // 1. 关闭已被禁用或删除的服务器
            for (id, managed) in clients {
                if !enabledIDs.contains(id) {
                    clientsToShutdown.append(managed.client)
                    clients.removeValue(forKey: id)
                }
            }

            // 2. 启动新启用的服务器，或重启配置发生变化 / 已断连出错的服务器
            for server in enabledServers {
                let environment = resolvedEnvironment(for: server)
                let fingerprint = ServerFingerprint(
                    transportType: server.transportType,
                    capability: server.capability,
                    command: server.command,
                    arguments: server.arguments,
                    url: server.url,
                    preferredToolName: server.preferredToolName,
                    environment: environment
                )
                if let existing = clients[server.id] {
                    let isUnhealthySameClient = restartIDs.contains(server.id)
                        && existingSnapshot[server.id]?.client === existing.client
                    if existing.fingerprint == fingerprint && !isUnhealthySameClient {
                        continue
                    }
                    clientsToShutdown.append(existing.client)
                }
                let client = MCPClient(
                    server: server,
                    resolvedEnvironment: environment
                )
                clients[server.id] = ManagedClient(client: client, fingerprint: fingerprint)
                clientsToStart.append(client)
            }
        }

        // 异步执行建立与关闭连接，防止阻塞 queue.sync
        for client in clientsToShutdown {
            await client.shutdown()
        }

        for client in clientsToStart {
            do {
                try await client.connect()
            } catch {
                #if DEBUG
                print("[DefaultMCPService] 连接服务器失败: \(error.localizedDescription)")
                #endif
            }
        }
    }

    public func shutdown() async {
        let activeClients = queue.sync {
            let all = clients.values.map(\.client)
            clients.removeAll()
            return all
        }
        for client in activeClients {
            await client.shutdown()
        }
    }

    public func serverStatuses() async -> [MCPServerRuntimeStatus] {
        let servers = (try? await serverRepository.list()) ?? []
        let managed = queue.sync { clients }

        var statuses: [MCPServerRuntimeStatus] = []
        statuses.reserveCapacity(servers.count)
        for server in servers {
            if server.isEnabled, let client = managed[server.id]?.client {
                statuses.append(await client.runtimeStatus())
            } else {
                statuses.append(MCPServerRuntimeStatus(
                    serverID: server.id,
                    serverName: server.name,
                    state: .disconnected,
                    toolNames: [],
                    lastError: nil,
                    updatedAt: server.updatedAt
                ))
            }
        }
        return statuses
    }

    public func testConnection(server: MCPServer) async throws -> [LLMTool] {
        var enabledCandidate = server
        enabledCandidate.isEnabled = true
        try MCPServerSecurityPolicy.validateForEnable(enabledCandidate)

        let environment = resolvedEnvironment(for: server)
        let probeClient = MCPClient(server: enabledCandidate, resolvedEnvironment: environment)
        do {
            try await probeClient.connect()
            let tools = await probeClient.toolsList
            await probeClient.shutdown()
            return tools
        } catch {
            await probeClient.shutdown()
            throw error
        }
    }

    private func validate(arguments: [String: LLMJSONValue], for tool: LLMTool) throws {
        let byteCount = try MCPServerSecurityPolicy.encodedArgumentSize(arguments)
        guard byteCount <= MCPServerSecurityPolicy.maxToolArgumentBytes else {
            throw AppError.validation("MCP 工具参数过大。")
        }
        guard let schema = tool.parameters.objectValue,
              schema["type"]?.stringValue == "object" else {
            return
        }
        let properties = schema["properties"]?.objectValue ?? [:]
        if schema["additionalProperties"]?.boolValue == false {
            let allowedKeys = Set(properties.keys)
            if let unexpected = arguments.keys.first(where: { !allowedKeys.contains($0) }) {
                throw AppError.validation("MCP 工具参数包含未声明字段：\(unexpected)")
            }
        }
        let requiredKeys = schema["required"]?.arrayValue?.compactMap(\.stringValue) ?? []
        for key in requiredKeys where arguments[key] == nil {
            throw AppError.validation("MCP 工具缺少必填参数：\(key)")
        }
        for (key, value) in arguments {
            guard let property = properties[key]?.objectValue,
                  let typeSpec = property["type"] else {
                continue
            }
            guard matches(value: value, typeSpec: typeSpec) else {
                throw AppError.validation("MCP 工具参数类型不匹配：\(key)")
            }
        }
    }

    private func matches(value: LLMJSONValue, typeSpec: LLMJSONValue) -> Bool {
        if let type = typeSpec.stringValue {
            return matches(value: value, type: type)
        }
        if let types = typeSpec.arrayValue {
            return types.compactMap(\.stringValue).contains { matches(value: value, type: $0) }
        }
        return true
    }

    private func matches(value: LLMJSONValue, type: String) -> Bool {
        switch (value, type) {
        case (.string(_), "string"), (.number(_), "number"), (.number(_), "integer"),
             (.bool(_), "boolean"), (.object(_), "object"), (.array(_), "array"),
             (.null, "null"):
            return true
        default:
            return false
        }
    }

    private func resolvedEnvironment(for server: MCPServer) -> [String: String] {
        guard let keychainService else {
            return [:]
        }
        var environment: [String: String] = [:]
        for (name, account) in server.environmentSecretRefs {
            guard let value = try? keychainService.readSecret(
                service: KeychainConstants.mcpEnvironmentService,
                account: account
            ), !value.isEmpty else {
                continue
            }
            environment[name] = value
        }
        return environment
    }
}
