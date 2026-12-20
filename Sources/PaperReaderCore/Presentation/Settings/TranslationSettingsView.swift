//
//  TranslationSettingsView.swift
//  PaperReaderCore
//
//  作用：提供「设置 → 翻译」视图，支持默认翻译方式、LLM 翻译端点测试、档案导入、术语表与 BabelDOC 全文翻译引擎管理。
//  运行：由 SettingsView 导航进入，并由 TranslationSettingsViewModel 驱动。
//  输入：AppContainer 注入的翻译设置及测试/引擎用例。
//  输出：渲染翻译配置表单并响应保存、测试连接与引擎安装动作。
//  注意事项：LLM 翻译和全文排版引擎共用此配置，支持兼容 OpenAI 格式的本地无密钥模型。
//

import SwiftUI

struct TranslationSettingsView: View {
    @StateObject private var viewModel: TranslationSettingsViewModel
    private let onBack: (() -> Void)?
    @State private var showsAzureOptions = false
    @State private var showsModelOptions = false
    @EnvironmentObject private var themeManager: ThemeManager
    @Environment(\.colorScheme) private var colorScheme

    init(container: AppContainer, onBack: @escaping () -> Void) {
        self.onBack = onBack
        _viewModel = StateObject(wrappedValue: TranslationSettingsViewModel(
            loadTranslationSettingsUseCase: container.loadTranslationSettingsUseCase,
            saveTranslationSettingsUseCase: container.saveTranslationSettingsUseCase,
            loadEngineStatusUseCase: container.loadPDFTranslationEngineStatusUseCase,
            prepareEngineUseCase: container.preparePDFTranslationEngineUseCase,
            importLLMConfigUseCase: container.importTranslationLLMConfigUseCase,
            testModelConnectionUseCase: container.testModelConnectionUseCase,
            testMicrosoftTranslationUseCase: container.testMicrosoftTranslationUseCase,
            translateSelectionUseCase: container.translateSelectionUseCase,
            testGoogleTranslationUseCase: container.testGoogleTranslationUseCase,
            engineManager: container.pdfTranslationEngineManager,
            listRemoteModelsUseCase: container.listRemoteModelsUseCase,
            loadModelProfilesUseCase: container.loadModelProfilesUseCase,
            loadChatPreferencesUseCase: container.loadChatPreferencesUseCase
        ))
    }

    var body: some View {
        let tokens = themeManager.tokens(for: colorScheme)

        VStack(alignment: .leading, spacing: 0) {
            SettingsSubpageHeader(title: "翻译设置", tokens: tokens, onBack: onBack) {
                SettingsSaveAction(
                    title: "保存翻译设置", tokens: tokens, isSaving: viewModel.isSaving,
                    hasChanges: viewModel.hasUnsavedChanges, didSave: viewModel.statusMessage != nil
                ) {
                    Task { await viewModel.save() }
                }
                .disabled(viewModel.savedSettings == nil || viewModel.isLoading)
            }

            if let message = viewModel.errorMessage {
                SettingsFeedbackLabel(feedback: .failure(message), tokens: tokens)
                    .padding(.horizontal, PaperSpacing.xl)
                    .padding(.top, PaperSpacing.md)
            }
            if let error = viewModel.loadError {
                SettingsLoadFailure(message: error, tokens: tokens, retry: viewModel.load)
            } else if viewModel.isLoading {
                ProgressView().controlSize(.small)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                content(tokens: tokens)
            }
        }
        .background(tokens.backgroundPrimary)
        .disabled(viewModel.isSaving)
        .onDisappear { viewModel.invalidateModelSource() }
        .task { await viewModel.load() }
        .onReceive(NotificationCenter.default.publisher(for: .paperReaderModelProfilesDidChange)) { _ in
            Task { await viewModel.loadModelProfileCandidates() }
        }
    }

    private func content(tokens: ThemeTokens) -> some View {
        PaperScrollView {
            PaperContentColumn(maxWidth: 880) {
                VStack(alignment: .leading, spacing: PaperSpacing.md) {
                    serviceCard(tokens: tokens)
                    glossaryCard(tokens: tokens)
                    engineCard(tokens: tokens)
                }
                .padding(PaperSpacing.xl)
            }
        }
    }

