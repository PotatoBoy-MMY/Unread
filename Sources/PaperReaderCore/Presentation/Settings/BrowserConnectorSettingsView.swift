//
//  BrowserConnectorSettingsView.swift
//  PaperReaderCore
//
//  作用：展示本地浏览器抓取 HTTP 服务运行状态，提供端口重绑重启、/health 连通性检测及扩展目录一键定位。
//  运行：由 SettingsView 导航进入，读取并控制 AppContainer 持有的 LocalBrowserConnectorHTTPServer。
//  输入：用户输入的本地端口号（1024-65535）及操作动作。
//  输出：渲染实时端点状态、启动错误信息与测试结果反馈。
//  注意事项：端口变更后自动持久化至 UserDefaults 并热重启 NWListener；Chrome 插件加载目录可从工作区或应用资源自动解析。
//

import AppKit
import SwiftUI

struct BrowserConnectorSettingsView: View {
    private let container: AppContainer
    private let onBack: () -> Void
    @EnvironmentObject private var themeManager: ThemeManager
    @Environment(\.colorScheme) private var colorScheme
    @State private var portInput = ""
    @State private var isRestartingPort = false
    @State private var isTestingHealth = false
    @State private var healthRequest = UUID()
    @State private var extensionDirectoryURL: URL?
    @State private var healthResultMessage: String?
    @State private var healthResultSucceeded = false
    @State private var bannerErrorMessage: String?
    @State private var statusFeedbackMessage: String?
    @State private var refreshNonce = 0

    init(container: AppContainer, onBack: @escaping () -> Void) {
        self.container = container
        self.onBack = onBack
    }

    var body: some View {
        let tokens = themeManager.tokens(for: colorScheme)
        let _ = refreshNonce
        let server = container.browserConnectorServer
        let endpoint = server?.endpointURL.absoluteString ?? "http://127.0.0.1:\(LocalBrowserConnectorHTTPServer.defaultPort)"
        let serviceStatus = server?.statusDescription ?? "未启动"
        let effectiveError = bannerErrorMessage ?? server?.lastErrorMessage

        return VStack(alignment: .leading, spacing: 0) {
            SettingsSubpageHeader(title: "浏览器抓取", tokens: tokens, onBack: onBack)

            PaperScrollView {
                PaperContentColumn(maxWidth: 880) {
                    VStack(alignment: .leading, spacing: PaperSpacing.md) {
                        if let effectiveError, !effectiveError.isEmpty {
                            PaperCard(tokens: tokens, padding: PaperSpacing.md) {
                                HStack(spacing: PaperSpacing.sm) {
                                    Image(systemName: "exclamationmark.triangle.fill")
                                        .foregroundStyle(tokens.danger)
                                    Text("浏览器连接器异常：\(effectiveError)")
                                        .font(.caption)
                                        .foregroundStyle(tokens.danger)
                                    Spacer()
                                    Button("重试启动") {
                                        restartWithCurrentPort()
                                    }
                                    .buttonStyle(PaperGlassButtonStyle(.secondary, compact: true))
                                }
                            }
                        }

                        localServiceCard(
                            tokens: tokens,
                            endpoint: endpoint,
                            serviceStatus: serviceStatus,
                            server: server
                        )

                        extensionDirectoryCard(tokens: tokens)
                    }
                    .padding(PaperSpacing.xl)
                }
            }
        }
        .background(tokens.backgroundPrimary)
        .onAppear {
            extensionDirectoryURL = LocalFileStorageService.browserConnectorExtensionURL()
            if portInput.isEmpty {
                let port = container.browserConnectorServer?.port ?? LocalBrowserConnectorHTTPServer.loadSavedPort()
                portInput = String(port)
            }
            bannerErrorMessage = container.browserConnectorServer?.lastErrorMessage
        }
        .onChange(of: portInput) { _ in invalidateHealthCheck() }
        .onDisappear { invalidateHealthCheck() }
        .onReceive(NotificationCenter.default.publisher(for: .paperReaderBrowserConnectorDidChange)) { _ in
            refreshNonce &+= 1
            invalidateHealthCheck()
            if !isRestartingPort {
                bannerErrorMessage = container.browserConnectorServer?.lastErrorMessage
                if let activePort = container.browserConnectorServer?.port {
                    portInput = String(activePort)
                }
            }
        }
    }

