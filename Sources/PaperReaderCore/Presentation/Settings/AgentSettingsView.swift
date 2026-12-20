//
//  AgentSettingsView.swift
//  PaperReaderCore
//
//  作用：实现技能（Skill）与 MCP 协议服务器配置的用户界面（含预设模板、JSON/Markdown 导入导出、键值对 Secret 编辑器与连接测试诊断）。
//  运行：嵌入在系统设置菜单下，由 SettingsView 导航引入。
//  输入：配合 AgentSettingsViewModel 与 AppContainer。
//  输出：展示可配置的 Skills 及 MCP 服务列表，并允许新建、编辑、测试、重连与批量导入。
//  注意事项：严格保持界面文案极简；保存失败时错误内联显示于弹窗并保留用户输入；支持 JSON 与 Markdown 技能文件选择。
//

import AppKit
import SwiftUI
import UniformTypeIdentifiers

private struct MCPEnvEntryDraft: Identifiable, Equatable {
    let id: String
    var key: String
    var value: String
    var hasStoredSecret: Bool

    init(
        id: String = UUID().uuidString,
        key: String = "",
        value: String = "",
        hasStoredSecret: Bool = false
    ) {
        self.id = id
        self.key = key
        self.value = value
        self.hasStoredSecret = hasStoredSecret
    }
}

struct AgentSettingsView: View {
    @StateObject private var viewModel: AgentSettingsViewModel
    private let onBack: (() -> Void)?
    @EnvironmentObject private var themeManager: ThemeManager
    @Environment(\.colorScheme) private var colorScheme

    // Skill 表单状态
    @State private var isShowingSkillSheet = false
    @State private var editingSkillID: String? = nil
    @State private var skillName = ""
    @State private var skillDesc = ""
    @State private var skillPrompt = ""
    @State private var skillFormError: String? = nil
    @State private var isSavingSkill = false
    @State private var copiedSkillID: String? = nil

    // MCP 表单状态
    @State private var isShowingMCPSheet = false
    @State private var editingMCPID: String? = nil
    @State private var mcpName = ""
    @State private var mcpTransport: MCPTransportType = .stdio
    @State private var mcpCapability: MCPServerCapability = .generic
    @State private var mcpCommand = ""
    @State private var mcpArguments = ""
    @State private var mcpURL = ""
    @State private var mcpPreferredToolName = ""
    @State private var mcpIsEnabledOnSave = true
    @State private var mcpEnvEntries: [MCPEnvEntryDraft] = []
    @State private var mcpFormError: String? = nil
    @State private var mcpDraftTestMessage: String? = nil
    @State private var mcpDraftTestSucceeded = false
    @State private var mcpDraftDiscoveredTools: [LLMTool] = []
    @State private var isTestingDraftMCP = false
    @State private var isSavingMCP = false
    @State private var expandedToolsServerIDs: Set<String> = []

    // MCP JSON 批量导入弹窗状态
    @State private var isShowingMCPImportSheet = false
    @State private var mcpImportJSONText = ""
    @State private var mcpImportError: String? = nil
    @State private var isImportingMCPJSON = false

    // 删除二次确认
    @State private var isConfirmingSkillDelete = false
    @State private var skillToDelete: String? = nil
    @State private var isConfirmingMCPDelete = false
    @State private var mcpToDelete: String? = nil

