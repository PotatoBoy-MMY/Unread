//
//  ModelSettingsView.swift
//  PaperReaderCore
//
//  作用：提供「本地 API 与模型」设置页面，展示已配置模型列表（支持编辑与删除），并通过弹窗表单新增或编辑本地模型。
//  运行：由 SettingsView 导航展示，并由 ModelSettingsViewModel 驱动。
//  输入：AppContainer 注入的模型档案用例与发现/测试服务。
//  输出：渲染模型档案列表与弹窗配置表单，并将用户操作转发给 ViewModel。
//  注意事项：密钥明文仅保存在本机 Keychain；表单内全部输入框支持复制粘贴；点击「新增本地模型」或列表项才弹出表单；删除操作均需二次确认。
//

import SwiftUI

struct ModelSettingsView: View {
    @StateObject private var viewModel: ModelSettingsViewModel
    private let onBack: (() -> Void)?
    @State private var profilePendingDeletion: ModelProfile?
    @State private var isConfirmingRowDelete = false
    @State private var isConfirmingSheetDelete = false
    @State private var hoveredProfileID: String?
    @EnvironmentObject private var themeManager: ThemeManager
    @Environment(\.colorScheme) private var colorScheme

    init(container: AppContainer, onBack: (() -> Void)? = nil) {
        self.onBack = onBack
        _viewModel = StateObject(wrappedValue: ModelSettingsViewModel(
            loadModelProfilesUseCase: container.loadModelProfilesUseCase,
            saveModelProfileUseCase: container.saveModelProfileUseCase,
            deleteModelProfileUseCase: container.deleteModelProfileUseCase,
            testModelConnectionUseCase: container.testModelConnectionUseCase,
            listRemoteModelsUseCase: container.listRemoteModelsUseCase
        ))
    }

    var body: some View {
        let tokens = themeManager.tokens(for: colorScheme)

        VStack(alignment: .leading, spacing: 0) {
            SettingsSubpageHeader(title: "本地 API 与模型", tokens: tokens, onBack: onBack) {
                if let statusMessage = viewModel.statusMessage {
                    SettingsPillBadge(text: statusMessage, tokens: tokens)
                }
            }
            content(tokens: tokens)
        }
        .background(tokens.backgroundPrimary)
        .task {
            await viewModel.load()
        }
        .sheet(isPresented: $viewModel.isEditorPresented, onDismiss: {
            viewModel.handleEditorDismissed()
        }) {
            profileFormSheet(tokens: tokens)
        }
        .alert("操作失败", isPresented: errorBinding) {
            Button("确定", role: .cancel) {}
        } message: {
            Text(viewModel.errorMessage ?? "")
        }
        .destructiveConfirm(
            "删除本地模型",
            message: rowDeleteMessage,
            isPresented: $isConfirmingRowDelete
        ) {
            guard let profile = profilePendingDeletion else {
                return
            }
            profilePendingDeletion = nil
            Task { await viewModel.deleteProfile(id: profile.id) }
        }
    }

    private func content(tokens: ThemeTokens) -> some View {
        PaperScrollView {
            PaperContentColumn(maxWidth: 880) {
                profileList(tokens: tokens)
                    .padding(PaperSpacing.xl)
            }
        }
    }

    private func profileList(tokens: ThemeTokens) -> some View {
        PaperCard(tokens: tokens, padding: PaperSpacing.lg) {
            VStack(alignment: .leading, spacing: PaperSpacing.md) {
                PaperSectionHeader(
                    tokens: tokens,
                    title: "模型",
                    countText: viewModel.configuredProfileCountText,
                    systemImage: "key"
                ) {
                    Button {
                        viewModel.startNewProfile()
                    } label: {
                        Label("新增本地模型", systemImage: "plus")
                    }
                    .buttonStyle(PaperGlassButtonStyle(.secondary, compact: true))
                }

                PaperDivider(tokens: tokens, strength: .subtle)

                if viewModel.profiles.isEmpty {
                    PaperEmptyState(
                        tokens: tokens,
                        systemImage: "key",
                        title: "还没有本地模型",
                        expandsVertically: false
                    )
                } else {
                    LazyVStack(alignment: .leading, spacing: PaperSpacing.sm) {
                        ForEach(viewModel.profiles) { profile in
                            profileRow(profile, tokens: tokens)
                        }
                    }
                }
            }
        }
    }

