//
//  AgentSettingsView.swift
//  PaperReaderCore
//
//  作用：实现技能（Skill）与 MCP 协议服务器配置的用户界面。
//  运行：嵌入在系统设置菜单下，由 SettingsView 导航引入。
//  输入：配合 AgentSettingsViewModel。
//  输出：展示可配置的 Skills 及 MCP 列表，并允许添加、编辑与导入。
//  注意事项：由于需要支持 Skill 文件导入，本文件包含了 NSOpenPanel 调用的 macOS 原生能力。
//

import SwiftUI
import AppKit

private enum MCPEnvironmentSecretInput {
    case valid([String: String]?)
    case invalid
}

struct AgentSettingsView: View {
    @StateObject private var viewModel: AgentSettingsViewModel
    private let onBack: (() -> Void)?
    @EnvironmentObject private var themeManager: ThemeManager
    @Environment(\.colorScheme) private var colorScheme

    // 状态量：新建/编辑技能表单
    @State private var isShowingSkillSheet = false
    @State private var editingSkillID: String? = nil
    @State private var skillName = ""
    @State private var skillDesc = ""
    @State private var skillPrompt = ""

    // 状态量：新建/编辑 MCP 表单
    @State private var isShowingMCPSheet = false
    @State private var editingMCPID: String? = nil
    @State private var mcpName = ""
    @State private var mcpTransport: MCPTransportType = .stdio
    @State private var mcpCapability: MCPServerCapability = .generic
    @State private var mcpCommand = ""
    @State private var mcpArguments = ""
    @State private var mcpURL = ""
    @State private var mcpPreferredToolName = ""
    @State private var mcpEnvironmentJSON = ""
    @State private var mcpFormError: String? = nil

    // 状态量：删除二次确认
    @State private var isConfirmingSkillDelete = false
    @State private var skillToDelete: String? = nil
    @State private var isConfirmingMCPDelete = false
    @State private var mcpToDelete: String? = nil

    init(container: AppContainer, onBack: (() -> Void)? = nil) {
        self.onBack = onBack

        let listSkills = ListSkillsUseCase(repository: container.skillRepository)
        let saveSkill = SaveSkillUseCase(repository: container.skillRepository)
        let deleteSkill = DeleteSkillUseCase(repository: container.skillRepository)
        let importSkill = ImportSkillUseCase(saveSkillUseCase: saveSkill)

        let listServers = ListMCPServersUseCase(repository: container.mcpServerRepository)
        let saveServer = container.saveMCPServerUseCase
        let deleteServer = container.deleteMCPServerUseCase
        let toggleServer = ToggleMCPServerUseCase(repository: container.mcpServerRepository, mcpService: container.mcpService)

        _viewModel = StateObject(wrappedValue: AgentSettingsViewModel(
            listSkillsUseCase: listSkills,
            saveSkillUseCase: saveSkill,
            deleteSkillUseCase: deleteSkill,
            importSkillUseCase: importSkill,
            listMCPServersUseCase: listServers,
            saveMCPServerUseCase: saveServer,
            deleteMCPServerUseCase: deleteServer,
            toggleMCPServerUseCase: toggleServer,
            mcpService: container.mcpService
        ))
    }

    var body: some View {
        let tokens = themeManager.tokens(for: colorScheme)

        VStack(alignment: .leading, spacing: 0) {
            SettingsSubpageHeader(title: "工具箱", tokens: tokens, onBack: onBack) {
                if viewModel.isLoading {
                    ProgressView()
                        .controlSize(.small)
                }
            }
            content(tokens: tokens)
        }
        .background(tokens.backgroundPrimary)
        .task {
            await viewModel.load()
        }
        .sheet(isPresented: $isShowingSkillSheet) {
            skillFormSheet(tokens: tokens)
        }
        .sheet(isPresented: $isShowingMCPSheet) {
            mcpFormSheet(tokens: tokens)
        }
        .alert("操作失败", isPresented: errorBinding) {
            Button("确定", role: .cancel) {}
        } message: {
            Text(viewModel.errorMessage ?? "")
        }
    }

    private func content(tokens: ThemeTokens) -> some View {
        PaperScrollView {
            PaperContentColumn(maxWidth: 880) {
                VStack(alignment: .leading, spacing: PaperSpacing.md) {
                    skillsSection(tokens: tokens)
                    mcpSection(tokens: tokens)
                }
                .padding(PaperSpacing.xl)
            }
        }
    }

