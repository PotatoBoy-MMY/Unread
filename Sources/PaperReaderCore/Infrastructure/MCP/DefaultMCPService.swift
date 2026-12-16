//
//  DefaultMCPService.swift
//  PaperReaderCore
//
//  作用：实现 MCPService 协议，统筹管理所有配置的 MCP 客户端并行连接、子进程生命周期与确定性工具路由分发。
//  运行：由 AppContainer 初始化并注入，被 DefaultLLMToolExecutor 与 Agent 设置用例依赖。
//  输入：从 MCPServerRepository 读取配置列表、Keychain 环境变量密钥及工具调用请求。
//  输出：经冲突消解与命名空间隔离后的 LLMTool 列表、LLMToolResult 及 MCPServerRuntimeStatus 诊断信息。
//  注意事项：支持多服务器并行连接、同名或与内置工具冲突时的确定性命名空间隔离、单服重连与退出同步强杀子进程。
//

import Foundation

public final class DefaultMCPService: MCPService, @unchecked Sendable {
    private static let reservedBuiltInToolNames: Set<String> = [
        "search_paper_text",
        "read_paper_pages",
        "get_paper_outline",
        "get_paper_notes_and_annotations",
        "search_library_papers",
        "get_project_outline",
        "analyze_current_visual"
    ]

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

    private struct RoutedToolEntry {
        let exposedTool: LLMTool
        let client: MCPClient
        let originalToolName: String
    }

    private let serverRepository: MCPServerRepository
    private let keychainService: KeychainService?
    private let urlSession: URLSession
    private let queue = DispatchQueue(label: "PaperReader.DefaultMCPService")
    private let processLock = NSLock()
    private var clients: [String: ManagedClient] = [:]
    private var activeProcesses: [ObjectIdentifier: Process] = [:]
    private var lifecycleTailTask: Task<Void, Never>?

    public init(
        serverRepository: MCPServerRepository,
        keychainService: KeychainService? = nil,
        urlSession: URLSession = .shared
    ) {
        self.serverRepository = serverRepository
        self.keychainService = keychainService
        self.urlSession = urlSession
    }

    public func activeTools(capability: MCPServerCapability?) async -> [LLMTool] {
        let entries = await buildRoutedTools(capability: capability)
        return entries.map(\.exposedTool)
    }

    public func hasActiveServer(capability: MCPServerCapability) async -> Bool {
        let activeClients = queue.sync { clients.values.map(\.client) }
        for client in activeClients {
            let state = await client.connectionState
            let clientCapability = await client.capability
            if state == .connected, clientCapability == capability {
                return true
            }
        }
        return false
    }

