//
//  SettingsView.swift
//  PaperReaderCore
//
//  作用：提供外观设置和「阅读背景与护眼」「本地 API 与模型」「嵌入模型与 RAG」「翻译」「工具箱」「浏览器抓取」入口。
//  运行：在应用侧边栏切换至设置页签时由 RootView 展示。
//  输入：AppContainer 应用容器实例。
//  输出：设置分类菜单列表并驱动各设置子页面切换。
//  注意事项：各子设置页面均采用本地直连配置持久化，不存在云端账户入口。
//

import SwiftUI

struct SettingsView: View {
    private let container: AppContainer
    @State private var route: SettingsRoute = .index
    @State private var hoveredRoute: SettingsRoute?
    @EnvironmentObject private var themeManager: ThemeManager
    @Environment(\.colorScheme) private var colorScheme

    init(container: AppContainer) {
        self.container = container
    }

    var body: some View {
        switch route {
        case .index:
            settingsIndex
        case .readerAppearance:
            ReaderAppearanceSettingsView(onBack: { route = .index })
        case .api:
            ModelSettingsView(container: container, onBack: { route = .index })
        case .translation:
            TranslationSettingsView(container: container, onBack: { route = .index })
        case .agent:
            AgentSettingsView(container: container, onBack: { route = .index })
        case .embedding:
            EmbeddingSettingsView(container: container, onBack: { route = .index })
        case .browserConnector:
            BrowserConnectorSettingsView(container: container, onBack: { route = .index })
        }
    }

    private var settingsIndex: some View {
        let tokens = themeManager.tokens(for: colorScheme)
        let activePaperPresetName = themeManager
            .resolvedPaperPalette(for: colorScheme)
            .concretePreset
            .displayName

        return VStack(alignment: .leading, spacing: 0) {
            SettingsSubpageHeader(title: "设置", tokens: tokens)

            PaperScrollView {
                PaperContentColumn(maxWidth: 880) {
                    VStack(spacing: PaperSpacing.md) {
                        appearanceCard(tokens: tokens)

                        settingsDestinationRow(
                            route: .readerAppearance,
                            title: "阅读背景与护眼",
                            systemImage: "eye",
                            badge: activePaperPresetName,
                            tokens: tokens
                        )

                        settingsDestinationRow(
                            route: .api,
                            title: "本地 API 与模型",
                            systemImage: "key",
                            tokens: tokens
                        )

                        settingsDestinationRow(
                            route: .translation,
                            title: "翻译设置",
                            systemImage: "character.book.closed",
                            tokens: tokens
                        )

                        settingsDestinationRow(
                            route: .agent,
                            title: "工具箱",
                            systemImage: "cpu",
                            tokens: tokens
                        )

                        settingsDestinationRow(
                            route: .embedding,
                            title: "检索与向量 (Embedding)",
                            systemImage: "square.stack.3d.up",
                            tokens: tokens
                        )

                        settingsDestinationRow(
                            route: .browserConnector,
                            title: "浏览器抓取",
                            systemImage: "link.badge.plus",
                            tokens: tokens
                        )
                    }
                    .padding(PaperSpacing.xl)
                }
            }
        }
        .background(tokens.backgroundPrimary)
    }

    private func appearanceCard(tokens: ThemeTokens) -> some View {
        PaperCard(tokens: tokens, padding: PaperSpacing.lg) {
            HStack(spacing: 14) {
                Image(systemName: themeManager.appearanceMode.systemImage)
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(tokens.textSecondary)
                    .frame(width: 34, height: 34)
                    .accessibilityHidden(true)

                Text("外观模式")
                    .font(.headline)
                    .foregroundStyle(tokens.textPrimary)

                Spacer()

                SettingsCapsulePicker(
                    options: AppAppearanceMode.allCases,
                    selection: $themeManager.appearanceMode,
                    tokens: tokens,
                    label: \.displayName,
                    systemImage: \.systemImage
                )
            }
        }
        .accessibilityElement(children: .contain)
    }

    private func settingsDestinationRow(
        route targetRoute: SettingsRoute,
        title: String,
        systemImage: String,
        badge: String? = nil,
        tokens: ThemeTokens
    ) -> some View {
        let isHovered = hoveredRoute == targetRoute

        return Button {
            route = targetRoute
        } label: {
            PaperCard(
                tokens: tokens,
                padding: PaperSpacing.lg,
                fillOpacity: isHovered ? 0.88 : 0.68,
                borderStrength: isHovered ? .strong : .standard
            ) {
                HStack(spacing: 14) {
                    Image(systemName: systemImage)
                        .font(.title3.weight(.semibold))
                        .foregroundStyle(tokens.textSecondary)
                        .frame(width: 34, height: 34)
                        .accessibilityLabel(title)

                    Text(title)
                        .font(.headline)
                        .foregroundStyle(tokens.textPrimary)

                    Spacer()

                    if let badge {
                        SettingsPillBadge(text: badge, tokens: tokens)
                    }

                    Image(systemName: "chevron.right")
                        .font(.body.weight(.semibold))
                        .foregroundStyle(tokens.textTertiary)
                }
            }
            .contentShape(RoundedRectangle(cornerRadius: PaperRadius.md, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            hoveredRoute = hovering ? targetRoute : (hoveredRoute == targetRoute ? nil : hoveredRoute)
        }
        .paperAnimation(PaperMotion.quick, value: isHovered)
        .accessibilityLabel(title)
    }
}

private enum SettingsRoute: Hashable {
    case index
    case readerAppearance
    case api
    case translation
    case agent
    case embedding
    case browserConnector
}