    // --- Skills Section ---
    private func skillsSection(tokens: ThemeTokens) -> some View {
        PaperCard(tokens: tokens, padding: PaperSpacing.lg) {
            VStack(alignment: .leading, spacing: PaperSpacing.md) {
                PaperSectionHeader(
                    tokens: tokens,
                    title: "Skill",
                    countText: "\(viewModel.skills.count) 个",
                    systemImage: "lightbulb"
                ) {
                    HStack(spacing: PaperSpacing.sm) {
                        Button {
                            editingSkillID = nil
                            skillName = ""
                            skillDesc = ""
                            skillPrompt = ""
                            isShowingSkillSheet = true
                        } label: {
                            Label("新建技能", systemImage: "plus")
                        }
                        .buttonStyle(PaperGlassButtonStyle(.secondary, compact: true))

                        Button {
                            importSkillFileDialog()
                        } label: {
                            Label("导入技能", systemImage: "square.and.arrow.down")
                        }
                        .buttonStyle(PaperGlassButtonStyle(.secondary, compact: true))
                    }
                }

                PaperDivider(tokens: tokens, strength: .subtle)

                if viewModel.skills.isEmpty {
                    PaperEmptyState(
                        tokens: tokens,
                        systemImage: "lightbulb",
                        title: "暂无自定义技能",
                        expandsVertically: false
                    )
                } else {
                    LazyVStack(spacing: PaperSpacing.sm) {
                        ForEach(viewModel.skills) { skill in
                            HStack(spacing: PaperSpacing.md) {
                                Image(systemName: "lightbulb.fill")
                                    .foregroundStyle(tokens.accent)
                                    .font(.body)
                                    .frame(width: 32, height: 32)
                                    .background(
                                        tokens.backgroundElevated,
                                        in: RoundedRectangle(cornerRadius: PaperRadius.sm, style: .continuous)
                                    )
                                    .overlay {
                                        RoundedRectangle(cornerRadius: PaperRadius.sm, style: .continuous)
                                            .strokeBorder(tokens.borderSubtle, lineWidth: 1)
                                    }
                                    .accessibilityHidden(true)

                                VStack(alignment: .leading, spacing: 3) {
                                    Text(skill.name)
                                        .font(.body.weight(.medium))
                                        .foregroundStyle(tokens.textPrimary)
                                    if !skill.description.isEmpty {
                                        Text(skill.description)
                                            .font(.caption)
                                            .foregroundStyle(tokens.textSecondary)
                                            .lineLimit(2)
                                    }
                                }
                                Spacer()

                                PaperIconButton(tokens: tokens, systemImage: "pencil", label: "编辑技能") {
                                    editingSkillID = skill.id
                                    skillName = skill.name
                                    skillDesc = skill.description
                                    skillPrompt = skill.systemPrompt
                                    isShowingSkillSheet = true
                                }

                                PaperIconButton(
                                    tokens: tokens,
                                    systemImage: "trash",
                                    label: "删除技能",
                                    isDestructive: true
                                ) {
                                    skillToDelete = skill.id
                                    isConfirmingSkillDelete = true
                                }
                            }
                            .padding(PaperSpacing.md)
                            .background(
                                tokens.backgroundSecondary.opacity(0.48),
                                in: RoundedRectangle(cornerRadius: PaperRadius.md, style: .continuous)
                            )
                            .overlay {
                                RoundedRectangle(cornerRadius: PaperRadius.md, style: .continuous)
                                    .strokeBorder(tokens.borderSubtle, lineWidth: 1)
                            }
                        }
                    }
                }
            }
        }
        .destructiveConfirm(
            "删除技能",
            message: "删除后无法恢复，已选用该 Skill 的对话将退回默认助手。",
            isPresented: $isConfirmingSkillDelete
        ) {
            guard let id = skillToDelete else { return }
            Task { await viewModel.deleteSkill(id: id) }
        }
    }

