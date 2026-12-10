//
//  AgentSettingsViewModel.swift
//  PaperReaderCore
//
//  作用：作为 AgentSettingsView 的视图模型，暴露技能（Skill）与 MCP 服务器列表的管理逻辑。
//  运行：配合 AgentSettingsView，在 UI 上驱动技能导入、新建以及 MCP 服务器的状态切换与保存。
//  输入：方法接受用户输入的技能、MCP 服务器的相关参数与 JSON。
//  输出：发布对应状态更新（skills, mcpServers, loading, errorMessage 等）。
//  注意事项：所有在视图层触发的数据操作均通过 UseCases 进行，操作成功后自动重新加载本地数据状态。
//

import SwiftUI
import Combine

@MainActor
public final class AgentSettingsViewModel: ObservableObject {
    private let listSkillsUseCase: ListSkillsUseCase
    private let saveSkillUseCase: SaveSkillUseCase
    private let deleteSkillUseCase: DeleteSkillUseCase
    private let importSkillUseCase: ImportSkillUseCase

    private let listMCPServersUseCase: ListMCPServersUseCase
    private let saveMCPServerUseCase: SaveMCPServerUseCase
    private let deleteMCPServerUseCase: DeleteMCPServerUseCase
    private let toggleMCPServerUseCase: ToggleMCPServerUseCase
    private let mcpService: MCPService

    @Published public var skills: [Skill] = []
    @Published public var mcpServers: [MCPServer] = []
    @Published public private(set) var mcpStatuses: [String: MCPServerRuntimeStatus] = [:]
    @Published public private(set) var testingMCPServerID: String? = nil
    @Published public private(set) var mcpTestResults: [String: String] = [:]
    @Published public var isLoading: Bool = false
    @Published public var errorMessage: String? = nil

    public init(
        listSkillsUseCase: ListSkillsUseCase,
        saveSkillUseCase: SaveSkillUseCase,
        deleteSkillUseCase: DeleteSkillUseCase,
        importSkillUseCase: ImportSkillUseCase,
        listMCPServersUseCase: ListMCPServersUseCase,
        saveMCPServerUseCase: SaveMCPServerUseCase,
        deleteMCPServerUseCase: DeleteMCPServerUseCase,
        toggleMCPServerUseCase: ToggleMCPServerUseCase,
        mcpService: MCPService
    ) {
        self.listSkillsUseCase = listSkillsUseCase
        self.saveSkillUseCase = saveSkillUseCase
        self.deleteSkillUseCase = deleteSkillUseCase
        self.importSkillUseCase = importSkillUseCase
        self.listMCPServersUseCase = listMCPServersUseCase
        self.saveMCPServerUseCase = saveMCPServerUseCase
        self.deleteMCPServerUseCase = deleteMCPServerUseCase
        self.toggleMCPServerUseCase = toggleMCPServerUseCase
        self.mcpService = mcpService
    }

    public func load() async {
        isLoading = true
        errorMessage = nil
        do {
            skills = try await listSkillsUseCase.execute()
            mcpServers = try await listMCPServersUseCase.execute()
            await refreshMCPStatuses()
        } catch {
            errorMessage = error.localizedDescription
        }

        isLoading = false
    }

    public func refreshMCPStatuses() async {
        let statuses = await mcpService.serverStatuses()
        mcpStatuses = Dictionary(uniqueKeysWithValues: statuses.map { ($0.serverID, $0) })
    }

    public func testMCPServer(_ server: MCPServer) async {
        testingMCPServerID = server.id
        errorMessage = nil
        defer { testingMCPServerID = nil }

        do {
            let tools = try await mcpService.testConnection(server: server)
            if tools.isEmpty {
                mcpTestResults[server.id] = "连接正常 · 暂无声明工具"
            } else {
                let preview = tools.map(\.name).prefix(5).joined(separator: ", ")
                let suffix = tools.count > 5 ? " 等 \(tools.count) 个工具" : "（共 \(tools.count) 个工具）"
                mcpTestResults[server.id] = "连接正常 · \(preview)\(suffix)"
            }
            await refreshMCPStatuses()
        } catch {
            mcpTestResults[server.id] = "测试失败：\(error.localizedDescription)"
            errorMessage = error.localizedDescription
        }
    }