    private func profileRow(_ profile: ModelProfile, tokens: ThemeTokens) -> some View {
        let isHovered = hoveredProfileID == profile.id

        return HStack(alignment: .center, spacing: PaperSpacing.md) {
            Button {
                viewModel.edit(profileID: profile.id)
            } label: {
                HStack(alignment: .center, spacing: PaperSpacing.md) {
                    Image(systemName: "cpu")
                        .font(.body.weight(.semibold))
                        .foregroundStyle(tokens.textSecondary)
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
                        Text(profile.displayName)
                            .font(.body.weight(.medium))
                            .foregroundStyle(tokens.textPrimary)
                            .lineLimit(1)
                        Text("\(profile.providerKind.displayName) · \(profile.modelName)")
                            .font(.caption)
                            .foregroundStyle(tokens.textSecondary)
                            .lineLimit(1)
                    }

                    Spacer(minLength: PaperSpacing.sm)

                    SettingsPillBadge(
                        text: viewModel.keyStatusText(for: profile),
                        tokens: tokens
                    )
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(profile.displayName)

            HStack(spacing: PaperSpacing.xs) {
                PaperIconButton(tokens: tokens, systemImage: "pencil", label: "编辑模型") {
                    viewModel.edit(profileID: profile.id)
                }

                PaperIconButton(
                    tokens: tokens,
                    systemImage: "trash",
                    label: "删除模型",
                    isDestructive: true,
                    isEnabled: !viewModel.isDeleting
                ) {
                    profilePendingDeletion = profile
                    isConfirmingRowDelete = true
                }
            }
        }
        .padding(PaperSpacing.md)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            tokens.backgroundSecondary.opacity(isHovered ? 0.68 : 0.48),
            in: RoundedRectangle(cornerRadius: PaperRadius.md, style: .continuous)
        )
        .overlay {
            RoundedRectangle(cornerRadius: PaperRadius.md, style: .continuous)
                .strokeBorder(isHovered ? tokens.borderDefault : tokens.borderSubtle, lineWidth: 1)
        }
        .onHover { hovering in
            hoveredProfileID = hovering ? profile.id : (hoveredProfileID == profile.id ? nil : hoveredProfileID)
        }
        .paperAnimation(PaperMotion.quick, value: isHovered)
        .contextMenu {
            Button("编辑模型") {
                viewModel.edit(profileID: profile.id)
            }
            Divider()
            Button("删除模型", role: .destructive) {
                profilePendingDeletion = profile
                isConfirmingRowDelete = true
            }
        }
    }