    // --- MCP Section ---
    private func mcpSection(tokens: ThemeTokens) -> some View {
        PaperCard(tokens: tokens, padding: PaperSpacing.lg) {
            VStack(alignment: .leading, spacing: PaperSpacing.md) {
                PaperSectionHeader(
                    tokens: tokens,
                    title: "Model Context Protocol (MCP) 服务",
                    countText: "\(viewModel.mcpServers.count) 个",
                    systemImage: "puzzlepiece.extension"
                ) {
                    HStack(spacing: PaperSpacing.sm) {
                        Button {
                            Task {
                                await viewModel.triggerReload()
                            }
                        } label: {
                            Label("重载所有连接", systemImage: "arrow.clockwise")
                        }
                        .buttonStyle(PaperGlassButtonStyle(.secondary, compact: true))

                        Button {
                            editingMCPID = nil
                            mcpName = ""
                            mcpTransport = .stdio
                            mcpCapability = .generic
                            mcpCommand = ""
                            mcpArguments = ""
                            mcpURL = ""
                            mcpPreferredToolName = ""
                            mcpEnvironmentJSON = ""
                            mcpFormError = nil
                            isShowingMCPSheet = true
                        } label: {
                            Label("添加服务", systemImage: "plus")
                        }
                        .buttonStyle(PaperGlassButtonStyle(.secondary, compact: true))
                    }
                }

                PaperDivider(tokens: tokens, strength: .subtle)

                if viewModel.mcpServers.isEmpty {
                    PaperEmptyState(
                        tokens: tokens,
                        systemImage: "puzzlepiece.extension",
                        title: "未配置外部工具链",
                        expandsVertically: false
                    )
                } else {
                    LazyVStack(spacing: PaperSpacing.sm) {
                        ForEach(viewModel.mcpServers) { mcp in
                            let runtimeStatus = viewModel.mcpStatuses[mcp.id]
                            HStack(alignment: .top, spacing: PaperSpacing.md) {
                                Toggle("", isOn: Binding(
                                    get: { mcp.isEnabled },
                                    set: { _ in
                                        Task {
                                            await viewModel.toggleMCPServer(id: mcp.id)
                                        }
                                    }
                                ))
                                .toggleStyle(.switch)
                                .labelsHidden()
                                .accessibilityLabel("启用或停用 \(mcp.name)")

                                VStack(alignment: .leading, spacing: 4) {
                                    HStack(spacing: PaperSpacing.xs + 2) {
                                        Text(mcp.name)
                                            .font(.body.weight(.medium))
                                            .foregroundStyle(tokens.textPrimary)

                                        SettingsPillBadge(
                                            text: transportLabel(mcp.transportType),
                                            tokens: tokens
                                        )

                                        SettingsPillBadge(
                                            text: capabilityLabel(mcp.capability),
                                            tokens: tokens,
                                            tint: mcp.capability == .vision ? tokens.warning : nil
                                        )

                                        if let runtimeStatus {
                                            SettingsPillBadge(
                                                text: runtimeStatus.state.displayName,
                                                tokens: tokens,
                                                tint: statusTint(runtimeStatus.state, tokens: tokens)
                                            )
                                        }
                                    }
                                    if mcp.transportType == .stdio {
                                        Text("命令：\(mcp.command ?? "") \(mcp.arguments ?? "")")
                                            .font(.system(size: 10, design: .monospaced))
                                            .foregroundStyle(tokens.textSecondary)
                                            .lineLimit(1)
                                            .truncationMode(.middle)
                                            .textSelection(.enabled)
                                    } else {
                                        Text("端点：\(mcp.url ?? "")")
                                            .font(.system(size: 10, design: .monospaced))
                                            .foregroundStyle(tokens.textSecondary)
                                            .lineLimit(1)
                                            .truncationMode(.middle)
                                            .textSelection(.enabled)
                                    }

                                    if let tools = runtimeStatus?.toolNames, !tools.isEmpty {
                                        Text("已发现工具（\(tools.count)）：\(tools.joined(separator: ", "))")
                                            .font(.system(size: 10, design: .monospaced))
                                            .foregroundStyle(tokens.textSecondary)
                                            .lineLimit(2)
                                            .textSelection(.enabled)
                                    }

                                    if let testMessage = viewModel.mcpTestResults[mcp.id] {
                                        Text(testMessage)
                                            .font(.caption2)
                                            .foregroundStyle(testMessage.hasPrefix("连接正常") ? tokens.success : tokens.danger)
                                            .lineLimit(2)
                                    } else if let lastError = runtimeStatus?.lastError, !lastError.isEmpty {
                                        Text("错误：\(lastError)")
                                            .font(.caption2)
                                            .foregroundStyle(tokens.danger)
                                            .lineLimit(2)
                                    }
                                }
                                Spacer()

                                if viewModel.testingMCPServerID == mcp.id {
                                    ProgressView()
                                        .controlSize(.small)
                                        .frame(width: 28, height: 28)
                                } else {
                                    PaperIconButton(tokens: tokens, systemImage: "bolt.horizontal.circle", label: "测试连接") {
                                        Task {
                                            await viewModel.testMCPServer(mcp)
                                        }
                                    }
                                }

                                PaperIconButton(tokens: tokens, systemImage: "pencil", label: "编辑服务配置") {
                                    editingMCPID = mcp.id
                                    mcpName = mcp.name
                                    mcpTransport = mcp.transportType
                                    mcpCapability = mcp.capability
                                    mcpCommand = mcp.command ?? ""
                                    mcpArguments = mcp.arguments ?? ""
                                    mcpURL = mcp.url ?? ""
                                    mcpPreferredToolName = mcp.preferredToolName ?? ""
                                    mcpEnvironmentJSON = ""
                                    mcpFormError = nil
                                    isShowingMCPSheet = true
                                }

                                PaperIconButton(
                                    tokens: tokens,
                                    systemImage: "trash",
                                    label: "删除服务",
                                    isDestructive: true
                                ) {
                                    mcpToDelete = mcp.id
                                    isConfirmingMCPDelete = true
                                }
                            }
                            .padding(PaperSpacing.md)
                            .background(
                                tokens.backgroundSecondary.opacity(0.48),
                                in: RoundedRectangle(cornerRadius: PaperRadius.md, style: .continuous)
                            )
                            .overlay {
                                RoundedRectangle(cornerRadius: PaperRadius.md, style: .continuous)
                                    .strokeBorder(tokens.borderSubtle, lineWidth: 1)
                            }
                        }
                    }
                }
            }
        }
        .destructiveConfirm(
            "删除 MCP 服务",
            message: "删除后需要重新添加才能再次连接该工具链。",
            isPresented: $isConfirmingMCPDelete
        ) {
            guard let id = mcpToDelete else { return }
            Task { await viewModel.deleteMCPServer(id: id) }
        }
    }

