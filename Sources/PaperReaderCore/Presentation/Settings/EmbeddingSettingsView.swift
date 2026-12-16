//
//  EmbeddingSettingsView.swift
//  PaperReaderCore
//
//  作用：提供本地/远程语义向量（RAG Embedding）设置界面，支持切换离线哈希、OpenAI 兼容及 Gemini 向量接口与连接测试。
//  运行：由 SettingsView 路由挂载并驱动。
//  输入：AppContainer 注入的 Embedding 设置读写与测试用例。
//  输出：持久化向量提供方设置，并在界面展示当前密钥状态与连接测试结果。
//  注意事项：API Key 使用 PaperAPIKeyField 输入并仅写入 macOS Keychain。
//

import SwiftUI

struct EmbeddingSettingsView: View {
    private let loadUseCase: LoadEmbeddingSettingsUseCase
    private let saveUseCase: SaveEmbeddingSettingsUseCase
    private let testUseCase: TestEmbeddingConnectionUseCase
    let onBack: () -> Void

    @State private var providerKind: EmbeddingProviderKind = .localHashing
    @State private var baseURL = ""
    @State private var modelName = ""
    @State private var apiKey = ""
    @State private var apiKeyRef: String?
    @State private var loadedProviderKind: EmbeddingProviderKind = .localHashing
    @State private var loadedAPIKeyRef: String?
    @State private var pendingClearAPIKey = false
    @State private var hasSavedAPIKey = false
    @State private var dimensionsText = ""
    @State private var isTesting = false
    @State private var statusMessage: String?
    @State private var errorMessage: String?
    @State private var isApplyingLoadedSettings = false
    @EnvironmentObject private var themeManager: ThemeManager
    @Environment(\.colorScheme) private var colorScheme

    init(container: AppContainer, onBack: @escaping () -> Void) {
        self.loadUseCase = container.loadEmbeddingSettingsUseCase
        self.saveUseCase = container.saveEmbeddingSettingsUseCase
        self.testUseCase = container.testEmbeddingConnectionUseCase
        self.onBack = onBack
    }

    var body: some View {
        let tokens = themeManager.tokens(for: colorScheme)

        VStack(alignment: .leading, spacing: 0) {
            SettingsSubpageHeader(title: "检索与向量", tokens: tokens, onBack: onBack) {
                HStack(spacing: PaperSpacing.sm) {
                    if let statusMessage {
                        SettingsPillBadge(text: statusMessage, tokens: tokens, tint: tokens.success)
                    }

                    Button {
                        Task { await save() }
                    } label: {
                        Label("保存向量设置", systemImage: "checkmark")
                    }
                    .buttonStyle(PaperGlassButtonStyle(.primary, compact: true))
                }
            }

            PaperScrollView {
                PaperContentColumn(maxWidth: 880) {
                    VStack(alignment: .leading, spacing: PaperSpacing.md) {
                        if let errorMessage, !errorMessage.isEmpty {
                            PaperCard(tokens: tokens, padding: PaperSpacing.md) {
                                HStack(spacing: PaperSpacing.sm) {
                                    Image(systemName: "exclamationmark.triangle.fill")
                                        .foregroundStyle(tokens.danger)
                                    Text(errorMessage)
                                        .font(.caption)
                                        .foregroundStyle(tokens.danger)
                                    Spacer()
                                }
                            }
                        }

                        providerCard(tokens: tokens)

                        if providerKind != .localHashing {
                            endpointCard(tokens: tokens)
                        }
                    }
                    .padding(PaperSpacing.xl)
                }
            }
        }
        .background(tokens.backgroundPrimary)
        .task {
            await load()
        }
    }

    private func providerCard(tokens: ThemeTokens) -> some View {
        PaperCard(tokens: tokens, padding: PaperSpacing.lg) {
            VStack(alignment: .leading, spacing: PaperSpacing.md) {
                Label("向量模型提供方", systemImage: "square.stack.3d.up")
                    .font(.headline)
                    .foregroundStyle(tokens.textPrimary)

                PaperDivider(tokens: tokens, strength: .subtle)

                VStack(spacing: 0) {
                    PaperSettingsRow(tokens: tokens, title: "提供方", labelWidth: 120) {
                        SettingsCapsulePicker(
                            options: EmbeddingProviderKind.allCases,
                            selection: $providerKind,
                            tokens: tokens,
                            compact: true,
                            label: \.displayName
                        )
                        .onChange(of: providerKind) { newKind in
                            guard !isApplyingLoadedSettings else { return }
                            let trimmedBase = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
                            let matchesDefaultBase = trimmedBase.isEmpty
                                || EmbeddingProviderKind.allCases.compactMap(\.defaultBaseURL).contains(trimmedBase)
                            if matchesDefaultBase {
                                baseURL = newKind.defaultBaseURL ?? ""
                            }
                            if modelName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                                || EmbeddingProviderKind.allCases.map(\.defaultModelName).contains(modelName) {
                                modelName = newKind.defaultModelName
                            }
                            apiKey = ""
                            pendingClearAPIKey = false
                            let nextRef = loadUseCase.resolvedAPIKeyRef(
                                for: newKind,
                                fallbackRef: loadedAPIKeyRef,
                                storedProviderKind: loadedProviderKind
                            )
                            apiKeyRef = nextRef
                            hasSavedAPIKey = nextRef != nil
                        }
                    }

                    PaperSettingsRowDivider(tokens: tokens, labelWidth: 120)

                    PaperSettingsRow(tokens: tokens, title: "连通性测试", labelWidth: 120) {
                        HStack(spacing: PaperSpacing.sm) {
                            Button {
                                Task { await testConnection() }
                            } label: {
                                if isTesting {
                                    ProgressView().controlSize(.small)
                                } else {
                                    Label("测试连通性", systemImage: "bolt.horizontal.circle")
                                }
                            }
                            .buttonStyle(PaperGlassButtonStyle(.secondary, compact: true))
                            .disabled(isTesting)

                            if let statusMessage {
                                Text(statusMessage)
                                    .font(.caption)
                                    .foregroundStyle(tokens.success)
                            }
                        }
                    }
                }
            }
        }
    }