    private func serviceCard(tokens: ThemeTokens) -> some View {
        PaperCard(tokens: tokens, padding: PaperSpacing.lg) {
            VStack(alignment: .leading, spacing: 0) {
                PaperSectionHeader(tokens: tokens, title: "默认翻译方式", systemImage: "character.book.closed") {
                    SettingsCapsulePicker(
                        options: TranslationServiceKind.allCases, selection: $viewModel.serviceKind,
                        tokens: tokens, compact: true, label: { $0 == .llm ? "大模型" : $0.displayName }
                    )
                }
                .padding(.bottom, PaperSpacing.md)
                PaperDivider(tokens: tokens)
                PaperSettingsRow(tokens: tokens, title: "目标语言") {
                    PaperMenuButton(tokens: tokens, title: targetLanguageDisplayName(for: viewModel.targetLanguage)) {
                        ForEach(Self.targetLanguageOptions, id: \.code) { option in
                            Button {
                                viewModel.targetLanguage = option.code
                            } label: {
                                if viewModel.targetLanguage == option.code {
                                    Label(option.label, systemImage: "checkmark")
                                } else {
                                    Text(option.label)
                                }
                            }
                        }
                    }
                }
                switch viewModel.serviceKind {
                case .google:
                    EmptyView()
                case .microsoft:
                    azureOptions(tokens: tokens)
                case .llm:
                    translationModel(tokens: tokens)
                }
                PaperSettingsRowDivider(tokens: tokens)
                PaperSettingsRow(tokens: tokens, title: "扫描件识别") {
                    Toggle("Apple Vision OCR", isOn: $viewModel.enableOCRFallback)
                        .toggleStyle(.switch)
                }
                PaperDivider(tokens: tokens)
                SettingsConnectionTest(
                    tokens: tokens, isTesting: viewModel.isTestingConnection, feedback: viewModel.connectionFeedback,
                    title: viewModel.serviceKind == .llm && viewModel.usesChatModel ? "测试对话模型" : "测试连接"
                ) {
                    if viewModel.serviceKind == .llm {
                        await viewModel.testConnection()
                    } else {
                        await viewModel.testBuiltInServiceConnection()
                    }
                }
                .padding(.top, PaperSpacing.md)
            }
        }
    }

