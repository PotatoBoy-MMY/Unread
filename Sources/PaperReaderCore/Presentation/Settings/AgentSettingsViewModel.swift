//
//  AgentSettingsViewModel.swift
//  PaperReaderCore
//
//  作用：作为 AgentSettingsView 的视图模型，统一管理 Skill 模板、导入导出与 MCP 服务配置、重连、单服测试及批量 JSON 导入。
//  运行：配合 AgentSettingsView，在 UI 上驱动技能与 MCP 服务的状态更新，并向对话面板广播变更通知。
//  输入：方法接收 Skill 模板/JSON/Markdown 内容以及 MCP 配置参数、键值对环境变量覆盖和 JSON 导入文本。
//  输出：发布 skills、mcpServers、mcpStatuses、per-server busyMCPServerIDs、测试诊断结果与表单错误。
//  注意事项：保存失败时保留表单不丢弃输入；所有数据变更均通过 UseCases 执行并广播通知保持跨页面同步。
//

import SwiftUI
import Combine

@MainActor
public final class AgentSettingsViewModel: ObservableObject {
    private let listSkillsUseCase: ListSkillsUseCase
    private let saveSkillUseCase: SaveSkillUseCase
    private let deleteSkillUseCase: DeleteSkillUseCase
    private let importSkillUseCase: ImportSkillUseCase
    private let exportSkillsUseCase: ExportSkillsUseCase

    private let listMCPServersUseCase: ListMCPServersUseCase
    private let saveMCPServerUseCase: SaveMCPServerUseCase
    private let deleteMCPServerUseCase: DeleteMCPServerUseCase
    private let toggleMCPServerUseCase: ToggleMCPServerUseCase
    private let reconnectMCPServerUseCase: ReconnectMCPServerUseCase
    private let testMCPServerUseCase: TestMCPServerUseCase
    private let importMCPServersUseCase: ImportMCPServersFromJSONUseCase?
    private let mcpService: MCPService

    @Published public var skills: [Skill] = []
    @Published public var mcpServers: [MCPServer] = []
    @Published public private(set) var mcpStatuses: [String: MCPServerRuntimeStatus] = [:]
    @Published public private(set) var testingMCPServerID: String? = nil
    @Published public private(set) var busyMCPServerIDs: Set<String> = []
    @Published public private(set) var mcpTestResults: [String: String] = [:]
    @Published public var isLoading: Bool = false
    @Published public var errorMessage: String? = nil

    public init(
        listSkillsUseCase: ListSkillsUseCase,
        saveSkillUseCase: SaveSkillUseCase,
        deleteSkillUseCase: DeleteSkillUseCase,
        importSkillUseCase: ImportSkillUseCase,
        exportSkillsUseCase: ExportSkillsUseCase = ExportSkillsUseCase(),
        listMCPServersUseCase: ListMCPServersUseCase,
        saveMCPServerUseCase: SaveMCPServerUseCase,
        deleteMCPServerUseCase: DeleteMCPServerUseCase,
        toggleMCPServerUseCase: ToggleMCPServerUseCase,
        reconnectMCPServerUseCase: ReconnectMCPServerUseCase? = nil,
        testMCPServerUseCase: TestMCPServerUseCase? = nil,
        importMCPServersUseCase: ImportMCPServersFromJSONUseCase? = nil,
        mcpService: MCPService
    ) {
        self.listSkillsUseCase = listSkillsUseCase
        self.saveSkillUseCase = saveSkillUseCase
        self.deleteSkillUseCase = deleteSkillUseCase
        self.importSkillUseCase = importSkillUseCase
        self.exportSkillsUseCase = exportSkillsUseCase
        self.listMCPServersUseCase = listMCPServersUseCase
        self.saveMCPServerUseCase = saveMCPServerUseCase
        self.deleteMCPServerUseCase = deleteMCPServerUseCase
        self.toggleMCPServerUseCase = toggleMCPServerUseCase
        self.reconnectMCPServerUseCase = reconnectMCPServerUseCase ?? ReconnectMCPServerUseCase(mcpService: mcpService)
        self.testMCPServerUseCase = testMCPServerUseCase ?? TestMCPServerUseCase(mcpService: mcpService)
        self.importMCPServersUseCase = importMCPServersUseCase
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
        busyMCPServerIDs.insert(server.id)
        errorMessage = nil
        defer {
            testingMCPServerID = nil
            busyMCPServerIDs.remove(server.id)
        }

        do {
            let tools = try await testMCPServerUseCase.execute(server: server, environmentOverrides: nil)
            mcpTestResults[server.id] = formatTestSuccessMessage(tools: tools)
            await refreshMCPStatuses()
        } catch {
            mcpTestResults[server.id] = "测试失败：\(error.localizedDescription)"
            errorMessage = error.localizedDescription
        }
    }

