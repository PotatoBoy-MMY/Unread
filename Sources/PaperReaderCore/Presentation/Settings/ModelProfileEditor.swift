import SwiftUI

struct ModelProfileEditor: View {
    @ObservedObject var viewModel: ModelSettingsViewModel
    let tokens: ThemeTokens
    @State private var showsOptions = false
    @State private var confirmsDeletion = false
    @State private var formHeight: CGFloat = 252
    @State private var feedbackHeight: CGFloat = 16

    var body: some View {
        VStack(alignment: .leading, spacing: PaperSpacing.md) {
            HStack {
                Text(viewModel.isEditingExistingProfile ? "编辑模型" : "新增模型")
                    .font(.headline)
                    .foregroundStyle(tokens.textPrimary)
                Spacer()
                PaperIconButton(tokens: tokens, systemImage: "xmark", label: "关闭", action: viewModel.dismissEditor)
            }

            // 从阅读器弹出的设置窗口高度有限，展开高级选项时保持操作区可见。
            measuredSection(height: $formHeight, limit: min(398, 410 - visibleFeedbackHeight)) {
                fields
            }

            if let feedback {
                measuredSection(height: $feedbackHeight, limit: 80) {
                    SettingsFeedbackLabel(feedback: feedback, tokens: tokens)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            actions
        }
        .padding(PaperSpacing.xl)
        .frame(width: 600)
        .background(tokens.backgroundPrimary)
        .disabled(viewModel.isSaving || viewModel.isDeleting)
        .interactiveDismissDisabled(viewModel.isSaving || viewModel.isDeleting)
        .destructiveConfirm(
            "删除本地模型",
            message: "删除后该模型配置与对应的本地密钥将从本机移除。",
            isPresented: $confirmsDeletion
        ) {
            Task { await viewModel.deleteSelectedProfile() }
        }
    }

    private var feedback: SettingsFeedback? {
        viewModel.errorMessage.map(SettingsFeedback.failure) ?? viewModel.connectionFeedback
    }

    private var visibleFeedbackHeight: CGFloat {
        feedback == nil ? 0 : min(80, feedbackHeight)
    }

    private func measuredSection<Content: View>(
        height: Binding<CGFloat>, limit: CGFloat, @ViewBuilder content: () -> Content
    ) -> some View {
        PaperScrollView {
            content().background {
                GeometryReader { geometry in
                    Color.clear.preference(key: FormHeight.self, value: geometry.size.height)
                }
            }
        }
        .frame(height: min(limit, height.wrappedValue))
        .onPreferenceChange(FormHeight.self) { value in
            if value > 0 { height.wrappedValue = ceil(value) }
        }
    }

    private var fields: some View {
        PaperCard(tokens: tokens) {
            VStack(alignment: .leading, spacing: 0) {
                SettingsModelFields(
                    tokens: tokens, provider: $viewModel.providerKind, baseURL: $viewModel.baseURL,
                    apiKey: $viewModel.apiKey, modelName: $viewModel.modelName,
                    keyPlaceholder: viewModel.apiKeyPlaceholder, catalog: viewModel.catalog,
                    fetch: viewModel.fetchRemoteModels
                )
                PaperDivider(tokens: tokens)
                    .padding(.top, PaperSpacing.xs)
                SettingsOptions(
                    title: "高级选项", tokens: tokens,
                    summary: viewModel.advancedSummary, isExpanded: $showsOptions
                ) {
                    if viewModel.providerKind.supportsCustomAPIProtocol {
                        SettingsProtocolRow(tokens: tokens, selection: $viewModel.apiProtocol)
                        PaperSettingsRowDivider(tokens: tokens)
                    }
                    PaperSettingsRow(tokens: tokens, title: "上下文窗口") {
                        SettingsTextField(
                            tokens: tokens, label: "上下文窗口", placeholder: viewModel.contextWindowHelpText,
                            text: $viewModel.contextWindowTokensText
                        )
                    }
                    PaperSettingsRowDivider(tokens: tokens)
                    PaperSettingsRow(tokens: tokens, title: "视觉看图") {
                        Toggle("视觉看图", isOn: $viewModel.supportsVision)
                            .labelsHidden()
                            .toggleStyle(.switch)
                    }
                }
            }
        }
    }

    private var actions: some View {
        HStack(spacing: PaperSpacing.sm) {
            SettingsConnectionTest(
                tokens: tokens, isTesting: viewModel.isTestingConnection, feedback: nil, test: viewModel.testConnection
            )
            if viewModel.isEditingExistingProfile {
                Button(role: .destructive) {
                    confirmsDeletion = true
                } label: {
                    Label("删除", systemImage: "trash").foregroundStyle(tokens.danger)
                }
                .buttonStyle(PaperGlassButtonStyle(.ghost))
                .accessibilityLabel("删除当前模型配置")
            }
            Button("取消", action: viewModel.dismissEditor)
                .buttonStyle(PaperGlassButtonStyle(.secondary))
                .keyboardShortcut(.cancelAction)
            Button {
                Task { await viewModel.save() }
            } label: {
                Label("保存模型", systemImage: "checkmark")
            }
            .buttonStyle(PaperGlassButtonStyle(.primary))
            .keyboardShortcut("s", modifiers: .command)
        }
    }

    private struct FormHeight: PreferenceKey {
        static let defaultValue: CGFloat = 0
        static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
            value = max(value, nextValue())
        }
    }
}
