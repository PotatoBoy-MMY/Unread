//
//  MCPServerUseCases.swift
//  PaperReaderCore
//
//  作用：实现 MCP 服务器配置管理的应用层用例（列表、保存、删除、切换、重连、连接测试、JSON 批量导入及 Agent 工具状态摘要）。
//  运行：被 Settings/Agent 与阅读/项目对话面板的 ViewModel 调用。
//  输入：服务器配置参数、Keychain 环境变量、标准 mcpServers JSON 或 serverID。
//  输出：持久化的 MCPServer 实体、发现的工具列表、AgentToolsSummary 或批量导入结果。
//  注意事项：新建/编辑时始终先经 MCPServerSecurityPolicy 校验再写入 Keychain，防止无效配置污染凭据文件。
//

import Foundation

public struct ListMCPServersUseCase: Sendable {
    private let repository: MCPServerRepository

    public init(repository: MCPServerRepository) {
        self.repository = repository
    }

    public func execute() async throws -> [MCPServer] {
        try await repository.list()
    }
}

public struct SaveMCPServerUseCase: Sendable {
    private let repository: MCPServerRepository
    private let mcpService: MCPService
    private let keychainService: KeychainService

    public init(repository: MCPServerRepository, mcpService: MCPService, keychainService: KeychainService) {
        self.repository = repository
        self.mcpService = mcpService
        self.keychainService = keychainService
    }

    public func execute(
        id: String?,
        name: String,
        transportType: MCPTransportType,
        capability: MCPServerCapability = .generic,
        command: String?,
        arguments: String?,
        url: String?,
        preferredToolName: String?,
        environmentSecrets: [String: String]? = nil,
        preservedSecretKeys: Set<String>? = nil,
        isEnabled: Bool
    ) async throws -> MCPServer {
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedName.isEmpty else {
            throw AppError.database("服务器名称不能为空")
        }

        let serverId = id ?? UUID().uuidString
        let now = Date()

        let existing = try await repository.find(id: serverId)
        let createdAt = existing?.createdAt ?? now
        let resolvedIsEnabled = isEnabled
        let existingRefs = existing?.environmentSecretRefs ?? [:]

        let candidateEnvironmentRefs = buildCandidateRefs(
            serverID: serverId,
            existingRefs: existingRefs,
            environmentSecrets: environmentSecrets,
            preservedSecretKeys: preservedSecretKeys
        )

        let candidateServer = MCPServer(
            id: serverId,
            name: trimmedName,
            transportType: transportType,
            capability: capability,
            command: command?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty,
            arguments: arguments?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty,
            url: url?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty,
            preferredToolName: preferredToolName?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty,
            environmentSecretRefs: candidateEnvironmentRefs,
            isEnabled: resolvedIsEnabled,
            createdAt: createdAt,
            updatedAt: now
        )
        try MCPServerSecurityPolicy.validateForSave(candidateServer)

        let environmentSecretRefs = try saveEnvironmentSecrets(
            serverID: serverId,
            existingRefs: existingRefs,
            environmentSecrets: environmentSecrets,
            preservedSecretKeys: preservedSecretKeys
        )

        let server = MCPServer(
            id: candidateServer.id,
            name: candidateServer.name,
            transportType: candidateServer.transportType,
            capability: candidateServer.capability,
            command: candidateServer.command,
            arguments: candidateServer.arguments,
            url: candidateServer.url,
            preferredToolName: candidateServer.preferredToolName,
            environmentSecretRefs: environmentSecretRefs,
            isEnabled: candidateServer.isEnabled,
            createdAt: candidateServer.createdAt,
            updatedAt: candidateServer.updatedAt
        )

        try await repository.save(server)
        try await mcpService.reloadServers()
        return server
    }

    private func buildCandidateRefs(
        serverID: String,
        existingRefs: [String: String],
        environmentSecrets: [String: String]?,
        preservedSecretKeys: Set<String>?
    ) -> [String: String] {
        var refs: [String: String] = [:]
        if let preservedSecretKeys {
            for key in preservedSecretKeys {
                if let account = existingRefs[key] {
                    refs[key] = account
                }
            }
        } else if environmentSecrets == nil {
            refs = existingRefs
        }

        if let environmentSecrets {
            for (rawName, rawValue) in environmentSecrets {
                let name = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
                let value = rawValue.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !name.isEmpty, !value.isEmpty else {
                    continue
                }
                refs[name] = "mcp.\(serverID).env.\(name)"
            }
        }
        return refs
    }

    private func saveEnvironmentSecrets(
        serverID: String,
        existingRefs: [String: String],
        environmentSecrets: [String: String]?,
        preservedSecretKeys: Set<String>?
    ) throws -> [String: String] {
        if environmentSecrets == nil && preservedSecretKeys == nil {
            return existingRefs
        }
        var refs: [String: String] = [:]
        if let preservedSecretKeys {
            for key in preservedSecretKeys {
                if let account = existingRefs[key] {
                    refs[key] = account
                }
            }
        }
        if let environmentSecrets {
            for (rawName, rawValue) in environmentSecrets {
                let name = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
                let value = rawValue.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !name.isEmpty, !value.isEmpty else {
                    continue
                }
                let account = "mcp.\(serverID).env.\(name)"
                try keychainService.saveSecret(value, service: KeychainConstants.mcpEnvironmentService, account: account)
                refs[name] = account
            }
        }
        for (_, account) in existingRefs where !refs.values.contains(account) {
            try? keychainService.deleteSecret(service: KeychainConstants.mcpEnvironmentService, account: account)
        }
        return refs
    }
}