    private func transportLabel(_ type: MCPTransportType) -> String {
        switch type {
        case .stdio: return "本地 StdIO"
        case .sse: return "远程 SSE（旧）"
        case .streamableHTTP: return "Streamable HTTP"
        }
    }

    private func statusTint(_ state: MCPServerConnectionState, tokens: ThemeTokens) -> Color {
        switch state {
        case .connected: return tokens.success
        case .connecting: return tokens.accent
        case .failed: return tokens.danger
        case .disconnected: return tokens.textTertiary
        }
    }

    private func capabilityLabel(_ capability: MCPServerCapability) -> String {
        switch capability {
        case .generic: return "通用"
        case .vision: return "视觉识别"
        }
    }

    // --- Modal Sheets ---
    private func skillFormSheet(tokens: ThemeTokens) -> some View {
        VStack(alignment: .leading, spacing: PaperSpacing.lg) {
            HStack {
                Text(editingSkillID == nil ? "新建技能" : "编辑技能")
                    .font(.headline)
                    .foregroundStyle(tokens.textPrimary)
                Spacer()
                PaperIconButton(tokens: tokens, systemImage: "xmark", label: "关闭") {
                    isShowingSkillSheet = false
                }
            }

            PaperCard(tokens: tokens, padding: PaperSpacing.md) {
                VStack(alignment: .leading, spacing: PaperSpacing.md) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("技能名称")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(tokens.textSecondary)
                        TextField("例如：论文批判审查", text: $skillName)
                            .textFieldStyle(.roundedBorder)
                    }

                    VStack(alignment: .leading, spacing: 6) {
                        Text("描述")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(tokens.textSecondary)
                        TextField("例如：以审稿人视角评估方法与贡献", text: $skillDesc)
                            .textFieldStyle(.roundedBorder)
                    }

                    VStack(alignment: .leading, spacing: 6) {
                        Text("系统指令（System Prompt）")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(tokens.textSecondary)
                        TextEditor(text: $skillPrompt)
                            .font(.system(.body, design: .monospaced))
                            .frame(height: 160)
                            .cornerRadius(PaperRadius.sm)
                            .overlay {
                                RoundedRectangle(cornerRadius: PaperRadius.sm, style: .continuous)
                                    .strokeBorder(tokens.borderDefault, lineWidth: 1)
                            }
                    }
                }
            }

