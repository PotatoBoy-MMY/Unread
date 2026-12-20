import SwiftUI

struct EmbeddingSettingsView: View {
    @StateObject private var viewModel: EmbeddingSettingsViewModel
    private let onBack: () -> Void
    @State private var showsOptions = false
    @EnvironmentObject private var themeManager: ThemeManager
    @Environment(\.colorScheme) private var colorScheme

    init(container: AppContainer, onBack: @escaping () -> Void) {
        _viewModel = StateObject(wrappedValue: EmbeddingSettingsViewModel(
            load: container.loadEmbeddingSettingsUseCase,
            save: container.saveEmbeddingSettingsUseCase,
            test: container.testEmbeddingConnectionUseCase
        ))
        self.onBack = onBack
    }

    var body: some View {
        let tokens = themeManager.tokens(for: colorScheme)
        VStack(alignment: .leading, spacing: 0) {
            SettingsSubpageHeader(title: "检索与向量", tokens: tokens, onBack: onBack) {
                SettingsSaveAction(
                    title: "保存向量设置", tokens: tokens, isSaving: viewModel.isSaving,
                    hasChanges: viewModel.hasUnsavedChanges, didSave: viewModel.didSave
                ) {
                    Task { await viewModel.save() }
                }
                .disabled(viewModel.savedSettings == nil || viewModel.isLoading)
            }
            if let error = viewModel.loadError {
                SettingsLoadFailure(message: error, tokens: tokens, retry: viewModel.load)
            } else if viewModel.isLoading {
                ProgressView().controlSize(.small)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                PaperScrollView {
                    PaperContentColumn {
                        providerCard(tokens: tokens)
                            .padding(PaperSpacing.xl)
                    }
                }
            }
        }
        .background(tokens.backgroundPrimary)
        .disabled(viewModel.isSaving)
        .task { await viewModel.load() }
        .onDisappear { viewModel.invalidateTest() }
    }

    private func providerCard(tokens: ThemeTokens) -> some View {
        let offline = viewModel.providerKind == .localHashing
        return PaperCard(tokens: tokens, padding: PaperSpacing.lg) {
            VStack(alignment: .leading, spacing: 0) {
                PaperSectionHeader(tokens: tokens, title: "向量模型", systemImage: "square.stack.3d.up") {
                    SettingsCapsulePicker(
                        options: EmbeddingProviderKind.allCases,
                        selection: Binding(get: { viewModel.providerKind }, set: { viewModel.selectProvider($0) }),
                        tokens: tokens, compact: true, label: { $0.settingsTitle }
                    )
                }
                .padding(.bottom, PaperSpacing.md)
                PaperDivider(tokens: tokens)
                if !offline {
                    remoteFields(tokens: tokens)
                    PaperDivider(tokens: tokens)
                }
                SettingsConnectionTest(
                    tokens: tokens, isTesting: viewModel.isTesting, feedback: viewModel.feedback,
                    title: offline ? "测试离线向量" : "测试连接", test: viewModel.testConnection
                )
                .padding(.top, PaperSpacing.md)
                if let message = viewModel.saveError {
                    SettingsFeedbackLabel(feedback: .failure(message), tokens: tokens)
                        .padding(.top, PaperSpacing.sm)
                }
            }
        }
    }

    @ViewBuilder private func remoteFields(tokens: ThemeTokens) -> some View {
        PaperSettingsRow(tokens: tokens, title: "接口地址") {
            SettingsTextField(
                tokens: tokens, label: "接口地址", placeholder: viewModel.providerKind.defaultBaseURL ?? "",
                text: $viewModel.baseURL
            )
        }
        PaperSettingsRowDivider(tokens: tokens)
        PaperSettingsRow(tokens: tokens, title: "API 密钥") {
            SettingsOptionalKeyField(
                tokens: tokens, text: $viewModel.apiKey,
                placeholder: viewModel.usesLocalEndpoint ? "本地可留空" : "请输入 API 密钥",
                hasStoredKey: viewModel.hasSavedAPIKey, pendingRemoval: viewModel.pendingClearAPIKey,
                clear: viewModel.clearAPIKey, undo: viewModel.undoClearAPIKey
            )
        }
        PaperSettingsRowDivider(tokens: tokens)
        PaperSettingsRow(tokens: tokens, title: "模型名称") {
            SettingsTextField(
                tokens: tokens, label: "模型名称", placeholder: viewModel.providerKind.defaultModelName,
                text: $viewModel.modelName
            )
        }
        PaperSettingsRowDivider(tokens: tokens)
        SettingsOptions(
            title: "高级选项", tokens: tokens,
            summary: viewModel.dimensionsText.isEmpty ? "自动维度" : "\(viewModel.dimensionsText) 维",
            isExpanded: $showsOptions
        ) {
            PaperSettingsRow(tokens: tokens, title: "向量维度") {
                SettingsTextField(tokens: tokens, label: "向量维度", placeholder: "自动", text: $viewModel.dimensionsText)
            }
        }
    }
}

private extension EmbeddingProviderKind {
    var settingsTitle: String {
        switch self {
        case .localHashing: return "离线哈希"
        case .openAICompatible: return "OpenAI 兼容"
        case .gemini: return "Gemini"
        }
    }
}