public struct DeleteMCPServerUseCase: Sendable {
    private let repository: MCPServerRepository
    private let mcpService: MCPService
    private let keychainService: KeychainService

    public init(repository: MCPServerRepository, mcpService: MCPService, keychainService: KeychainService) {
        self.repository = repository
        self.mcpService = mcpService
        self.keychainService = keychainService
    }

    public func execute(id: String) async throws {
        let existing = try await repository.find(id: id)
        if let existing {
            for account in existing.environmentSecretRefs.values {
                try? keychainService.deleteSecret(service: KeychainConstants.mcpEnvironmentService, account: account)
            }
        }
        try await repository.delete(id: id)
        try await mcpService.reloadServers()
    }
}

public struct ToggleMCPServerUseCase: Sendable {
    private let repository: MCPServerRepository
    private let mcpService: MCPService

    public init(repository: MCPServerRepository, mcpService: MCPService) {
        self.repository = repository
        self.mcpService = mcpService
    }

    public func execute(id: String) async throws -> MCPServer {
        guard var server = try await repository.find(id: id) else {
            throw AppError.notFound("未找到指定的 MCP 服务器配置")
        }
        server.isEnabled.toggle()
        server.updatedAt = Date()
        try MCPServerSecurityPolicy.validateForEnable(server)
        try await repository.save(server)
        try await mcpService.reloadServers()
        return server
    }
}

public struct ReconnectMCPServerUseCase: Sendable {
    private let mcpService: MCPService

    public init(mcpService: MCPService) {
        self.mcpService = mcpService
    }

    public func execute(id: String) async throws {
        try await mcpService.reconnectServer(id: id)
    }
}

public struct TestMCPServerUseCase: Sendable {
    private let mcpService: MCPService

    public init(mcpService: MCPService) {
        self.mcpService = mcpService
    }

    public func execute(
        server: MCPServer,
        environmentOverrides: [String: String]? = nil
    ) async throws -> [LLMTool] {
        try await mcpService.testConnection(server: server, environmentOverrides: environmentOverrides)
    }
}

public struct LoadAgentToolsStatusUseCase: Sendable {
    private let toolExecutor: LLMToolExecutor
    private let mcpService: MCPService

    public init(toolExecutor: LLMToolExecutor, mcpService: MCPService) {
        self.toolExecutor = toolExecutor
        self.mcpService = mcpService
    }

    public func execute(context: LLMToolExecutionContext? = nil) async -> AgentToolsSummary {
        let tools: [LLMTool]
        if let context {
            tools = await toolExecutor.getTools(for: context)
        } else {
            tools = await toolExecutor.getTools()
        }
        let builtInCount = tools.filter { AgentToolStep.isBuiltInToolName($0.name) }.count
        let statuses = await mcpService.serverStatuses()
        let connectedCount = statuses.filter { $0.state == .connected }.count
        let failedCount = statuses.filter { $0.state == .failed }.count
        let externalCount = tools.filter { !AgentToolStep.isBuiltInToolName($0.name) }.count
        let hasVision = await mcpService.hasActiveServer(capability: .vision)
        return AgentToolsSummary(
            builtInToolCount: builtInCount,
            connectedMCPServerCount: connectedCount,
            failedMCPServerCount: failedCount,
            externalToolCount: externalCount,
            hasActiveVisionMCP: hasVision,
            serverStatuses: statuses,
            availableTools: tools.map { MCPDiscoveredToolSummary(name: $0.name, description: $0.description) }
        )
    }
}

public struct ImportMCPServersFromJSONUseCase: Sendable {
    private let repository: MCPServerRepository
    private let mcpService: MCPService
    private let keychainService: KeychainService

    public init(
        repository: MCPServerRepository,
        mcpService: MCPService,
        keychainService: KeychainService
    ) {
        self.repository = repository
        self.mcpService = mcpService
        self.keychainService = keychainService
    }

    private struct RawServerEntry: Decodable {
        let name: String?
        let type: String?
        let transport: String?
        let transportType: String?
        let command: String?
        let args: [String]?
        let arguments: String?
        let url: String?
        let env: [String: String]?
        let headers: [String: String]?
        let disabled: Bool?
        let enabled: Bool?
        let capability: String?
        let preferredToolName: String?
    }

    private struct RootContainer: Decodable {
        let mcpServers: [String: RawServerEntry]?
        let servers: [String: RawServerEntry]?
    }