    public func testDraftMCPServer(
        existingServerID: String?,
        name: String,
        transportType: MCPTransportType,
        capability: MCPServerCapability,
        command: String?,
        arguments: String?,
        url: String?,
        preferredToolName: String?,
        environmentOverrides: [String: String],
        preservedSecretKeys: Set<String>
    ) async -> Result<[LLMTool], Error> {
        let now = Date()
        let existingRefs = existingServerID.flatMap { id in
            mcpServers.first(where: { $0.id == id })?.environmentSecretRefs
        } ?? [:]
        var candidateRefs: [String: String] = [:]
        for key in preservedSecretKeys {
            if let ref = existingRefs[key] {
                candidateRefs[key] = ref
            }
        }
        let serverID = existingServerID ?? UUID().uuidString
        for (rawKey, rawVal) in environmentOverrides {
            let key = rawKey.trimmingCharacters(in: .whitespacesAndNewlines)
            let val = rawVal.trimmingCharacters(in: .whitespacesAndNewlines)
            if !key.isEmpty && !val.isEmpty {
                candidateRefs[key] = "mcp.\(serverID).env.\(key)"
            }
        }
        let candidate = MCPServer(
            id: serverID,
            name: name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "测试连接" : name.trimmingCharacters(in: .whitespacesAndNewlines),
            transportType: transportType,
            capability: capability,
            command: command?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty,
            arguments: arguments?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty,
            url: url?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty,
            preferredToolName: preferredToolName?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty,
            environmentSecretRefs: candidateRefs,
            isEnabled: true,
            createdAt: now,
            updatedAt: now
        )
        do {
            let tools = try await testMCPServerUseCase.execute(
                server: candidate,
                environmentOverrides: environmentOverrides
            )
            return .success(tools)
        } catch {
            return .failure(error)
        }
    }

    public func formatTestSuccessMessage(tools: [LLMTool]) -> String {
        if tools.isEmpty {
            return "连接正常 · 暂无声明工具"
        }
        let preview = tools.map(\.name).prefix(5).joined(separator: ", ")
        let suffix = tools.count > 5 ? " 等 \(tools.count) 个工具" : "（共 \(tools.count) 个工具）"
        return "连接正常 · \(preview)\(suffix)"
    }

    // --- 技能管理 ---