    @ViewBuilder private func translationModel(tokens: ThemeTokens) -> some View {
        PaperSettingsRowDivider(tokens: tokens)
        PaperSettingsRow(tokens: tokens, title: "对话模型档案") {
            HStack(spacing: PaperSpacing.sm) {
                PaperMenuButton(
                    tokens: tokens, title: viewModel.modelProfileCandidates.isEmpty ? "暂无档案" : "导入并立即应用",
                    systemImage: "square.and.arrow.down"
                ) {
                    ForEach(viewModel.modelProfileCandidates) { profile in
                        Button(profile.effectiveDisplayName) {
                            Task { await viewModel.applyModelProfile(profile) }
                        }
                    }
                }
                .disabled(viewModel.modelProfileCandidates.isEmpty)
                if let error = viewModel.profilesError {
                    SettingsFeedbackLabel(feedback: .failure(error), tokens: tokens)
                    PaperIconButton(tokens: tokens, systemImage: "arrow.clockwise", label: "重新读取档案") {
                        Task { await viewModel.loadModelProfileCandidates() }
                    }
                } else if let feedback = viewModel.importFeedback {
                    SettingsFeedbackLabel(feedback: feedback, tokens: tokens)
                }
            }
        }
        PaperSettingsRowDivider(tokens: tokens)
        SettingsModelFields(
            tokens: tokens, provider: Binding(get: { viewModel.llmProviderKind }, set: { viewModel.updateLLMProviderKind($0) }),
            baseURL: $viewModel.llmBaseURL, apiKey: $viewModel.llmAPIKey, modelName: $viewModel.llmModelName,
            keyPlaceholder: viewModel.apiKeyPlaceholder,
            modelPlaceholder: viewModel.fallbackProfile == nil ? nil : "留空跟随对话模型",
            catalog: viewModel.catalog, fetch: viewModel.fetchRemoteModels
        )
        if viewModel.usesChatModel {
            PaperSettingsRowDivider(tokens: tokens)
            PaperSettingsRow(tokens: tokens, title: "跟随对话模型") {
                if let profile = viewModel.fallbackProfile {
                    Text(profile.effectiveDisplayName)
                        .foregroundStyle(tokens.textSecondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .help(profile.effectiveDisplayName)
                } else {
                    SettingsPillBadge(text: "尚未配置对话模型", tokens: tokens, tint: tokens.warning)
                }
            }
        }
        if viewModel.llmProviderKind.supportsCustomAPIProtocol {
            PaperSettingsRowDivider(tokens: tokens)
            SettingsOptions(
                title: "高级选项", tokens: tokens, summary: viewModel.llmAPIProtocol.displayName,
                isExpanded: $showsModelOptions
            ) {
                SettingsProtocolRow(tokens: tokens, selection: $viewModel.llmAPIProtocol)
            }
        }
    }

    @ViewBuilder private func azureOptions(tokens: ThemeTokens) -> some View {
        PaperSettingsRowDivider(tokens: tokens)
        SettingsOptions(
            title: "Azure 配置", tokens: tokens, summary: viewModel.azureSummary, isExpanded: $showsAzureOptions
        ) {
            PaperSettingsRow(tokens: tokens, title: "接口地址") {
                SettingsTextField(
                    tokens: tokens, label: "Azure 接口地址", placeholder: TranslationSettings.defaultMicrosoftEndpointURL,
                    text: $viewModel.microsoftEndpointURL
                )
            }
            PaperSettingsRowDivider(tokens: tokens)
            PaperSettingsRow(tokens: tokens, title: "Azure 区域") {
                SettingsTextField(tokens: tokens, label: "Azure 区域", placeholder: "选填，如 eastus", text: $viewModel.microsoftRegion)
            }
            PaperSettingsRowDivider(tokens: tokens)
            PaperSettingsRow(tokens: tokens, title: "Azure 密钥") {
                SettingsOptionalKeyField(
                    tokens: tokens, text: $viewModel.microsoftAPIKey, placeholder: "留空使用免密钥通道",
                    hasStoredKey: viewModel.hasStoredMicrosoftAPIKey, pendingRemoval: viewModel.pendingClearMicrosoftAPIKey,
                    clear: viewModel.clearMicrosoftAPIKey, undo: viewModel.undoClearMicrosoftAPIKey
                )
            }
        }
    }

    // MARK: - 专业术语表

    private func glossaryCard(tokens: ThemeTokens) -> some View {
        PaperCard(tokens: tokens, padding: PaperSpacing.lg) {
            VStack(alignment: .leading, spacing: PaperSpacing.md) {
                HStack(spacing: PaperSpacing.sm) {
                    Label("专业术语表", systemImage: "list.bullet.rectangle")
                        .font(.headline)
                        .foregroundStyle(tokens.textPrimary)

                    if !viewModel.glossary.isEmpty {
                        SettingsPillBadge(
                            text: "\(viewModel.glossary.count) 条",
                            tokens: tokens,
                            monospacedDigits: true
                        )
                    }

                    Spacer()
                    if viewModel.hasPendingGlossaryEntry {
                        SettingsPillBadge(
                            text: viewModel.isUpdatingGlossary ? "待更新" : "待添加",
                            tokens: tokens, tint: tokens.warning
                        )
                    }
                }

                PaperDivider(tokens: tokens, strength: .subtle)

                HStack(spacing: PaperSpacing.sm) {
                    SettingsTextField(tokens: tokens, label: "原文术语", placeholder: "原文术语", text: $viewModel.newGlossarySource)
                    Image(systemName: "arrow.right")
                        .foregroundStyle(tokens.textTertiary)
                    SettingsTextField(
                        tokens: tokens, label: "目标译文", placeholder: "目标译文", text: $viewModel.newGlossaryTarget,
                        onSubmit: viewModel.addGlossaryEntry
                    )
                    Button(viewModel.isUpdatingGlossary ? "更新术语" : "添加术语", action: viewModel.addGlossaryEntry)
                        .buttonStyle(PaperGlassButtonStyle(.secondary, compact: true))
                        .fixedSize()
                }
                if let error = viewModel.glossaryError {
                    SettingsFeedbackLabel(feedback: .failure(error), tokens: tokens)
                }

                if !viewModel.glossary.isEmpty {
                    VStack(spacing: PaperSpacing.xs) {
                        ForEach(viewModel.glossary) { entry in
                            HStack(spacing: PaperSpacing.sm) {
                                Text(entry.sourceTerm)
                                    .font(.callout.weight(.medium))
                                    .foregroundStyle(tokens.textPrimary)
                                Text("→")
                                    .font(.caption)
                                    .foregroundStyle(tokens.textTertiary)
                                Text(entry.targetTerm)
                                    .font(.callout)
                                    .foregroundStyle(tokens.textSecondary)
                                Spacer()
                                PaperIconButton(
                                    tokens: tokens,
                                    systemImage: "trash",
                                    label: "移除术语",
                                    isDestructive: true
                                ) {
                                    viewModel.removeGlossaryEntry(id: entry.id)
                                }
                            }
                            .padding(.horizontal, PaperSpacing.sm)
                            .padding(.vertical, 6)
                            .background(
                                tokens.backgroundSecondary.opacity(0.48),
                                in: RoundedRectangle(cornerRadius: PaperRadius.sm, style: .continuous)
                            )
                            .overlay {
                                RoundedRectangle(cornerRadius: PaperRadius.sm, style: .continuous)
                                    .strokeBorder(tokens.borderSubtle, lineWidth: 1)
                            }
                        }
                    }
                }
            }
        }
    }

    // MARK: - 高质量排版引擎

    private func engineCard(tokens: ThemeTokens) -> some View {
        PaperCard(tokens: tokens, padding: PaperSpacing.lg) {
            VStack(alignment: .leading, spacing: PaperSpacing.md) {
                HStack(alignment: .center, spacing: PaperSpacing.sm) {
                    Label("全文翻译排版引擎", systemImage: "doc.richtext")
                        .font(.headline)
                        .foregroundStyle(tokens.textPrimary)

                    engineBadge(tokens: tokens)

                    Spacer()

                    if viewModel.isPreparingEngine {
                        Button("取消安装") {
                            viewModel.cancelEnginePreparation()
                        }
                        .buttonStyle(PaperGlassButtonStyle(.ghost, compact: true))
                    } else {
                        Button(
                            viewModel.engineStatus?.isReady == true
                                ? "重新安装引擎"
                                : (viewModel.engineLastErrorMessage != nil ? "重试安装" : "安装高质量排版引擎")
                        ) {
                            viewModel.prepareEngine()
                        }
                        .buttonStyle(PaperGlassButtonStyle(.secondary, compact: true))
                    }
                }

                if let message = viewModel.enginePreparationMessage, viewModel.isPreparingEngine {
                    PaperDivider(tokens: tokens, strength: .subtle)

                    VStack(alignment: .leading, spacing: 6) {
                        ProgressView(value: viewModel.enginePreparationProgress)
                            .progressViewStyle(.linear)
                        Text("\(message) \(Int(viewModel.enginePreparationProgress * 100))%")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(tokens.textSecondary)
                    }
                } else if let errorDetail = viewModel.engineLastErrorMessage {
                    PaperDivider(tokens: tokens, strength: .subtle)

                    Label(errorDetail, systemImage: "exclamationmark.triangle")
                        .font(.caption)
                        .foregroundStyle(tokens.warning)
                        .textSelection(.enabled)
                }
            }
        }
    }

    private func engineBadge(tokens: ThemeTokens) -> some View {
        let status = viewModel.engineStatus
        let display: (text: String, tint: Color?) = {
            if viewModel.isPreparingEngine {
                return ("安装中", tokens.accent)
            }
            switch status?.state {
            case .ready:
                return (status?.version.map { "已就绪 · \($0)" } ?? "已就绪", tokens.success)
            case .broken:
                return ("需要修复", tokens.warning)
            case .notInstalled, .none:
                if viewModel.engineLastErrorMessage != nil {
                    return ("安装失败", tokens.warning)
                }
                return ("未安装", nil)
            }
        }()
        return SettingsPillBadge(text: display.text, tokens: tokens, tint: display.tint)
    }

    private static let targetLanguageOptions: [(code: String, label: String)] = [
        ("zh-Hans", "简体中文"),
        ("en", "English"),
        ("ja", "日本語"),
        ("ko", "한국어")
    ]

    private func targetLanguageDisplayName(for code: String) -> String {
        Self.targetLanguageOptions.first(where: { $0.code == code })?.label ?? code
    }

}