    public func execute(jsonString: String) async throws -> [MCPServer] {
        let trimmed = jsonString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let data = trimmed.data(using: .utf8) else {
            throw AppError.validation("MCP JSON 内容不能为空。")
        }

        let decoder = JSONDecoder()
        var namedEntries: [(name: String, entry: RawServerEntry)] = []

        if let root = try? decoder.decode(RootContainer.self, from: data),
           let map = root.mcpServers ?? root.servers,
           !map.isEmpty {
            namedEntries = map.keys.sorted().compactMap { key in
                map[key].map { (name: key, entry: $0) }
            }
        } else if let array = try? decoder.decode([RawServerEntry].self, from: data), !array.isEmpty {
            namedEntries = array.enumerated().map { idx, entry in
                let fallback = entry.name?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty ?? "MCP-\(idx + 1)"
                return (name: fallback, entry: entry)
            }
        } else if let single = try? decoder.decode(RawServerEntry.self, from: data),
                  (single.command != nil || single.url != nil) {
            let fallback = single.name?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty ?? "导入的 MCP 服务"
            namedEntries = [(name: fallback, entry: single)]
        } else {
            throw AppError.validation("未能识别 MCP JSON 格式。支持 Claude Desktop / Cursor 的 mcpServers 格式。")
        }

        guard !namedEntries.isEmpty else {
            throw AppError.validation("JSON 中未包含任何 MCP 服务定义。")
        }

        var validatedCandidates: [(server: MCPServer, secrets: [String: String])] = []
        let now = Date()

        for (defaultName, entry) in namedEntries {
            let resolvedName = entry.name?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty ?? defaultName
            let serverID = UUID().uuidString
            let transport = resolveTransportType(for: entry)
            let capability: MCPServerCapability = entry.capability?.lowercased() == "vision" ? .vision : .generic
            let isEnabled = entry.enabled ?? (entry.disabled.map { !$0 } ?? true)

            let formattedArgs: String?
            if let rawArgs = entry.args, !rawArgs.isEmpty {
                formattedArgs = rawArgs.map(shellQuotedArgument).joined(separator: " ")
            } else {
                formattedArgs = entry.arguments?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
            }

            var secrets: [String: String] = [:]
            if let env = entry.env {
                for (k, v) in env {
                    let cleanKey = k.trimmingCharacters(in: .whitespacesAndNewlines)
                    let cleanVal = v.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !cleanKey.isEmpty && !cleanVal.isEmpty {
                        secrets[cleanKey] = cleanVal
                    }
                }
            }
            if let headers = entry.headers {
                for (k, v) in headers {
                    let cleanKey = k.trimmingCharacters(in: .whitespacesAndNewlines)
                    let cleanVal = v.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !cleanKey.isEmpty, !cleanVal.isEmpty else { continue }
                    let upper = cleanKey.uppercased()
                    if upper == "AUTHORIZATION" {
                        secrets["AUTHORIZATION"] = cleanVal
                    } else if upper == "X-API-KEY" {
                        secrets["MCP_API_KEY"] = cleanVal
                    } else {
                        let normalizedHeaderKey = "HEADER_" + cleanKey.replacingOccurrences(of: "-", with: "_")
                        secrets[normalizedHeaderKey] = cleanVal
                    }
                }
            }

            var refs: [String: String] = [:]
            for key in secrets.keys {
                refs[key] = "mcp.\(serverID).env.\(key)"
            }

            let candidate = MCPServer(
                id: serverID,
                name: resolvedName,
                transportType: transport,
                capability: capability,
                command: entry.command?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty,
                arguments: formattedArgs,
                url: entry.url?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty,
                preferredToolName: entry.preferredToolName?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty,
                environmentSecretRefs: refs,
                isEnabled: isEnabled,
                createdAt: now,
                updatedAt: now
            )
            try MCPServerSecurityPolicy.validateForSave(candidate)
            validatedCandidates.append((candidate, secrets))
        }

        var savedServers: [MCPServer] = []
        savedServers.reserveCapacity(validatedCandidates.count)
        for (server, secrets) in validatedCandidates {
            for (key, value) in secrets {
                if let account = server.environmentSecretRefs[key] {
                    try keychainService.saveSecret(value, service: KeychainConstants.mcpEnvironmentService, account: account)
                }
            }
            try await repository.save(server)
            savedServers.append(server)
        }

        try await mcpService.reloadServers()
        return savedServers
    }

    private func resolveTransportType(for entry: RawServerEntry) -> MCPTransportType {
        let rawType = (entry.transportType ?? entry.transport ?? entry.type ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        if rawType == "sse" {
            return .sse
        }
        if rawType == "http" || rawType == "streamablehttp" || rawType == "streamable_http" || rawType == "streamable-http" {
            return .streamableHTTP
        }
        if let url = entry.url?.trimmingCharacters(in: .whitespacesAndNewlines), !url.isEmpty {
            if url.lowercased().hasSuffix("/sse") {
                return .sse
            }
            return .streamableHTTP
        }
        return .stdio
    }

    private func shellQuotedArgument(_ arg: String) -> String {
        guard arg.contains(" ") || arg.contains("\"") || arg.contains("'") else {
            return arg
        }
        let escaped = arg.replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
        return "\"\(escaped)\""
    }
}

private extension String {
    var nilIfEmpty: String? {
        let trimmed = trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}