    // --- 技能管理 ---
    public func createSkill(name: String, description: String, systemPrompt: String) async {
        isLoading = true
        errorMessage = nil
        do {
            _ = try await saveSkillUseCase.execute(
                id: nil,
                name: name,
                description: description,
                systemPrompt: systemPrompt
            )
            skills = try await listSkillsUseCase.execute()
        } catch {
            errorMessage = error.localizedDescription
        }
        isLoading = false
    }

    public func updateSkill(id: String, name: String, description: String, systemPrompt: String) async {
        isLoading = true
        errorMessage = nil
        do {
            _ = try await saveSkillUseCase.execute(
                id: id,
                name: name,
                description: description,
                systemPrompt: systemPrompt
            )
            skills = try await listSkillsUseCase.execute()
        } catch {
            errorMessage = error.localizedDescription
        }
        isLoading = false
    }

    public func deleteSkill(id: String) async {
        isLoading = true
        errorMessage = nil
        do {
            try await deleteSkillUseCase.execute(id: id)
            skills = try await listSkillsUseCase.execute()
        } catch {
            errorMessage = error.localizedDescription
        }
        isLoading = false
    }

    public func importSkill(jsonString: String) async {
        isLoading = true
        errorMessage = nil
        do {
            _ = try await importSkillUseCase.execute(jsonString: jsonString)
            skills = try await listSkillsUseCase.execute()
        } catch {
            errorMessage = error.localizedDescription
        }
        isLoading = false
    }

    public func installSkill(skill: Skill) async {
        isLoading = true
        errorMessage = nil
        do {
            _ = try await saveSkillUseCase.execute(
                id: skill.id,
                name: skill.name,
                description: skill.description,
                systemPrompt: skill.systemPrompt
            )
            skills = try await listSkillsUseCase.execute()
        } catch {
            errorMessage = error.localizedDescription
        }
        isLoading = false
    }

    // --- MCP 服务器管理 ---
    public func saveMCPServer(
        id: String?,
        name: String,
        transportType: MCPTransportType,
        capability: MCPServerCapability,
        command: String?,
        arguments: String?,
        url: String?,
        preferredToolName: String?,
        environmentSecrets: [String: String]?,
        isEnabled: Bool
    ) async {
        isLoading = true
        errorMessage = nil
        do {
            _ = try await saveMCPServerUseCase.execute(
                id: id,
                name: name,
                transportType: transportType,
                capability: capability,
                command: command,
                arguments: arguments,
                url: url,
                preferredToolName: preferredToolName,
                environmentSecrets: environmentSecrets,
                isEnabled: isEnabled
            )
            mcpServers = try await listMCPServersUseCase.execute()
            await refreshMCPStatuses()
        } catch {
            errorMessage = error.localizedDescription
        }
        isLoading = false
    }

    public func deleteMCPServer(id: String) async {
        isLoading = true
        errorMessage = nil
        do {
            try await deleteMCPServerUseCase.execute(id: id)
            mcpServers = try await listMCPServersUseCase.execute()
            mcpTestResults.removeValue(forKey: id)
            await refreshMCPStatuses()
        } catch {
            errorMessage = error.localizedDescription
        }
        isLoading = false
    }

    public func toggleMCPServer(id: String) async {
        isLoading = true
        errorMessage = nil
        do {
            _ = try await toggleMCPServerUseCase.execute(id: id)
            mcpServers = try await listMCPServersUseCase.execute()
            await refreshMCPStatuses()
        } catch {
            errorMessage = error.localizedDescription
        }
        isLoading = false
    }

    public func triggerReload() async {
        isLoading = true
        errorMessage = nil
        do {
            try await mcpService.reloadServers()
            await refreshMCPStatuses()
        } catch {
            errorMessage = error.localizedDescription
        }
        isLoading = false
    }
}