    private func localServiceCard(
        tokens: ThemeTokens,
        endpoint: String,
        serviceStatus: String,
        server: LocalBrowserConnectorHTTPServer?
    ) -> some View {
        PaperCard(tokens: tokens, padding: PaperSpacing.lg) {
            VStack(alignment: .leading, spacing: PaperSpacing.md) {
                HStack(spacing: PaperSpacing.sm) {
                    Label("本地服务", systemImage: "network")
                        .font(.headline)
                        .foregroundStyle(tokens.textPrimary)

                    Spacer()

                    SettingsPillBadge(
                        text: serviceStatus,
                        tokens: tokens,
                        tint: (server?.isRunning == true)
                            ? tokens.success
                            : (server?.lastErrorMessage != nil ? tokens.danger : nil)
                    )
                }

                PaperDivider(tokens: tokens, strength: .subtle)

                VStack(spacing: 0) {
                    PaperSettingsRow(tokens: tokens, title: "服务地址", labelWidth: 108) {
                        Text(endpoint)
                            .font(.system(.body, design: .monospaced))
                            .foregroundStyle(tokens.textSecondary)
                            .textSelection(.enabled)
                    }

                    PaperSettingsRowDivider(tokens: tokens, labelWidth: 108)

                    PaperSettingsRow(tokens: tokens, title: "监听端口", labelWidth: 108) {
                        HStack(spacing: PaperSpacing.sm) {
                            Text("127.0.0.1 :")
                                .font(.system(.body, design: .monospaced))
                                .foregroundStyle(tokens.textSecondary)
                            TextField("23192", text: $portInput)
                                .textFieldStyle(.roundedBorder)
                                .frame(minWidth: 74, idealWidth: 90, maxWidth: 110)
                                .disabled(isRestartingPort)

                            Button("保存并重启") {
                                restartWithCurrentPort()
                            }
                            .buttonStyle(PaperGlassButtonStyle(.primary, compact: true))
                            .fixedSize()
                            .disabled(server == nil || isRestartingPort)

                            Button {
                                Task { await testHealthEndpoint() }
                            } label: {
                                if isTestingHealth {
                                    ProgressView().controlSize(.small)
                                } else {
                                    Label("测试连通性", systemImage: "bolt.horizontal.circle")
                                }
                            }
                            .buttonStyle(PaperGlassButtonStyle(.secondary, compact: true))
                            .fixedSize()
                            .disabled(server == nil || isTestingHealth || isRestartingPort)
                        }
                    }
                }

                if let statusFeedbackMessage {
                    Text(statusFeedbackMessage)
                        .font(.caption)
                        .foregroundStyle(tokens.success)
                }

                if let healthResultMessage {
                    Text(healthResultMessage)
                        .font(.caption)
                        .foregroundStyle(healthResultSucceeded ? tokens.success : tokens.danger)
                }
            }
        }
    }

    private func extensionDirectoryCard(tokens: ThemeTokens) -> some View {
        PaperCard(tokens: tokens, padding: PaperSpacing.lg) {
            VStack(alignment: .leading, spacing: PaperSpacing.md) {
                HStack(spacing: PaperSpacing.sm) {
                    Label("Chrome 扩展", systemImage: "puzzlepiece.extension")
                        .font(.headline)
                        .foregroundStyle(tokens.textPrimary)

                    Spacer()

                    Button {
                        revealExtensionDirectory()
                    } label: {
                        Label("在 Finder 中显示扩展目录", systemImage: "folder")
                    }
                    .buttonStyle(PaperGlassButtonStyle(.secondary, compact: true))
                }

                PaperDivider(tokens: tokens, strength: .subtle)

                Text(extensionDirectoryURL?.path ?? "ChromeExtension/PaperReaderConnector")
                    .font(.system(.caption, design: .monospaced))
                    .foregroundStyle(tokens.textSecondary)
                    .textSelection(.enabled)
            }
        }
    }

    private func restartWithCurrentPort() {
        Task {
            await restartPortAsync()
        }
    }

    private func restartPortAsync() async {
        guard let server = container.browserConnectorServer else {
            bannerErrorMessage = "浏览器连接器实例尚未初始化。"
            return
        }
        guard !isRestartingPort else { return }
        invalidateHealthCheck()
        statusFeedbackMessage = nil
        bannerErrorMessage = nil
        let trimmed = portInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let parsed = Int(trimmed) else {
            bannerErrorMessage = "端口号必须是整数（1024-65535）。"
            return
        }
        isRestartingPort = true
        defer { isRestartingPort = false }
        do {
            let validPort = try LocalBrowserConnectorHTTPServer.validatePort(parsed)
            try await server.restartAndVerify(port: validPort)
            portInput = String(validPort)
            statusFeedbackMessage = "已在 127.0.0.1:\(validPort) 重启"
            refreshNonce &+= 1
        } catch {
            portInput = String(server.port)
            bannerErrorMessage = error.localizedDescription
            refreshNonce &+= 1
        }
    }

    private func invalidateHealthCheck() {
        healthRequest = UUID()
        isTestingHealth = false
        healthResultMessage = nil
    }

    private func testHealthEndpoint() async {
        guard let server = container.browserConnectorServer, !isTestingHealth, !isRestartingPort else { return }
        invalidateHealthCheck()
        let request = healthRequest
        let port = server.port
        isTestingHealth = true
        defer { if request == healthRequest { isTestingHealth = false } }
        do {
            let health = try await server.checkHealth()
            guard !Task.isCancelled, request == healthRequest, health.port == port, server.port == port else { return }
            healthResultSucceeded = true
            healthResultMessage = "连接正常 · 端口 \(health.port) · 耗时 \(health.latencyMs) ms"
            bannerErrorMessage = nil
        } catch {
            guard !Task.isCancelled, request == healthRequest, server.port == port else { return }
            healthResultSucceeded = false
            healthResultMessage = "连通性检测失败：\(error.localizedDescription)"
            bannerErrorMessage = server.lastErrorMessage
        }
    }

    private func revealExtensionDirectory() {
        if let directoryURL = LocalFileStorageService.browserConnectorExtensionURL() {
            extensionDirectoryURL = directoryURL
            NSWorkspace.shared.activateFileViewerSelecting([directoryURL])
            bannerErrorMessage = nil
        } else {
            bannerErrorMessage = "未能自动定位 ChromeExtension/PaperReaderConnector 目录，请从源码根目录加载未打包扩展。"
        }
    }
}
