//
//  MCPServerUseCases.swift
//  PaperReaderCore
//
//  作用：实现 MCP 服务器配置管理的四个应用层用例：列表、保存、删除、状态切换。
//  运行：被 Settings/Agent 相关的 Presentation 层模型调用，用以管理智能体的外部工具服务列表。
//  输入：方法参数接收服务器的配置参数（名称、传输方式、命令、参数、SSE 链接等）。
//  输出：返回相应的 MCPServer 实体或数组，并在服务器修改后触发 MCP 服务的重连。
//  注意事项：当服务器启用状态或配置修改后，将调用 MCPService 的 reloadServers 触发物理重连。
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
        let resolvedIsEnabled = existing == nil ? false : isEnabled
        let candidateEnvironmentRefs: [String: String]
        if let environmentSecrets {
            var refs: [String: String] = [:]
            for (rawName, rawValue) in environmentSecrets {
                let name = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
                let value = rawValue.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !name.isEmpty, !value.isEmpty else {
                    continue
                }
                refs[name] = "mcp.\(serverId).env.\(name)"
            }
            candidateEnvironmentRefs = refs
        } else {
            candidateEnvironmentRefs = existing?.environmentSecretRefs ?? [:]
        }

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
            existingRefs: existing?.environmentSecretRefs ?? [:],
            environmentSecrets: environmentSecrets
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
        
        // 保存后，异步告知 MCPService 重新加载已配置的服务器
        try await mcpService.reloadServers()
        
        return server
    }

    private func saveEnvironmentSecrets(
        serverID: String,
        existingRefs: [String: String],
        environmentSecrets: [String: String]?
    ) throws -> [String: String] {
        guard let environmentSecrets else {
            return existingRefs
        }
        var refs: [String: String] = [:]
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

private extension String {
    var nilIfEmpty: String? {
        let trimmed = trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}
