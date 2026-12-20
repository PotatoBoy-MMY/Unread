import SwiftUI

/// 对话与翻译共用输入顺序和列表交互。各自的凭据仍由对应的 ViewModel 解析。
struct SettingsModelFields: View {
    let tokens: ThemeTokens
    @Binding var provider: LLMProviderKind
    @Binding var baseURL: String
    @Binding var apiKey: String
    @Binding var modelName: String
    let keyPlaceholder: String
    var modelPlaceholder: String?
    let catalog: SettingsModelCatalog
    let fetch: () async -> Void

    var body: some View {
        VStack(spacing: 0) {
            PaperSettingsRow(tokens: tokens, title: "服务商") {
                PaperMenuButton(tokens: tokens, title: provider.displayName) {
                    ForEach(LLMProviderKind.localAPIConfigurableCases, id: \.self) { kind in
                        Button {
                            provider = kind
                        } label: {
                            if provider == kind {
                                Label(kind.displayName, systemImage: "checkmark")
                            } else {
                                Text(kind.displayName)
                            }
                        }
                    }
                }
                .accessibilityLabel("服务商")
                .accessibilityValue(provider.displayName)
            }
            PaperSettingsRowDivider(tokens: tokens)
            PaperSettingsRow(tokens: tokens, title: "接口地址") {
                SettingsTextField(tokens: tokens, label: "接口地址", placeholder: provider.defaultBaseURL, text: $baseURL)
            }
            PaperSettingsRowDivider(tokens: tokens)
            PaperSettingsRow(tokens: tokens, title: "API 密钥") {
                PaperAPIKeyField(tokens: tokens, placeholder: keyPlaceholder, text: $apiKey, bordered: true)
            }
            PaperSettingsRowDivider(tokens: tokens)
            PaperSettingsRow(tokens: tokens, title: "模型名称") {
                SettingsModelField(
                    tokens: tokens, placeholder: modelPlaceholder ?? provider.modelPlaceholder, name: $modelName,
                    catalog: catalog, fetch: fetch
                )
            }
        }
    }
}

struct SettingsProtocolRow: View {
    let tokens: ThemeTokens
    @Binding var selection: LLMAPIProtocol

    var body: some View {
        PaperSettingsRow(tokens: tokens, title: "接口协议") {
            PaperMenuButton(tokens: tokens, title: selection.displayName) {
                ForEach(LLMAPIProtocol.allCases, id: \.self) { kind in
                    Button {
                        selection = kind
                    } label: {
                        if selection == kind {
                            Label(kind.displayName, systemImage: "checkmark")
                        } else {
                            Text(kind.displayName)
                        }
                    }
                }
            }
            .accessibilityLabel("接口协议")
            .accessibilityValue(selection.displayName)
        }
    }
}

private struct SettingsModelField: View {
    let tokens: ThemeTokens
    let placeholder: String
    @Binding var name: String
    @ObservedObject var catalog: SettingsModelCatalog
    let fetch: () async -> Void

    @State private var isSelecting = false
    @State private var task: Task<Void, Never>?

    var body: some View {
        VStack(alignment: .leading, spacing: PaperSpacing.xs) {
            HStack(spacing: PaperSpacing.sm) {
                SettingsTextField(tokens: tokens, label: "模型名称", placeholder: placeholder, text: $name)
                Button {
                    if catalog.models.isEmpty {
                        requestList()
                    } else {
                        isSelecting = true
                    }
                } label: {
                    if catalog.isLoading {
                        HStack(spacing: PaperSpacing.xs) {
                            ProgressView().controlSize(.small)
                            Text("获取中…")
                        }
                    } else if catalog.models.isEmpty {
                        Label("获取列表", systemImage: "arrow.down.circle")
                    } else {
                        Label("选择模型 (\(catalog.models.count))", systemImage: "chevron.down")
                    }
                }
                .buttonStyle(PaperGlassButtonStyle(.secondary, compact: true))
                .fixedSize()
                .disabled(catalog.isLoading)
                .popover(isPresented: $isSelecting) {
                    SettingsModelPicker(tokens: tokens, models: catalog.models, selection: name) { choice in
                        name = choice
                        isSelecting = false
                    } refresh: {
                        isSelecting = false
                        requestList()
                    }
                }
            }
            if let feedback = catalog.feedback {
                SettingsFeedbackLabel(feedback: feedback, tokens: tokens)
                    .padding(.bottom, PaperSpacing.sm)
            }
        }
        .onChange(of: catalog.models.isEmpty) { if $0 { isSelecting = false } }
        .onDisappear { task?.cancel() }
    }

    private func requestList() {
        task?.cancel()
        let initialName = name
        task = Task {
            await fetch()
            guard !Task.isCancelled else { return }
            guard initialName == name else {
                catalog.clearFeedback()
                return
            }
            guard catalog.feedback == nil, !catalog.models.isEmpty else { return }
            isSelecting = true
        }
    }
}

struct SettingsModelPicker: View {
    let tokens: ThemeTokens
    let models: [String]
    let selection: String
    let choose: (String) -> Void
    let refresh: () -> Void

    @State private var query = ""
    @State private var hovered: String?
    @FocusState private var isSearching: Bool

    var body: some View {
        let matches = SettingsModelCatalog.matches(models, search: query)
        VStack(spacing: PaperSpacing.sm) {
            HStack(spacing: PaperSpacing.sm) {
                PaperTextFieldSurface(tokens: tokens) {
                    HStack(spacing: PaperSpacing.sm) {
                        Image(systemName: "magnifyingglass").foregroundStyle(tokens.textSecondary)
                        TextField("搜索模型", text: $query)
                            .textFieldStyle(.plain)
                            .disableAutocorrection(true)
                            .focused($isSearching)
                            .onSubmit {
                                if matches.count == 1, let match = matches.first { choose(match) }
                            }
                        Text("\(matches.count)")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(tokens.textSecondary)
                    }
                }
                PaperIconButton(tokens: tokens, systemImage: "arrow.clockwise", label: "刷新模型列表", action: refresh)
            }
            PaperDivider(tokens: tokens)
            if matches.isEmpty {
                Text("没有匹配的模型")
                    .foregroundStyle(tokens.textSecondary)
                    .frame(height: 52)
            } else {
                PaperScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(matches, id: \.self) { model in
                            Button {
                                choose(model)
                            } label: {
                                HStack(spacing: PaperSpacing.sm) {
                                    Text(model)
                                        .lineLimit(1)
                                        .truncationMode(.middle)
                                    Spacer(minLength: 0)
                                    if selection == model {
                                        Image(systemName: "checkmark")
                                    }
                                }
                                .foregroundStyle(tokens.textPrimary)
                                .padding(.horizontal, PaperSpacing.sm)
                                .frame(height: 32)
                                .background(
                                    hovered == model || selection == model ? tokens.accentSoft.opacity(0.5) : .clear,
                                    in: RoundedRectangle(cornerRadius: PaperRadius.sm, style: .continuous)
                                )
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityAddTraits(selection == model ? .isSelected : [])
                            .onHover { inside in
                                if inside { hovered = model } else if hovered == model { hovered = nil }
                            }
                            .help(model)
                        }
                    }
                }
                .frame(height: CGFloat(min(matches.count, 7)) * 32)
            }
        }
        .padding(PaperSpacing.md)
        .frame(width: 344)
        .background(tokens.backgroundPrimary)
        .onAppear { isSearching = true }
    }
}
