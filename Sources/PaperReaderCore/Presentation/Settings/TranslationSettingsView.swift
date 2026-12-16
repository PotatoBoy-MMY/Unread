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
            engineManager: container.pdfTranslationEngineManager
        ))
    }

    var body: some View {
        let tokens = themeManager.tokens(for: colorScheme)

        VStack(alignment: .leading, spacing: 0) {
            SettingsSubpageHeader(title: "翻译设置", tokens: tokens, onBack: onBack) {
                HStack(spacing: PaperSpacing.sm) {
                    if let statusMessage = viewModel.statusMessage {
                        SettingsPillBadge(text: statusMessage, tokens: tokens)
                    }

                    Button {
                        Task {
                            await viewModel.save()
                        }
                    } label: {
                        Label("保存翻译设置", systemImage: "checkmark")
                    }
                    .buttonStyle(PaperGlassButtonStyle(.primary, compact: true))
                }
            }

            content(tokens: tokens)
        }
        .background(tokens.backgroundPrimary)
        .task {
            await viewModel.load()
        }
        .paperErrorAlert("操作失败", message: viewModel.errorMessage ?? "", isPresented: errorBinding)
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

    // MARK: - 翻译服务

    private func serviceCard(tokens: ThemeTokens) -> some View {
        PaperCard(tokens: tokens, padding: PaperSpacing.lg) {
            VStack(alignment: .leading, spacing: PaperSpacing.md) {
                Label("翻译服务", systemImage: "character.book.closed")
                    .font(.headline)
                    .foregroundStyle(tokens.textPrimary)

                PaperDivider(tokens: tokens, strength: .subtle)

                VStack(spacing: 0) {
                    PaperSettingsRow(tokens: tokens, title: "默认翻译方式", labelWidth: 156) {
                        SettingsCapsulePicker(
                            options: TranslationServiceKind.allCases,
                            selection: $viewModel.serviceKind,
                            tokens: tokens,
                            compact: true,
                            label: \.displayName
                        )
                        .onChange(of: viewModel.serviceKind) { _ in
                            viewModel.clearConnectionTestMessage()
                        }
                    }

                    PaperSettingsRowDivider(tokens: tokens, labelWidth: 156)

                    PaperSettingsRow(tokens: tokens, title: "目标语言", labelWidth: 156) {
                        PaperMenuButton(
                            tokens: tokens,
                            title: targetLanguageDisplayName(for: viewModel.targetLanguage),
                            prominence: .secondary,
                            size: .compact
                        ) {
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

                    if viewModel.serviceKind != .llm {
                        if viewModel.serviceKind == .microsoft {
                            PaperSettingsRowDivider(tokens: tokens, labelWidth: 156)

                            PaperSettingsRow(tokens: tokens, title: "Azure 密钥 (选填)", labelWidth: 156) {
                                HStack(spacing: PaperSpacing.sm) {
                                    PaperAPIKeyField(
                                        tokens: tokens,
                                        placeholder: viewModel.hasStoredMicrosoftAPIKey
                                            ? "已保存，留空沿用"
                                            : "留空走免密钥通道",
                                        text: $viewModel.microsoftAPIKey
                                    )

                                    if viewModel.hasStoredMicrosoftAPIKey {
                                        Button("清除密钥") {
                                            viewModel.clearMicrosoftAPIKey()
                                        }
                                        .buttonStyle(PaperGlassButtonStyle(.ghost, compact: true))
                                    }
                                }
                            }

                            PaperSettingsRowDivider(tokens: tokens, labelWidth: 156)

                            PaperSettingsRow(tokens: tokens, title: "Azure 接口 (选填)", labelWidth: 156) {
                                TextField(
                                    TranslationSettings.defaultMicrosoftEndpointURL,
                                    text: $viewModel.microsoftEndpointURL
                                )
                                .textFieldStyle(.plain)
                                .disableAutocorrection(true)
                            }

                            PaperSettingsRowDivider(tokens: tokens, labelWidth: 156)

                            PaperSettingsRow(tokens: tokens, title: "Azure 区域 (选填)", labelWidth: 156) {
                                TextField("eastus / global", text: $viewModel.microsoftRegion)
                                    .textFieldStyle(.plain)
                                    .disableAutocorrection(true)
                            }
                        }

                        PaperSettingsRowDivider(tokens: tokens, labelWidth: 156)

                        PaperSettingsRow(tokens: tokens, title: "连通性测试", labelWidth: 156) {
                            HStack(spacing: PaperSpacing.sm) {
                                Button {
                                    Task { await viewModel.testBuiltInServiceConnection() }
                                } label: {
                                    if viewModel.isTestingConnection {
                                        ProgressView().controlSize(.small)
                                    } else {
                                        Label(
                                            viewModel.serviceKind == .microsoft ? "测试微软翻译连接" : "测试谷歌翻译连接",
                                            systemImage: "bolt.horizontal.circle"
                                        )
                                    }
                                }
                                .buttonStyle(PaperGlassButtonStyle(.secondary, compact: true))
                                .disabled(viewModel.isTestingConnection)

                                if let msg = viewModel.connectionTestMessage {
                                    Text(msg)
                                        .font(.caption)
                                        .foregroundStyle(msg.hasPrefix("连接成功") ? tokens.success : tokens.danger)
                                        .lineLimit(2)
                                }
                            }
                        }
                    }

                    if viewModel.serviceKind == .llm {
                        PaperSettingsRowDivider(tokens: tokens, labelWidth: 156)

                        PaperSettingsRow(tokens: tokens, title: "快速填充", labelWidth: 156) {
                            PaperMenuButton(
                                tokens: tokens,
                                title: viewModel.modelProfileCandidates.isEmpty
                                    ? "暂无模型档案"
                                    : "从模型档案导入…",
                                systemImage: "square.and.arrow.down",
                                prominence: .secondary,
                                size: .compact
                            ) {
                                ForEach(viewModel.modelProfileCandidates) { profile in
                                    Button(profile.effectiveDisplayName) {
                                        Task { await viewModel.applyModelProfile(profile) }
                                    }
                                }
                            }
                            .disabled(viewModel.modelProfileCandidates.isEmpty)
                        }

                        PaperSettingsRowDivider(tokens: tokens, labelWidth: 156)

                        PaperSettingsRow(tokens: tokens, title: "Provider", labelWidth: 156) {
                            PaperMenuButton(
                                tokens: tokens,
                                title: viewModel.llmProviderKind.displayName,
                                prominence: .secondary,
                                size: .compact
                            ) {
                                ForEach(LLMProviderKind.allCases, id: \.self) { kind in
                                    Button {
                                        viewModel.updateLLMProviderKind(kind)
                                    } label: {
                                        if viewModel.llmProviderKind == kind {
                                            Label(kind.displayName, systemImage: "checkmark")
                                        } else {
                                            Text(kind.displayName)
                                        }
                                    }
                                }
                            }
                        }

                        if viewModel.llmProviderKind.supportsCustomAPIProtocol {
                            PaperSettingsRowDivider(tokens: tokens, labelWidth: 156)

                            PaperSettingsRow(tokens: tokens, title: "接口协议", labelWidth: 156) {
                                PaperMenuButton(
                                    tokens: tokens,
                                    title: viewModel.llmAPIProtocol.displayName,
                                    prominence: .secondary,
                                    size: .compact
                                ) {
                                    ForEach(LLMAPIProtocol.allCases, id: \.self) { proto in
                                        Button {
                                            viewModel.llmAPIProtocol = proto
                                        } label: {
                                            if viewModel.llmAPIProtocol == proto {
                                                Label(proto.displayName, systemImage: "checkmark")
                                            } else {
                                                Text(proto.displayName)
                                            }
                                        }
                                    }
                                }
                            }
                        }

                        PaperSettingsRowDivider(tokens: tokens, labelWidth: 156)

                        PaperSettingsRow(tokens: tokens, title: "接口地址", labelWidth: 156) {
                            TextField(viewModel.llmProviderKind.defaultBaseURL, text: $viewModel.llmBaseURL)
                                .textFieldStyle(.plain)
                                .disableAutocorrection(true)
                        }

                        PaperSettingsRowDivider(tokens: tokens, labelWidth: 156)

                        PaperSettingsRow(tokens: tokens, title: "模型名", labelWidth: 156) {
                            TextField(viewModel.llmProviderKind.modelPlaceholder, text: $viewModel.llmModelName)
                                .textFieldStyle(.plain)
                                .disableAutocorrection(true)
                        }

                        PaperSettingsRowDivider(tokens: tokens, labelWidth: 156)

                        PaperSettingsRow(tokens: tokens, title: "API 密钥", labelWidth: 156) {
                            PaperAPIKeyField(
                                tokens: tokens,
                                placeholder: viewModel.hasStoredAPIKey ? "留空沿用原密钥" : "本地可留空",
                                text: $viewModel.llmAPIKey
                            )
                        }

                        PaperSettingsRowDivider(tokens: tokens, labelWidth: 156)

                        PaperSettingsRow(tokens: tokens, title: "连通性测试", labelWidth: 156) {
                            HStack(spacing: PaperSpacing.sm) {
                                Button {
                                    Task { await viewModel.testConnection() }
                                } label: {
                                    if viewModel.isTestingConnection {
                                        ProgressView().controlSize(.small)
                                    } else {
                                        Label("测试翻译模型连接", systemImage: "bolt.horizontal.circle")
                                    }
                                }
                                .buttonStyle(PaperGlassButtonStyle(.secondary, compact: true))
                                .disabled(viewModel.isTestingConnection)

                                if let msg = viewModel.connectionTestMessage {
                                    Text(msg)
                                        .font(.caption)
                                        .foregroundStyle(msg.hasPrefix("连接成功") ? tokens.success : tokens.danger)
                                        .lineLimit(2)
                                }
                            }
                        }
                    }

                    PaperSettingsRowDivider(tokens: tokens, labelWidth: 156)

                    PaperSettingsRow(tokens: tokens, title: "扫描件识别", labelWidth: 156) {
                        Toggle("Apple Vision OCR", isOn: $viewModel.enableOCRFallback)
                            .toggleStyle(.switch)
                    }
                }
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
                }

                PaperDivider(tokens: tokens, strength: .subtle)

                HStack(spacing: PaperSpacing.sm) {
                    TextField("原文术语，如 Attention", text: $viewModel.newGlossarySource)
                        .textFieldStyle(.roundedBorder)
                    Text("→")
                        .foregroundStyle(tokens.textTertiary)
                    TextField("目标译文，如 注意力机制", text: $viewModel.newGlossaryTarget)
                        .textFieldStyle(.roundedBorder)
                    Button("添加术语") {
                        viewModel.addGlossaryEntry()
                    }
                    .buttonStyle(PaperGlassButtonStyle(.secondary, compact: true))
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
                } else if viewModel.engineStatus?.isReady != true,
                          let errorDetail = viewModel.engineLastErrorMessage {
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