    init(container: AppContainer, onBack: (() -> Void)? = nil) {
        self.onBack = onBack

        _viewModel = StateObject(wrappedValue: AgentSettingsViewModel(
            listSkillsUseCase: container.listSkillsUseCase,
            saveSkillUseCase: container.saveSkillUseCase,
            deleteSkillUseCase: container.deleteSkillUseCase,
            importSkillUseCase: container.importSkillUseCase,
            exportSkillsUseCase: container.exportSkillsUseCase,
            listMCPServersUseCase: container.listMCPServersUseCase,
            saveMCPServerUseCase: container.saveMCPServerUseCase,
            deleteMCPServerUseCase: container.deleteMCPServerUseCase,
            toggleMCPServerUseCase: container.toggleMCPServerUseCase,
            reconnectMCPServerUseCase: container.reconnectMCPServerUseCase,
            testMCPServerUseCase: container.testMCPServerUseCase,
            importMCPServersUseCase: container.importMCPServersUseCase,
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
        .sheet(isPresented: $isShowingMCPImportSheet) {
            mcpJSONImportSheet(tokens: tokens)
        }
        .paperErrorAlert("操作失败", message: viewModel.errorMessage ?? "", isPresented: errorBinding)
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
                        Menu {
                            ForEach(BuiltInSkillTemplates.all) { template in
                                Button {
                                    Task {
                                        await viewModel.installBuiltInSkillTemplate(template)
                                    }
                                } label: {
                                    Label(template.name, systemImage: "sparkles")
                                }
                            }
                            Divider()
                            Button {
                                Task {
                                    await viewModel.installAllBuiltInSkillTemplates()
                                }
                            } label: {
                                Label("一键添加全部预设", systemImage: "tray.and.arrow.down")
                            }
                        } label: {
                            Label("预设模板", systemImage: "sparkles")
                        }
                        .menuStyle(.borderlessButton)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(tokens.backgroundElevated.opacity(0.75), in: Capsule(style: .continuous))
                        .overlay {
                            Capsule(style: .continuous)
                                .strokeBorder(tokens.borderDefault, lineWidth: 1)
                        }

                        Button {
                            editingSkillID = nil
                            skillName = ""
                            skillDesc = ""
                            skillPrompt = ""
                            skillFormError = nil
                            isShowingSkillSheet = true
                        } label: {
                            Label("新建技能", systemImage: "plus")
                        }
                        .buttonStyle(PaperGlassButtonStyle(.secondary, compact: true))

                        Button {
                            importSkillFileDialog()
                        } label: {
                            Label("导入", systemImage: "square.and.arrow.down")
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

                                PaperIconButton(tokens: tokens, systemImage: "doc.on.doc", label: "创建副本") {
                                    Task { await viewModel.duplicateSkill(skill) }
                                }

                                PaperIconButton(
                                    tokens: tokens,
                                    systemImage: copiedSkillID == skill.id ? "checkmark" : "square.and.arrow.up",
                                    label: "复制技能 JSON"
                                ) {
                                    copySkillJSON(skill)
                                }

                                PaperIconButton(tokens: tokens, systemImage: "pencil", label: "编辑技能") {
                                    editingSkillID = skill.id
                                    skillName = skill.name
                                    skillDesc = skill.description
                                    skillPrompt = skill.systemPrompt
                                    skillFormError = nil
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

    private func mcpHeader(_ title: String, tokens: ThemeTokens) -> some View {
        PaperSectionHeader(
            tokens: tokens,
            title: title,
            countText: "\(viewModel.mcpServers.count) 个",
            systemImage: "puzzlepiece.extension"
        ) {
            HStack(spacing: PaperSpacing.sm) {
                Button {
                    mcpImportJSONText = ""
                    mcpImportError = nil
                    isShowingMCPImportSheet = true
                } label: {
                    Label("JSON 导入", systemImage: "curlybraces")
                }
                .buttonStyle(PaperGlassButtonStyle(.secondary, compact: true))

                Button {
                    Task {
                        await viewModel.triggerReload()
                    }
                } label: {
                    Label("重载连接", systemImage: "arrow.clockwise")
                }
                .buttonStyle(PaperGlassButtonStyle(.secondary, compact: true))

                Button {
                    prepareNewMCPForm()
                    isShowingMCPSheet = true
                } label: {
                    Label("添加服务", systemImage: "plus")
                }
                .buttonStyle(PaperGlassButtonStyle(.secondary, compact: true))
            }
        }
        .lineLimit(1)
    }

    // --- MCP Section ---
    private func mcpSection(tokens: ThemeTokens) -> some View {
        PaperCard(tokens: tokens, padding: PaperSpacing.lg) {
            VStack(alignment: .leading, spacing: PaperSpacing.md) {
                ViewThatFits(in: .horizontal) {
                    mcpHeader("Model Context Protocol (MCP) 服务", tokens: tokens)
                    mcpHeader("MCP 服务", tokens: tokens)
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
                            mcpServerCard(mcp: mcp, tokens: tokens)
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

    private func mcpServerCard(mcp: MCPServer, tokens: ThemeTokens) -> some View {
        let runtimeStatus = viewModel.mcpStatuses[mcp.id]
        let isServerBusy = viewModel.busyMCPServerIDs.contains(mcp.id)
        let discoveredTools = runtimeStatus?.discoveredTools ?? []
        let isToolsExpanded = expandedToolsServerIDs.contains(mcp.id)

        return HStack(alignment: .top, spacing: PaperSpacing.md) {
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
            .disabled(isServerBusy)
            .accessibilityLabel("启用或停用 \(mcp.name)")

            VStack(alignment: .leading, spacing: 6) {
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

                    if !mcp.environmentSecretRefs.isEmpty {
                        SettingsPillBadge(
                            text: "\(mcp.environmentSecretRefs.count) 密钥",
                            tokens: tokens
                        )
                    }
                }

                if mcp.transportType == .stdio {
                    Text("命令：\(mcp.command ?? "") \(mcp.arguments ?? "")")
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(tokens.textSecondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .textSelection(.enabled)
                } else {
                    Text("端点：\(mcp.url ?? "")")
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(tokens.textSecondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .textSelection(.enabled)
                }

                if !discoveredTools.isEmpty {
                    Button {
                        if isToolsExpanded {
                            expandedToolsServerIDs.remove(mcp.id)
                        } else {
                            expandedToolsServerIDs.insert(mcp.id)
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: isToolsExpanded ? "chevron.down" : "chevron.right")
                                .font(.system(size: 9, weight: .semibold))
                            Text("已发现工具（\(discoveredTools.count)）")
                                .font(.caption2.weight(.medium))
                        }
                        .foregroundStyle(tokens.accent)
                    }
                    .buttonStyle(.plain)

                    if isToolsExpanded {
                        VStack(alignment: .leading, spacing: 4) {
                            ForEach(discoveredTools) { tool in
                                HStack(alignment: .top, spacing: 6) {
                                    Text(tool.name)
                                        .font(.system(size: 10, weight: .semibold, design: .monospaced))
                                        .foregroundStyle(tokens.textPrimary)
                                    if !tool.description.isEmpty {
                                        Text(tool.description)
                                            .font(.caption2)
                                            .foregroundStyle(tokens.textSecondary)
                                            .lineLimit(2)
                                    }
                                }
                            }
                        }
                        .padding(8)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(tokens.backgroundPrimary.opacity(0.65), in: RoundedRectangle(cornerRadius: PaperRadius.sm, style: .continuous))
                    }
                } else if let tools = runtimeStatus?.toolNames, !tools.isEmpty {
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
                        .textSelection(.enabled)
                } else if let lastError = runtimeStatus?.lastError, !lastError.isEmpty {
                    Text("错误：\(lastError)")
                        .font(.caption2)
                        .foregroundStyle(tokens.danger)
                        .lineLimit(4)
                        .textSelection(.enabled)
                }
            }
            Spacer()

            if isServerBusy {
                ProgressView()
                    .controlSize(.small)
                    .frame(width: 28, height: 28)
            } else {
                if mcp.isEnabled {
                    PaperIconButton(tokens: tokens, systemImage: "arrow.triangle.2.circlepath", label: "重新连接") {
                        Task {
                            await viewModel.reconnectMCPServer(id: mcp.id)
                        }
                    }
                }

                PaperIconButton(tokens: tokens, systemImage: "bolt.horizontal.circle", label: "测试连接") {
                    Task {
                        await viewModel.testMCPServer(mcp)
                    }
                }
            }

            PaperIconButton(tokens: tokens, systemImage: "pencil", label: "编辑服务配置") {
                prepareEditMCPForm(mcp: mcp)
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

    private func transportLabel(_ type: MCPTransportType) -> String {
        switch type {
        case .stdio: return "本地 StdIO"
        case .sse: return "远程 SSE"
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
                    skillFormError = nil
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
                            .frame(height: 180)
                            .cornerRadius(PaperRadius.sm)
                            .overlay {
                                RoundedRectangle(cornerRadius: PaperRadius.sm, style: .continuous)
                                    .strokeBorder(tokens.borderDefault, lineWidth: 1)
                            }
                    }
                }
            }

            if let skillFormError {
                Text(skillFormError)
                    .font(.caption)
                    .foregroundStyle(tokens.danger)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }

            HStack(spacing: PaperSpacing.md) {
                Spacer()
                Button("取消") {
                    skillFormError = nil
                    isShowingSkillSheet = false
                }
                .buttonStyle(PaperGlassButtonStyle(.secondary))

                Button(isSavingSkill ? "保存中…" : "保存") {
                    skillFormError = nil
                    isSavingSkill = true
                    let name = skillName
                    let desc = skillDesc
                    let prompt = skillPrompt
                    let id = editingSkillID
                    Task {
                        let err: String?
                        if let id {
                            err = await viewModel.updateSkill(id: id, name: name, description: desc, systemPrompt: prompt)
                        } else {
                            err = await viewModel.createSkill(name: name, description: desc, systemPrompt: prompt)
                        }
                        isSavingSkill = false
                        if let err {
                            skillFormError = err
                        } else {
                            isShowingSkillSheet = false
                        }
                    }
                }
                .buttonStyle(PaperGlassButtonStyle(.primary))
                .disabled(!isSkillFormValid || isSavingSkill)
            }
        }
        .padding(24)
        .frame(width: 540)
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

            PaperScrollView {
                PaperCard(tokens: tokens, padding: PaperSpacing.md) {
                    VStack(alignment: .leading, spacing: PaperSpacing.md) {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("服务名称")
                                .font(.caption.weight(.medium))
                                .foregroundStyle(tokens.textSecondary)
                            TextField("例如：Fetch / Brave Search", text: $mcpName)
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

                        HStack(alignment: .center) {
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

                            Spacer()

                            Toggle("启用服务", isOn: $mcpIsEnabledOnSave)
                                .toggleStyle(.switch)
                        }

                        if mcpTransport == .stdio {
                            VStack(alignment: .leading, spacing: 6) {
                                Text("执行命令（Command）")
                                    .font(.caption.weight(.medium))
                                    .foregroundStyle(tokens.textSecondary)
                                TextField("例如：npx / uvx / node / docker", text: $mcpCommand)
                                    .textFieldStyle(.roundedBorder)
                            }

                            VStack(alignment: .leading, spacing: 6) {
                                Text("执行参数（Arguments）")
                                    .font(.caption.weight(.medium))
                                    .foregroundStyle(tokens.textSecondary)
                                TextField("例如：-y @modelcontextprotocol/server-everything", text: $mcpArguments)
                                    .textFieldStyle(.roundedBorder)
                            }
                        } else {
                            VStack(alignment: .leading, spacing: 6) {
                                Text(mcpTransport == .streamableHTTP ? "Streamable HTTP 端点 URL" : "SSE 监听端点 URL")
                                    .font(.caption.weight(.medium))
                                    .foregroundStyle(tokens.textSecondary)
                                TextField(
                                    mcpTransport == .streamableHTTP ? "例如：http://127.0.0.1:8080/mcp" : "例如：http://127.0.0.1:3000/sse",
                                    text: $mcpURL
                                )
                                .textFieldStyle(.roundedBorder)
                            }
                        }

                        if mcpCapability == .vision {
                            VStack(alignment: .leading, spacing: 6) {
                                Text("视觉工具名")
                                    .font(.caption.weight(.medium))
                                    .foregroundStyle(tokens.textSecondary)
                                TextField("analyze_image", text: $mcpPreferredToolName)
                                    .textFieldStyle(.roundedBorder)

                                if !mcpDraftDiscoveredTools.isEmpty {
                                    ScrollView(.horizontal, showsIndicators: false) {
                                        HStack(spacing: 6) {
                                            ForEach(mcpDraftDiscoveredTools, id: \.name) { tool in
                                                Button {
                                                    mcpPreferredToolName = tool.name
                                                } label: {
                                                    Text(tool.name)
                                                        .font(.caption2.monospaced())
                                                        .foregroundStyle(mcpPreferredToolName == tool.name ? tokens.accentForeground : tokens.textPrimary)
                                                        .padding(.horizontal, 8)
                                                        .padding(.vertical, 3)
                                                        .background(
                                                            mcpPreferredToolName == tool.name ? tokens.accent : tokens.backgroundSecondary,
                                                            in: Capsule(style: .continuous)
                                                        )
                                                }
                                                .buttonStyle(.plain)
                                            }
                                        }
                                    }
                                }
                            }
                        }

                        mcpEnvSecretEditor(tokens: tokens)
                    }
                }
            }
            .frame(maxHeight: 420)

            if let mcpDraftTestMessage {
                Text(mcpDraftTestMessage)
                    .font(.caption)
                    .foregroundStyle(mcpDraftTestSucceeded ? tokens.success : tokens.danger)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .textSelection(.enabled)
            }

            if let mcpFormError {
                Text(mcpFormError)
                    .font(.caption)
                    .foregroundStyle(tokens.danger)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .textSelection(.enabled)
            }

            HStack(spacing: PaperSpacing.md) {
                Button {
                    Task {
                        await runDraftMCPTest()
                    }
                } label: {
                    HStack(spacing: 6) {
                        if isTestingDraftMCP {
                            ProgressView()
                                .controlSize(.small)
                        }
                        Text(isTestingDraftMCP ? "测试中…" : "测试连接")
                    }
                }
                .buttonStyle(PaperGlassButtonStyle(.secondary))
                .disabled(!isMCPFormValid || isTestingDraftMCP || isSavingMCP)

                Spacer()

                Button("取消") {
                    mcpFormError = nil
                    isShowingMCPSheet = false
                }
                .buttonStyle(PaperGlassButtonStyle(.secondary))

                Button(isSavingMCP ? "保存中…" : "保存") {
                    Task {
                        await saveMCPForm()
                    }
                }
                .buttonStyle(PaperGlassButtonStyle(.primary))
                .disabled(!isMCPFormValid || isSavingMCP)
            }
        }
        .padding(24)
        .frame(width: 560)
        .background(tokens.backgroundPrimary)
    }

    private func mcpEnvSecretEditor(tokens: ThemeTokens) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(mcpTransport == .stdio ? "环境变量密钥" : "请求头 / Token 密钥")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(tokens.textSecondary)
                Spacer()
                if mcpTransport != .stdio {
                    ForEach(["BEARER_TOKEN", "AUTHORIZATION", "MCP_API_KEY"], id: \.self) { preset in
                        Button(preset) {
                            if !mcpEnvEntries.contains(where: { $0.key == preset }) {
                                mcpEnvEntries.append(MCPEnvEntryDraft(key: preset))
                            }
                        }
                        .buttonStyle(.borderless)
                        .font(.caption2.monospaced())
                        .foregroundStyle(tokens.accent)
                    }
                }
                Button {
                    mcpEnvEntries.append(MCPEnvEntryDraft())
                } label: {
                    Label("添加", systemImage: "plus.circle")
                        .font(.caption.weight(.medium))
                }
                .buttonStyle(.borderless)
                .foregroundStyle(tokens.accent)
            }

            ForEach($mcpEnvEntries) { $entry in
                HStack(spacing: 8) {
                    TextField("键名", text: $entry.key)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(.caption, design: .monospaced))
                        .frame(width: 170)

                    SecureField(
                        entry.hasStoredSecret ? "已保存（留空保持不变）" : "密钥值",
                        text: $entry.value
                    )
                    .textFieldStyle(.roundedBorder)
                    .font(.system(.caption, design: .monospaced))

                    PaperIconButton(tokens: tokens, systemImage: "minus.circle", label: "移除密钥", isDestructive: true) {
                        mcpEnvEntries.removeAll { $0.id == entry.id }
                    }
                }
            }
        }
    }

    private func mcpJSONImportSheet(tokens: ThemeTokens) -> some View {
        VStack(alignment: .leading, spacing: PaperSpacing.lg) {
            HStack {
                Text("从 JSON 导入 MCP 服务")
                    .font(.headline)
                    .foregroundStyle(tokens.textPrimary)
                Spacer()
                PaperIconButton(tokens: tokens, systemImage: "xmark", label: "关闭") {
                    mcpImportError = nil
                    isShowingMCPImportSheet = false
                }
            }

            PaperCard(tokens: tokens, padding: PaperSpacing.md) {
                VStack(alignment: .leading, spacing: 8) {
                    Text(#"{"mcpServers":{"server-name":{"command":"npx","args":["-y","..."]}}}"#)
                        .font(.system(.caption2, design: .monospaced))
                        .foregroundStyle(tokens.textTertiary)
                        .lineLimit(1)
                        .truncationMode(.middle)

                    TextEditor(text: $mcpImportJSONText)
                        .font(.system(.caption, design: .monospaced))
                        .frame(height: 220)
                        .cornerRadius(PaperRadius.sm)
                        .overlay {
                            RoundedRectangle(cornerRadius: PaperRadius.sm, style: .continuous)
                                .strokeBorder(tokens.borderDefault, lineWidth: 1)
                        }
                }
            }

            if let mcpImportError {
                Text(mcpImportError)
                    .font(.caption)
                    .foregroundStyle(tokens.danger)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }

            HStack(spacing: PaperSpacing.md) {
                Button("选择文件…") {
                    importMCPJSONFileDialog()
                }
                .buttonStyle(PaperGlassButtonStyle(.secondary))

                Spacer()

                Button("取消") {
                    mcpImportError = nil
                    isShowingMCPImportSheet = false
                }
                .buttonStyle(PaperGlassButtonStyle(.secondary))

                Button(isImportingMCPJSON ? "导入中…" : "导入") {
                    mcpImportError = nil
                    isImportingMCPJSON = true
                    let raw = mcpImportJSONText
                    Task {
                        let err = await viewModel.importMCPServers(jsonString: raw)
                        isImportingMCPJSON = false
                        if let err {
                            mcpImportError = err
                        } else {
                            isShowingMCPImportSheet = false
                        }
                    }
                }
                .buttonStyle(PaperGlassButtonStyle(.primary))
                .disabled(mcpImportJSONText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || isImportingMCPJSON)
            }
        }
        .padding(24)
        .frame(width: 560)
        .background(tokens.backgroundPrimary)
    }

    // --- Actions ---
    private func prepareNewMCPForm() {
        editingMCPID = nil
        mcpName = ""
        mcpTransport = .stdio
        mcpCapability = .generic
        mcpCommand = ""
        mcpArguments = ""
        mcpURL = ""
        mcpPreferredToolName = ""
        mcpIsEnabledOnSave = true
        mcpEnvEntries = []
        mcpFormError = nil
        mcpDraftTestMessage = nil
        mcpDraftTestSucceeded = false
        mcpDraftDiscoveredTools = []
    }

    private func prepareEditMCPForm(mcp: MCPServer) {
        editingMCPID = mcp.id
        mcpName = mcp.name
        mcpTransport = mcp.transportType
        mcpCapability = mcp.capability
        mcpCommand = mcp.command ?? ""
        mcpArguments = mcp.arguments ?? ""
        mcpURL = mcp.url ?? ""
        mcpPreferredToolName = mcp.preferredToolName ?? ""
        mcpIsEnabledOnSave = mcp.isEnabled
        mcpEnvEntries = mcp.environmentSecretRefs.keys.sorted().map { key in
            MCPEnvEntryDraft(key: key, value: "", hasStoredSecret: true)
        }
        mcpFormError = nil
        mcpDraftTestMessage = nil
        mcpDraftTestSucceeded = false
        mcpDraftDiscoveredTools = []
    }

    private func collectMCPSecretInputs() -> (overrides: [String: String], preservedKeys: Set<String>)? {
        var overrides: [String: String] = [:]
        var preserved: Set<String> = []
        for entry in mcpEnvEntries {
            let key = entry.key.trimmingCharacters(in: .whitespacesAndNewlines)
            let value = entry.value.trimmingCharacters(in: .whitespacesAndNewlines)
            if key.isEmpty {
                if !value.isEmpty {
                    mcpFormError = "存在未填写键名的密钥条目。"
                    return nil
                }
                continue
            }
            if !value.isEmpty {
                overrides[key] = value
            } else if entry.hasStoredSecret {
                preserved.insert(key)
            }
        }
        return (overrides, preserved)
    }

    private func runDraftMCPTest() async {
        mcpFormError = nil
        mcpDraftTestMessage = nil
        guard let collected = collectMCPSecretInputs() else {
            return
        }
        isTestingDraftMCP = true
        defer { isTestingDraftMCP = false }

        let preferred = mcpCapability == .vision
            ? (mcpPreferredToolName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "analyze_image" : mcpPreferredToolName)
            : mcpPreferredToolName

        let result = await viewModel.testDraftMCPServer(
            existingServerID: editingMCPID,
            name: mcpName,
            transportType: mcpTransport,
            capability: mcpCapability,
            command: mcpCommand,
            arguments: mcpArguments,
            url: mcpURL,
            preferredToolName: preferred,
            environmentOverrides: collected.overrides,
            preservedSecretKeys: collected.preservedKeys
        )

        switch result {
        case .success(let tools):
            mcpDraftTestSucceeded = true
            mcpDraftDiscoveredTools = tools
            mcpDraftTestMessage = viewModel.formatTestSuccessMessage(tools: tools)
            if mcpCapability == .vision,
               mcpPreferredToolName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
               let firstTool = tools.first {
                mcpPreferredToolName = firstTool.name
            }
        case .failure(let error):
            mcpDraftTestSucceeded = false
            mcpDraftDiscoveredTools = []
            mcpDraftTestMessage = "测试失败：\(error.localizedDescription)"
        }
    }

    private func saveMCPForm() async {
        mcpFormError = nil
        guard let collected = collectMCPSecretInputs() else {
            return
        }
        isSavingMCP = true
        defer { isSavingMCP = false }

        let preferredToolName = mcpCapability == .vision
            ? (mcpPreferredToolName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "analyze_image" : mcpPreferredToolName)
            : mcpPreferredToolName

        let err = await viewModel.saveMCPServer(
            id: editingMCPID,
            name: mcpName,
            transportType: mcpTransport,
            capability: mcpCapability,
            command: mcpCommand,
            arguments: mcpArguments,
            url: mcpURL,
            preferredToolName: preferredToolName,
            environmentSecrets: collected.overrides,
            preservedSecretKeys: collected.preservedKeys,
            isEnabled: mcpIsEnabledOnSave
        )
        if let err {
            mcpFormError = err
        } else {
            isShowingMCPSheet = false
        }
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

    private func copySkillJSON(_ skill: Skill) {
        guard let json = viewModel.exportSkillJSON(skill) else {
            return
        }
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(json, forType: .string)
        copiedSkillID = skill.id
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
            if copiedSkillID == skill.id {
                copiedSkillID = nil
            }
        }
    }

    private func importSkillFileDialog() {
        let panel = NSOpenPanel()
        panel.title = "导入技能文件（JSON / Markdown）"
        var contentTypes: [UTType] = [.json, .plainText]
        if let mdType = UTType(filenameExtension: "md") {
            contentTypes.append(mdType)
        }
        panel.allowedContentTypes = contentTypes
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false

        guard panel.runModal() == .OK, let url = panel.url else { return }

        do {
            let content = try String(contentsOf: url, encoding: .utf8)
            let ext = url.pathExtension
            Task {
                await viewModel.importSkills(content: content, fileExtension: ext)
            }
        } catch {
            viewModel.errorMessage = "读取文件失败：\(error.localizedDescription)"
        }
    }

    private func importMCPJSONFileDialog() {
        let panel = NSOpenPanel()
        panel.title = "选择 MCP 配置 JSON 文件"
        panel.allowedContentTypes = [.json]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false

        guard panel.runModal() == .OK, let url = panel.url else { return }

        do {
            mcpImportJSONText = try String(contentsOf: url, encoding: .utf8)
            mcpImportError = nil
        } catch {
            mcpImportError = "读取文件失败：\(error.localizedDescription)"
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