    private func endpointCard(tokens: ThemeTokens) -> some View {
        PaperCard(tokens: tokens, padding: PaperSpacing.lg) {
            VStack(alignment: .leading, spacing: PaperSpacing.md) {
                Label("接口参数", systemImage: "slider.horizontal.3")
                    .font(.headline)
                    .foregroundStyle(tokens.textPrimary)

                PaperDivider(tokens: tokens, strength: .subtle)

                VStack(spacing: 0) {
                    PaperSettingsRow(tokens: tokens, title: "接口地址", labelWidth: 120) {
                        TextField(providerKind.defaultBaseURL ?? "", text: $baseURL)
                            .textFieldStyle(.plain)
                            .disableAutocorrection(true)
                    }

                    PaperSettingsRowDivider(tokens: tokens, labelWidth: 120)

                    PaperSettingsRow(tokens: tokens, title: "模型名称", labelWidth: 120) {
                        TextField(providerKind.defaultModelName, text: $modelName)
                            .textFieldStyle(.plain)
                            .disableAutocorrection(true)
                    }

                    PaperSettingsRowDivider(tokens: tokens, labelWidth: 120)

                    PaperSettingsRow(tokens: tokens, title: "API 密钥", labelWidth: 120) {
                        HStack(spacing: PaperSpacing.sm) {
                            PaperAPIKeyField(
                                tokens: tokens,
                                placeholder: (hasSavedAPIKey && !pendingClearAPIKey) ? "留空保持不变" : "本地可留空",
                                text: $apiKey
                            )
                            .onChange(of: apiKey) { newValue in
                                if !newValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                                    pendingClearAPIKey = false
                                }
                            }

                            if hasSavedAPIKey && !pendingClearAPIKey {
                                Button("清除密钥") {
                                    apiKey = ""
                                    apiKeyRef = nil
                                    hasSavedAPIKey = false
                                    pendingClearAPIKey = true
                                }
                                .buttonStyle(PaperGlassButtonStyle(.secondary, compact: true))
                            }
                        }
                    }

                    PaperSettingsRowDivider(tokens: tokens, labelWidth: 120)

                    PaperSettingsRow(tokens: tokens, title: "向量维度", labelWidth: 120) {
                        TextField("可选，如 1536", text: $dimensionsText)
                            .textFieldStyle(.plain)
                    }
                }
            }
        }
    }

    private func makeCurrentSettings() throws -> EmbeddingSettings {
        let trimmedDims = dimensionsText.trimmingCharacters(in: .whitespacesAndNewlines)
        let parsedDimensions: Int?
        if trimmedDims.isEmpty {
            parsedDimensions = nil
        } else if let value = Int(trimmedDims), value > 0 {
            parsedDimensions = value
        } else {
            throw AppError.validation("向量维度必须是正整数。")
        }

        return EmbeddingSettings(
            id: "default",
            providerKind: providerKind,
            baseURL: baseURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : baseURL,
            modelName: modelName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? providerKind.defaultModelName : modelName,
            apiKeyRef: pendingClearAPIKey ? nil : apiKeyRef,
            dimensions: parsedDimensions,
            updatedAt: Date()
        )
    }

    private func load() async {
        do {
            let loaded = try await loadUseCase.execute()
            isApplyingLoadedSettings = true
            providerKind = loaded.settings.providerKind
            loadedProviderKind = loaded.settings.providerKind
            loadedAPIKeyRef = loaded.settings.apiKeyRef
            pendingClearAPIKey = false
            baseURL = loaded.settings.baseURL ?? (loaded.settings.providerKind.defaultBaseURL ?? "")
            modelName = loaded.settings.modelName
            apiKeyRef = loaded.settings.apiKeyRef
            dimensionsText = loaded.settings.dimensions.map(String.init) ?? ""
            hasSavedAPIKey = loaded.hasSavedAPIKey
            DispatchQueue.main.async {
                isApplyingLoadedSettings = false
            }
        } catch {
            isApplyingLoadedSettings = false
            errorMessage = error.localizedDescription
        }
    }

    private func save() async {
        errorMessage = nil
        statusMessage = nil
        do {
            let settings = try makeCurrentSettings()
            let saved = try await saveUseCase.execute(settings: settings, apiKey: apiKey, clearAPIKey: pendingClearAPIKey)
            apiKey = ""
            pendingClearAPIKey = false
            loadedProviderKind = saved.providerKind
            loadedAPIKeyRef = saved.apiKeyRef
            apiKeyRef = saved.apiKeyRef
            hasSavedAPIKey = loadUseCase.apiKeyExists(
                for: saved.providerKind,
                fallbackRef: saved.apiKeyRef,
                storedProviderKind: saved.providerKind
            )
            statusMessage = "已保存向量配置（\(saved.providerKind.displayName)）"
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func testConnection() async {
        isTesting = true
        errorMessage = nil
        statusMessage = nil
        defer { isTesting = false }
        do {
            let settings = try makeCurrentSettings()
            let dim = try await testUseCase.execute(settings: settings, apiKey: apiKey)
            statusMessage = "向量接口连接成功，返回维度：\(dim)"
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