    @discardableResult
    public func createSkill(name: String, description: String, systemPrompt: String) async -> String? {
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }
        do {
            _ = try await saveSkillUseCase.execute(
                id: nil,
                name: name,
                description: description,
                systemPrompt: systemPrompt
            )
            skills = try await listSkillsUseCase.execute()
            postSkillsDidChange()
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    @discardableResult
    public func updateSkill(id: String, name: String, description: String, systemPrompt: String) async -> String? {
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }
        do {
            _ = try await saveSkillUseCase.execute(
                id: id,
                name: name,
                description: description,
                systemPrompt: systemPrompt
            )
            skills = try await listSkillsUseCase.execute()
            postSkillsDidChange()
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    public func duplicateSkill(_ skill: Skill) async {
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }
        do {
            _ = try await saveSkillUseCase.execute(
                id: nil,
                name: "\(skill.name) 副本",
                description: skill.description,
                systemPrompt: skill.systemPrompt
            )
            skills = try await listSkillsUseCase.execute()
            postSkillsDidChange()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    public func deleteSkill(id: String) async {
        isLoading = true
        errorMessage = nil
        do {
            try await deleteSkillUseCase.execute(id: id)
            skills = try await listSkillsUseCase.execute()
            postSkillsDidChange()
        } catch {
            errorMessage = error.localizedDescription
        }
        isLoading = false
    }

    public func importSkill(jsonString: String) async {
        await importSkills(content: jsonString, fileExtension: "json")
    }

    public func importSkills(content: String, fileExtension: String?) async {
        isLoading = true
        errorMessage = nil
        do {
            _ = try await importSkillUseCase.executeBatch(content: content, fileExtension: fileExtension)
            skills = try await listSkillsUseCase.execute()
            postSkillsDidChange()
        } catch {
            errorMessage = error.localizedDescription
        }
        isLoading = false
    }

    public func installBuiltInSkillTemplate(_ template: BuiltInSkillTemplate) async {
        isLoading = true
        errorMessage = nil
        do {
            let uniqueName = nextAvailableTemplateName(template.name)
            _ = try await saveSkillUseCase.execute(
                id: nil,
                name: uniqueName,
                description: template.description,
                systemPrompt: template.systemPrompt
            )
            skills = try await listSkillsUseCase.execute()
            postSkillsDidChange()
        } catch {
            errorMessage = error.localizedDescription
        }
        isLoading = false
    }

    public func installAllBuiltInSkillTemplates() async {
        isLoading = true
        errorMessage = nil
        do {
            let existingNames = Set(skills.map { $0.name.trimmingCharacters(in: .whitespacesAndNewlines) })
            for template in BuiltInSkillTemplates.all where !existingNames.contains(template.name) {
                _ = try await saveSkillUseCase.execute(
                    id: nil,
                    name: template.name,
                    description: template.description,
                    systemPrompt: template.systemPrompt
                )
            }
            skills = try await listSkillsUseCase.execute()
            postSkillsDidChange()
        } catch {
            errorMessage = error.localizedDescription
        }
        isLoading = false
    }

    public func exportSkillJSON(_ skill: Skill) -> String? {
        do {
            return try exportSkillsUseCase.execute(skills: [skill])
        } catch {
            errorMessage = error.localizedDescription
            return nil
        }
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
            postSkillsDidChange()
        } catch {
            errorMessage = error.localizedDescription
        }
        isLoading = false
    }

    private func nextAvailableTemplateName(_ baseName: String) -> String {
        let existingNames = Set(skills.map { $0.name.trimmingCharacters(in: .whitespacesAndNewlines) })
        if !existingNames.contains(baseName) {
            return baseName
        }
        var index = 2
        while existingNames.contains("\(baseName) (\(index))") {
            index += 1
        }
        return "\(baseName) (\(index))"
    }

    // --- MCP 服务器管理 ---

    @discardableResult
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
        preservedSecretKeys: Set<String>? = nil,
        isEnabled: Bool
    ) async -> String? {
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }
        do {
            let saved = try await saveMCPServerUseCase.execute(
                id: id,
                name: name,
                transportType: transportType,
                capability: capability,
                command: command,
                arguments: arguments,
                url: url,
                preferredToolName: preferredToolName,
                environmentSecrets: environmentSecrets,
                preservedSecretKeys: preservedSecretKeys,
                isEnabled: isEnabled
            )
            mcpTestResults.removeValue(forKey: saved.id)
            mcpServers = try await listMCPServersUseCase.execute()
            await refreshMCPStatuses()
            postMCPServersDidChange()
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    @discardableResult
    public func importMCPServers(jsonString: String) async -> String? {
        guard let importMCPServersUseCase else {
            return "当前环境未配置 MCP JSON 导入用例。"
        }
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }
        do {
            _ = try await importMCPServersUseCase.execute(jsonString: jsonString)
            mcpServers = try await listMCPServersUseCase.execute()
            await refreshMCPStatuses()
            postMCPServersDidChange()
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    public func deleteMCPServer(id: String) async {
        busyMCPServerIDs.insert(id)
        errorMessage = nil
        defer { busyMCPServerIDs.remove(id) }
        do {
            try await deleteMCPServerUseCase.execute(id: id)
            mcpServers = try await listMCPServersUseCase.execute()
            mcpTestResults.removeValue(forKey: id)
            await refreshMCPStatuses()
            postMCPServersDidChange()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    public func toggleMCPServer(id: String) async {
        busyMCPServerIDs.insert(id)
        errorMessage = nil
        defer { busyMCPServerIDs.remove(id) }
        do {
            _ = try await toggleMCPServerUseCase.execute(id: id)
            mcpServers = try await listMCPServersUseCase.execute()
            await refreshMCPStatuses()
            postMCPServersDidChange()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    public func reconnectMCPServer(id: String) async {
        busyMCPServerIDs.insert(id)
        errorMessage = nil
        defer { busyMCPServerIDs.remove(id) }
        do {
            try await reconnectMCPServerUseCase.execute(id: id)
            await refreshMCPStatuses()
            postMCPServersDidChange()
        } catch {
            await refreshMCPStatuses()
            errorMessage = error.localizedDescription
        }
    }

    public func triggerReload() async {
        isLoading = true
        errorMessage = nil
        do {
            try await mcpService.reloadServers()
            await refreshMCPStatuses()
            postMCPServersDidChange()
        } catch {
            errorMessage = error.localizedDescription
        }
        isLoading = false
    }

    private func postSkillsDidChange() {
        NotificationCenter.default.post(name: .paperReaderSkillsDidChange, object: nil)
    }

    private func postMCPServersDidChange() {
        NotificationCenter.default.post(name: .paperReaderMCPServersDidChange, object: nil)
    }
}

private extension String {
    var nilIfEmpty: String? {
        let trimmed = trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}