    public func preferredToolName(capability: MCPServerCapability) async -> String? {
        let activeClients = queue.sync { clients.values.map(\.client) }
        for client in activeClients {
            let state = await client.connectionState
            let clientCapability = await client.capability
            guard state == .connected, clientCapability == capability else {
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

    public func executeTool(
        name: String,
        arguments: [String: LLMJSONValue],
        capability: MCPServerCapability?
    ) async throws -> LLMToolResult {
        let entries = await buildRoutedTools(capability: capability)
        if let routed = entries.first(where: { $0.exposedTool.name == name }) {
            try validate(arguments: arguments, for: routed.exposedTool)
            let result = try await routed.client.executeTool(
                name: routed.originalToolName,
                arguments: arguments
            )
            return LLMToolResult(
                toolCallID: result.toolCallID,
                toolName: name,
                content: result.content,
                isError: result.isError
            )
        }

        // 若直接按原始工具名精准匹配且唯一，也放行（兼容 Vision MCP 指定 preferredToolName 直调）
        let activeClients = queue.sync { clients.values.map(\.client) }
        var directMatches: [(client: MCPClient, tool: LLMTool)] = []
        for client in activeClients {
            guard await client.connectionState == .connected else { continue }
            if let capability, await client.capability != capability { continue }
            let tools = await client.toolsList
            if let tool = tools.first(where: { $0.name == name }) {
                directMatches.append((client, tool))
            }
        }

        guard !directMatches.isEmpty else {
            throw AppError.database("未找到对应的 MCP 工具: \(name)")
        }
        guard directMatches.count == 1, let match = directMatches.first else {
            throw AppError.validation("MCP 工具名称冲突：\(name)。请通过命名空间工具名调用或停用重复服务。")
        }
        try validate(arguments: arguments, for: match.tool)
        return try await match.client.executeTool(name: name, arguments: arguments)
    }

    public func reloadServers() async throws {
        try await serializedLifecycle {
            try await self.performReloadServers()
        }
    }

    public func reconnectServer(id: String) async throws {
        try await serializedLifecycle {
            try await self.performReconnectServer(id: id)
        }
    }

    public func shutdown() async {
        _ = try? await serializedLifecycle {
            await self.performShutdown()
        }
    }

    private func serializedLifecycle<T: Sendable>(
        _ operation: @escaping @Sendable () async throws -> T
    ) async throws -> T {
        let executionTask: Task<T, Error> = queue.sync {
            let previous = lifecycleTailTask
            let task = Task<T, Error> {
                _ = await previous?.value
                return try await operation()
            }
            lifecycleTailTask = Task<Void, Never> {
                _ = try? await task.value
            }
            return task
        }
        return try await executionTask.value
    }

    private func performReloadServers() async throws {
        let servers = try await serverRepository.list()
        let enabledServers = servers.filter(\.isEnabled)
        let enabledIDs = Set(enabledServers.map(\.id))

        let existingSnapshot = queue.sync { clients }
        var restartIDs: Set<String> = []
        for server in enabledServers {
            if let existing = existingSnapshot[server.id] {
                let state = await existing.client.connectionState
                if state == .failed || state == .disconnected {
                    restartIDs.insert(server.id)
                }
            }
        }

        var clientsToShutdown: [MCPClient] = []
        var clientsToStart: [MCPClient] = []

        queue.sync {
            for (id, managed) in clients {
                if !enabledIDs.contains(id) {
                    clientsToShutdown.append(managed.client)
                    clients.removeValue(forKey: id)
                }
            }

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
                let client = makeClient(server: server, resolvedEnvironment: environment)
                clients[server.id] = ManagedClient(client: client, fingerprint: fingerprint)
                clientsToStart.append(client)
            }
        }

        await withTaskGroup(of: Void.self) { group in
            for client in clientsToShutdown {
                group.addTask {
                    await client.shutdown()
                }
            }
        }

        await withTaskGroup(of: Void.self) { group in
            for client in clientsToStart {
                group.addTask {
                    do {
                        try await client.connect()
                    } catch {
                        #if DEBUG
                        print("[DefaultMCPService] 连接服务器失败: \(error.localizedDescription)")
                        #endif
                    }
                }
            }
        }
    }

    private func performReconnectServer(id: String) async throws {
        guard let server = try await serverRepository.find(id: id) else {
            throw AppError.notFound("未找到指定的 MCP 服务器配置。")
        }
        guard server.isEnabled else {
            let oldClient: MCPClient? = queue.sync {
                clients.removeValue(forKey: id)?.client
            }
            await oldClient?.shutdown()
            return
        }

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
        let newClient = makeClient(server: server, resolvedEnvironment: environment)
        let oldClient: MCPClient? = queue.sync {
            let previous = clients[id]?.client
            clients[id] = ManagedClient(client: newClient, fingerprint: fingerprint)
            return previous
        }

        await oldClient?.shutdown()
        try await newClient.connect()
    }

    private func performShutdown() async {
        let activeClients = queue.sync {
            let all = clients.values.map(\.client)
            clients.removeAll()
            return all
        }
        await withTaskGroup(of: Void.self) { group in
            for client in activeClients {
                group.addTask {
                    await client.shutdown()
                }
            }
        }
        terminateAllProcessesSync()
    }

    public func terminateAllProcessesSync() {
        let snapshot: [Process] = processLock.withLock {
            let list = Array(activeProcesses.values)
            activeProcesses.removeAll()
            return list
        }
        for process in snapshot where process.isRunning {
            process.terminate()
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
                    discoveredTools: [],
                    lastError: nil,
                    updatedAt: server.updatedAt
                ))
            }
        }
        return statuses
    }

    public func testConnection(server: MCPServer) async throws -> [LLMTool] {
        try await testConnection(server: server, environmentOverrides: nil)
    }

    public func testConnection(
        server: MCPServer,
        environmentOverrides: [String: String]?
    ) async throws -> [LLMTool] {
        var enabledCandidate = server
        enabledCandidate.isEnabled = true
        try MCPServerSecurityPolicy.validateForEnable(enabledCandidate)

        var environment = resolvedEnvironment(for: server)
        if let environmentOverrides {
            for (rawKey, rawValue) in environmentOverrides {
                let key = rawKey.trimmingCharacters(in: .whitespacesAndNewlines)
                let val = rawValue.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !key.isEmpty else { continue }
                if !val.isEmpty {
                    environment[key] = val
                }
            }
        }
        let probeClient = makeClient(server: enabledCandidate, resolvedEnvironment: environment)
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

    private func makeClient(server: MCPServer, resolvedEnvironment: [String: String]) -> MCPClient {
        MCPClient(
            server: server,
            resolvedEnvironment: resolvedEnvironment,
            urlSession: urlSession
        ) { [weak self] process, isStarting in
            guard let self else { return }
            let key = ObjectIdentifier(process)
            self.processLock.withLock {
                if isStarting {
                    self.activeProcesses[key] = process
                } else {
                    self.activeProcesses.removeValue(forKey: key)
                }
            }
        }
    }

    private func buildRoutedTools(capability: MCPServerCapability?) async -> [RoutedToolEntry] {
        let activeClients = queue.sync { clients.values.map(\.client) }
        var rawItems: [(client: MCPClient, serverID: String, serverName: String, tool: LLMTool)] = []

        for client in activeClients {
            guard await client.connectionState == .connected else { continue }
            if let capability, await client.capability != capability { continue }
            let serverID = await client.serverID
            let serverName = await client.serverName
            let tools = await client.toolsList
            for tool in tools {
                rawItems.append((client: client, serverID: serverID, serverName: serverName, tool: tool))
            }
        }

        // 确定性排序，确保多服务器重名隔离结果稳定
        rawItems.sort {
            if $0.serverName != $1.serverName {
                return $0.serverName.localizedCaseInsensitiveCompare($1.serverName) == .orderedAscending
            }
            if $0.serverID != $1.serverID {
                return $0.serverID < $1.serverID
            }
            return $0.tool.name < $1.tool.name
        }

        let nameCounts = Dictionary(grouping: rawItems, by: { $0.tool.name }).mapValues(\.count)
        var usedExposedNames = Self.reservedBuiltInToolNames
        var entries: [RoutedToolEntry] = []
        entries.reserveCapacity(rawItems.count)

        for item in rawItems {
            let originalName = item.tool.name
            let hasDuplicate = (nameCounts[originalName] ?? 0) > 1
            let collidesWithReserved = usedExposedNames.contains(originalName)
            let isValidName = LLMToolSchemaNormalizer.isValidLLMToolName(originalName)

            var exposedName: String
            if !hasDuplicate && !collidesWithReserved && isValidName {
                exposedName = originalName
            } else {
                exposedName = LLMToolSchemaNormalizer.sanitizedToolName(
                    serverSlug: item.serverName,
                    toolName: originalName
                )
                if usedExposedNames.contains(exposedName) {
                    exposedName = LLMToolSchemaNormalizer.sanitizedToolName(
                        serverSlug: "\(item.serverName)_\(String(item.serverID.prefix(6)))",
                        toolName: originalName
                    )
                }
                var suffix = 2
                let baseCandidate = exposedName
                while usedExposedNames.contains(exposedName) {
                    let tail = "_\(suffix)"
                    let trimmed = String(baseCandidate.prefix(max(1, 64 - tail.count)))
                    exposedName = trimmed + tail
                    suffix += 1
                }
            }
            usedExposedNames.insert(exposedName)

            let normalizedParams = LLMToolSchemaNormalizer.normalizedObjectSchema(item.tool.parameters)
            let exposedTool = LLMTool(
                name: exposedName,
                description: item.tool.description,
                parameters: normalizedParams,
                strict: false
            )
            entries.append(RoutedToolEntry(
                exposedTool: exposedTool,
                client: item.client,
                originalToolName: originalName
            ))
        }

        return entries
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
