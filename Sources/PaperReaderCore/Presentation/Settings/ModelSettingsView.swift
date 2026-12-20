//
//  ModelSettingsView.swift
//  PaperReaderCore
//
//  作用：提供「本地 API 与模型」设置页面，展示已配置模型列表（支持编辑与删除），并通过弹窗表单新增或编辑本地模型。
//  运行：由 SettingsView 导航展示，并由 ModelSettingsViewModel 驱动。
//  输入：AppContainer 注入的模型档案用例与发现/测试服务。
//  输出：渲染模型档案列表与弹窗配置表单，并将用户操作转发给 ViewModel。
//  注意事项：密钥仅经本机凭据服务保存；表单内全部输入框支持复制粘贴；点击「新增本地模型」或列表项才弹出表单；删除操作均需二次确认。
//

import SwiftUI

struct ModelSettingsView: View {
    @StateObject private var viewModel: ModelSettingsViewModel
    private let onBack: (() -> Void)?
    @State private var profilePendingDeletion: ModelProfile?
    @State private var isConfirmingRowDelete = false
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
            ModelProfileEditor(viewModel: viewModel, tokens: tokens)
        }
        .paperErrorAlert("操作失败", message: viewModel.errorMessage ?? "", isPresented: errorBinding)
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
                if viewModel.isLoading {
                    ProgressView()
                        .controlSize(.small)
                        .frame(maxWidth: .infinity, minHeight: 120)
                } else if viewModel.profiles.isEmpty {
                    PaperEmptyState(
                        tokens: tokens, systemImage: "key", title: "还没有本地模型", expandsVertically: false
                    ) {
                        addModelButton
                    }
                } else {
                    PaperSectionHeader(
                        tokens: tokens, title: "模型", countText: "\(viewModel.profiles.count) 个", systemImage: "cpu"
                    ) {
                        addModelButton
                    }
                    PaperDivider(tokens: tokens)
                    LazyVStack(alignment: .leading, spacing: PaperSpacing.sm) {
                        ForEach(viewModel.profiles) { profile in
                            profileRow(profile, tokens: tokens)
                        }
                    }
                }
            }
        }
    }

    private var addModelButton: some View {
        Button {
            viewModel.startNewProfile()
        } label: {
            Label("新增本地模型", systemImage: "plus")
        }
        .buttonStyle(PaperGlassButtonStyle(.primary, compact: true))
        .disabled(viewModel.isDeleting)
    }

    private func profileRow(_ profile: ModelProfile, tokens: ThemeTokens) -> some View {
        let isHovered = hoveredProfileID == profile.id
        let showsCustomName = profile.displayName != profile.effectiveDisplayName
        let keyStatus = viewModel.keyStatus(for: profile)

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
                        Text(showsCustomName ? profile.displayName : profile.modelName)
                            .font(.body.weight(.medium))
                            .foregroundStyle(tokens.textPrimary)
                            .lineLimit(1)
                        Text(showsCustomName ? profile.effectiveDisplayName : profile.providerKind.displayName)
                            .font(.caption)
                            .foregroundStyle(tokens.textSecondary)
                            .lineLimit(1)
                    }

                    Spacer(minLength: PaperSpacing.sm)

                    if profile.isDefault {
                        SettingsPillBadge(text: "默认", tokens: tokens)
                    }
                    SettingsPillBadge(text: keyStatus.rawValue, tokens: tokens, tint: keyStatus == .missing ? tokens.warning : nil)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(profile.effectiveDisplayName)
            .accessibilityLabel(profile.displayName)
            .accessibilityValue((profile.isDefault ? "默认，" : "") + keyStatus.rawValue)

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