            HStack(spacing: PaperSpacing.md) {
                Spacer()
                Button("取消") {
                    isShowingSkillSheet = false
                }
                .buttonStyle(PaperGlassButtonStyle(.secondary))

                Button("保存") {
                    isShowingSkillSheet = false
                    let name = skillName
                    let desc = skillDesc
                    let prompt = skillPrompt
                    let id = editingSkillID
                    Task {
                        if let id = id {
                            await viewModel.updateSkill(id: id, name: name, description: desc, systemPrompt: prompt)
                        } else {
                            await viewModel.createSkill(name: name, description: desc, systemPrompt: prompt)
                        }
                    }
                }
                .buttonStyle(PaperGlassButtonStyle(.primary))
                .disabled(!isSkillFormValid)
            }
        }
        .padding(24)
        .frame(width: 520)
        .background(tokens.backgroundPrimary)
    }

    private func mcpFormSheet(tokens: ThemeTokens) -> some View {
        VStack(alignment: .leading, spacing: PaperSpacing.lg) {
            HStack {
                Text(editingMCPID == nil ? "添加 MCP 服务" : "编辑 MCP 服务")
                    .font(.headline)
                    .foregroundStyle(tokens.textPrimary)
                Spacer()
                PaperIconButton(tokens: tokens, systemImage: "xmark", label: "关闭") {
                    mcpFormError = nil
                    isShowingMCPSheet = false
                }
            }

            PaperCard(tokens: tokens, padding: PaperSpacing.md) {
                VStack(alignment: .leading, spacing: PaperSpacing.md) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("服务名称")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(tokens.textSecondary)
                        TextField("例如：Brave Search API", text: $mcpName)
                            .textFieldStyle(.roundedBorder)
                    }

                    VStack(alignment: .leading, spacing: 6) {
                        Text("协议传输方式")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(tokens.textSecondary)
                        SettingsCapsulePicker(
                            options: [MCPTransportType.stdio, .streamableHTTP, .sse],
                            selection: $mcpTransport,
                            tokens: tokens,
                            compact: true,
                            label: { transportLabel($0) }
                        )
                    }

                    VStack(alignment: .leading, spacing: 6) {
                        Text("用途")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(tokens.textSecondary)
                        SettingsCapsulePicker(
                            options: [MCPServerCapability.generic, .vision],
                            selection: $mcpCapability,
                            tokens: tokens,
                            compact: true,
                            label: { $0 == .generic ? "通用工具" : "视觉识别" }
                        )
                    }

                    if mcpTransport == .stdio {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("执行命令（Command）")
                                .font(.caption.weight(.medium))
                                .foregroundStyle(tokens.textSecondary)
                            TextField("例如：npx 或 node", text: $mcpCommand)
                                .textFieldStyle(.roundedBorder)
                        }

                        VStack(alignment: .leading, spacing: 6) {
                            Text("执行参数（Arguments）")
                                .font(.caption.weight(.medium))
                                .foregroundStyle(tokens.textSecondary)
                            TextField("例如：-y @modelcontextprotocol/server-everything", text: $mcpArguments)
                                .textFieldStyle(.roundedBorder)
                        }

                        if mcpCapability == .vision {
                            VStack(alignment: .leading, spacing: 6) {
                                Text("视觉工具名")
                                    .font(.caption.weight(.medium))
                                    .foregroundStyle(tokens.textSecondary)
                                TextField("analyze_image", text: $mcpPreferredToolName)
                                    .textFieldStyle(.roundedBorder)
                            }
                        }

                        VStack(alignment: .leading, spacing: 6) {
                            Text("环境变量 Secret (JSON)")
                                .font(.caption.weight(.medium))
                                .foregroundStyle(tokens.textSecondary)
                            TextEditor(text: $mcpEnvironmentJSON)
                                .font(.system(.caption, design: .monospaced))
                                .frame(height: 72)
                                .cornerRadius(PaperRadius.sm)
                                .overlay {
                                    RoundedRectangle(cornerRadius: PaperRadius.sm, style: .continuous)
                                        .strokeBorder(tokens.borderDefault, lineWidth: 1)
                                }
                        }
                    } else {
                        VStack(alignment: .leading, spacing: 6) {
                            Text(mcpTransport == .streamableHTTP ? "Streamable HTTP 端点 URL" : "SSE 监听端点 URL")
                                .font(.caption.weight(.medium))
                                .foregroundStyle(tokens.textSecondary)
                            TextField(
                                mcpTransport == .streamableHTTP ? "例如：http://127.0.0.1:8080/mcp" : "例如：http://localhost:3000/sse",
                                text: $mcpURL
                            )
                            .textFieldStyle(.roundedBorder)
                        }

                        if mcpTransport == .streamableHTTP {
                            VStack(alignment: .leading, spacing: 6) {
                                Text("请求头 / Token Secret (JSON)")
                                    .font(.caption.weight(.medium))
                                    .foregroundStyle(tokens.textSecondary)
                                TextEditor(text: $mcpEnvironmentJSON)
                                    .font(.system(.caption, design: .monospaced))
                                    .frame(height: 68)
                                    .cornerRadius(PaperRadius.sm)
                                    .overlay {
                                        RoundedRectangle(cornerRadius: PaperRadius.sm, style: .continuous)
                                            .strokeBorder(tokens.borderDefault, lineWidth: 1)
                                    }
                            }
                        }
                    }
                }
            }

            if let mcpFormError {
                Text(mcpFormError)
                    .font(.caption)
                    .foregroundStyle(tokens.danger)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }

            HStack(spacing: PaperSpacing.md) {
                Spacer()
                Button("取消") {
                    mcpFormError = nil
                    isShowingMCPSheet = false
                }
                .buttonStyle(PaperGlassButtonStyle(.secondary))

                Button("保存") {
                    mcpFormError = nil
                    let id = editingMCPID
                    let name = mcpName
                    let transport = mcpTransport
                    let capability = mcpCapability
                    let command = mcpCommand
                    let args = mcpArguments
                    let url = mcpURL
                    let preferredToolName = capability == .vision
                        ? (mcpPreferredToolName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "analyze_image" : mcpPreferredToolName)
                        : mcpPreferredToolName
                    let environmentSecrets: [String: String]?
                    switch parsedMCPEnvironmentSecrets() {
                    case .valid(let parsed):
                        environmentSecrets = parsed
                    case .invalid:
                        return
                    }
                    isShowingMCPSheet = false
                    let isEnabled = id.flatMap { existingID in
                        viewModel.mcpServers.first { $0.id == existingID }?.isEnabled
                    } ?? false
                    Task {
                        await viewModel.saveMCPServer(
                            id: id,
                            name: name,
                            transportType: transport,
                            capability: capability,
                            command: command,
                            arguments: args,
                            url: url,
                            preferredToolName: preferredToolName,
                            environmentSecrets: environmentSecrets,
                            isEnabled: isEnabled
                        )
                    }
                }
                .buttonStyle(PaperGlassButtonStyle(.primary))
                .disabled(!isMCPFormValid)
            }
        }
        .padding(24)
        .frame(width: 520)
        .background(tokens.backgroundPrimary)
    }

    // --- 表单校验 ---
    private var isSkillFormValid: Bool {
        !skillName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !skillPrompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var isMCPFormValid: Bool {
        guard !mcpName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return false
        }
        switch mcpTransport {
        case .stdio:
            return !mcpCommand.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        case .sse, .streamableHTTP:
            return !mcpURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
    }

    private func parsedMCPEnvironmentSecrets() -> MCPEnvironmentSecretInput {
        let trimmed = mcpEnvironmentJSON.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return .valid(editingMCPID == nil ? [:] : nil)
        }
        guard let data = trimmed.data(using: .utf8),
              let object = try? JSONDecoder().decode([String: String].self, from: data) else {
            mcpFormError = "环境变量 Secret 必须是 JSON 对象，例如 {\"VISION_API_KEY\":\"...\"}"
            return .invalid
        }
        return .valid(object)
    }

    private func importSkillFileDialog() {
        let panel = NSOpenPanel()
        panel.title = "导入技能配置文件"
        panel.allowedContentTypes = [.json]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false

        guard panel.runModal() == .OK, let url = panel.url else { return }

        do {
            let jsonString = try String(contentsOf: url, encoding: .utf8)
            Task {
                await viewModel.importSkill(jsonString: jsonString)
            }
        } catch {
            viewModel.errorMessage = "读取文件失败：\(error.localizedDescription)"
        }
    }

    private var errorBinding: Binding<Bool> {
        Binding(
            get: { viewModel.errorMessage != nil },
            set: { newValue in
                if !newValue {
                    viewModel.errorMessage = nil
                }
            }
        )
    }
}