    private func profileFormSheet(tokens: ThemeTokens) -> some View {
        VStack(alignment: .leading, spacing: PaperSpacing.lg) {
            HStack {
                Text(viewModel.isEditingExistingProfile ? "编辑模型" : "新增模型")
                    .font(.headline)
                    .foregroundStyle(tokens.textPrimary)
                Spacer()
                PaperIconButton(tokens: tokens, systemImage: "xmark", label: "关闭") {
                    viewModel.dismissEditor()
                }
            }

            PaperCard(tokens: tokens, padding: PaperSpacing.md) {
                VStack(spacing: 0) {
                    PaperSettingsRow(tokens: tokens, title: "服务商", labelWidth: 108) {
                        PaperMenuButton(
                            tokens: tokens,
                            title: viewModel.providerKind.displayName,
                            prominence: .secondary,
                            size: .compact
                        ) {
                            ForEach(LLMProviderKind.localAPIConfigurableCases, id: \.self) { kind in
                                Button {
                                    viewModel.providerKind = kind
                                } label: {
                                    if viewModel.providerKind == kind {
                                        Label(kind.displayName, systemImage: "checkmark")
                                    } else {
                                        Text(kind.displayName)
                                    }
                                }
                            }
                        }
                    }

                    if viewModel.providerKind.supportsCustomAPIProtocol {
                        PaperSettingsRowDivider(tokens: tokens, labelWidth: 108)

                        PaperSettingsRow(tokens: tokens, title: "接口协议", labelWidth: 108) {
                            PaperMenuButton(
                                tokens: tokens,
                                title: viewModel.apiProtocol.displayName,
                                prominence: .secondary,
                                size: .compact
                            ) {
                                ForEach(LLMAPIProtocol.allCases, id: \.self) { apiProtocol in
                                    Button {
                                        viewModel.apiProtocol = apiProtocol
                                    } label: {
                                        if viewModel.apiProtocol == apiProtocol {
                                            Label(apiProtocol.displayName, systemImage: "checkmark")
                                        } else {
                                            Text(apiProtocol.displayName)
                                        }
                                    }
                                }
                            }
                        }
                    }
                    PaperSettingsRowDivider(tokens: tokens, labelWidth: 108)

                    PaperSettingsRow(tokens: tokens, title: "接口地址", labelWidth: 108) {
                        PaperPasteableTextField(viewModel.providerKind.defaultBaseURL, text: $viewModel.baseURL)
                    }
                    PaperSettingsRowDivider(tokens: tokens, labelWidth: 108)

                    PaperSettingsRow(tokens: tokens, title: "模型名", labelWidth: 108) {
                        HStack(spacing: PaperSpacing.sm) {
                            PaperPasteableTextField(viewModel.providerKind.modelPlaceholder, text: $viewModel.modelName)

                            if !viewModel.fetchedModels.isEmpty {
                                PaperMenuButton(
                                    tokens: tokens,
                                    title: "选择 (\(viewModel.fetchedModels.count))",
                                    prominence: .secondary,
                                    size: .compact
                                ) {
                                    ForEach(viewModel.fetchedModels, id: \.self) { model in
                                        Button {
                                            viewModel.modelName = model
                                        } label: {
                                            if viewModel.modelName == model {
                                                Label(model, systemImage: "checkmark")
                                            } else {
                                                Text(model)
                                            }
                                        }
                                    }
                                }
                            }

                            Button {
                                Task { await viewModel.fetchRemoteModels() }
                            } label: {
                                if viewModel.isFetchingModels {
                                    ProgressView().controlSize(.small)
                                } else {
                                    Text("拉取列表")
                                }
                            }
                            .buttonStyle(PaperGlassButtonStyle(.secondary, compact: true))
                            .disabled(viewModel.isFetchingModels)
                        }
                    }
                    PaperSettingsRowDivider(tokens: tokens, labelWidth: 108)

                    PaperSettingsRow(tokens: tokens, title: "API 密钥", labelWidth: 108) {
                        PaperAPIKeyField(
                            tokens: tokens,
                            placeholder: viewModel.apiKeyPlaceholder,
                            text: $viewModel.apiKey
                        ) { _ in
                            viewModel.errorMessage = nil
                        }
                    }
                    PaperSettingsRowDivider(tokens: tokens, labelWidth: 108)

                    PaperSettingsRow(tokens: tokens, title: "上下文", labelWidth: 108) {
                        PaperPasteableTextField(viewModel.contextWindowHelpText, text: $viewModel.contextWindowTokensText)
                    }
                    PaperSettingsRowDivider(tokens: tokens, labelWidth: 108)

                    PaperSettingsRow(tokens: tokens, title: "模型能力", labelWidth: 108) {
                        Toggle("视觉看图", isOn: $viewModel.supportsVision)
                            .toggleStyle(.switch)
                    }
                }
            }

            if let connectionTestMessage = viewModel.connectionTestMessage {
                Text(connectionTestMessage)
                    .font(.caption)
                    .foregroundStyle(connectionTestMessage.hasPrefix("连接成功") ? tokens.success : tokens.danger)
            }

            if let errorMessage = viewModel.errorMessage {
                Text(errorMessage)
                    .font(.caption)
                    .foregroundStyle(tokens.danger)
            }

            HStack(spacing: PaperSpacing.sm) {
                Button {
                    Task { await viewModel.testConnection() }
                } label: {
                    if viewModel.isTestingConnection {
                        ProgressView().controlSize(.small)
                    } else {
                        Label("测试连接", systemImage: "bolt.horizontal.circle")
                    }
                }
                .buttonStyle(PaperGlassButtonStyle(.secondary))
                .disabled(viewModel.isTestingConnection)

                if viewModel.isEditingExistingProfile {
                    Button(role: .destructive) {
                        isConfirmingSheetDelete = true
                    } label: {
                        Label("删除", systemImage: "trash")
                    }
                    .buttonStyle(PaperGlassButtonStyle(.secondary))
                    .disabled(viewModel.isDeleting)
                    .accessibilityLabel("删除当前模型配置")
                }

                Spacer()

                Button("取消") {
                    viewModel.dismissEditor()
                }
                .buttonStyle(PaperGlassButtonStyle(.secondary))
                .keyboardShortcut(.cancelAction)

                Button {
                    Task { await viewModel.save() }
                } label: {
                    Label("保存模型", systemImage: "checkmark.circle")
                }
                .buttonStyle(PaperGlassButtonStyle(.primary))
                .disabled(viewModel.isSaving)
            }
        }
        .padding(24)
        .frame(width: 580)
        .background(tokens.backgroundPrimary)
        .destructiveConfirm(
            "删除本地模型",
            message: "删除后该模型配置将从本机移除，需要重新填写服务商与 API 密钥才能再次使用。",
            isPresented: $isConfirmingSheetDelete
        ) {
            Task { await viewModel.deleteSelectedProfile() }
        }
    }

    private var rowDeleteMessage: String {
        if let profile = profilePendingDeletion {
            return "确定删除「\(profile.displayName)」吗？删除后该模型配置与本地密钥将从本机移除。"
        }
        return "删除后该模型配置将从本机移除，需要重新填写服务商与 API 密钥才能再次使用。"
    }

    private var errorBinding: Binding<Bool> {
        Binding(
            get: { !viewModel.isEditorPresented && viewModel.errorMessage != nil },
            set: { newValue in
                if !newValue {
                    viewModel.errorMessage = nil
                }
            }
        )
    }
}
