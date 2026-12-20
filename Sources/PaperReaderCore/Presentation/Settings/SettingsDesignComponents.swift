//
//  SettingsDesignComponents.swift
//  PaperReaderCore
//
//  作用：提供设置子页面共享的顶部导航栏、胶囊分段选择器与状态胶囊徽章组件。
//  运行：由 Presentation/Settings 下各设置页复用，保持统一视觉层级与交互反馈。
//  输入：页面标题、ThemeTokens、可选项列表及绑定状态。
//  输出：风格一致的页头、胶囊选择器与紧凑状态徽章视图。
//  注意事项：严格遵循 macOS 13+ 兼容 API 与极简 UI 文案规范，不添加冗余说明小文字。
//

import SwiftUI

struct SettingsSubpageHeader<Trailing: View>: View {
    private let title: String
    private let tokens: ThemeTokens
    private let onBack: (() -> Void)?
    private let trailing: Trailing

    init(
        title: String,
        tokens: ThemeTokens,
        onBack: (() -> Void)? = nil,
        @ViewBuilder trailing: () -> Trailing
    ) {
        self.title = title
        self.tokens = tokens
        self.onBack = onBack
        self.trailing = trailing()
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(alignment: .center, spacing: PaperSpacing.md) {
                if let onBack {
                    Button(action: onBack) {
                        Label("返回", systemImage: "chevron.left")
                    }
                    .buttonStyle(PaperGlassButtonStyle(.secondary, compact: true))
                    .fixedSize()
                }

                Text(title)
                    .font(.title2.weight(.semibold))
                    .foregroundStyle(tokens.textPrimary)
                    .fixedSize()

                Spacer()

                trailing
            }
            .padding(PaperSpacing.xl)
            .background(tokens.backgroundPrimary)

            PaperDivider(tokens: tokens, strength: .standard)
        }
    }
}

extension SettingsSubpageHeader where Trailing == EmptyView {
    init(
        title: String,
        tokens: ThemeTokens,
        onBack: (() -> Void)? = nil
    ) {
        self.init(title: title, tokens: tokens, onBack: onBack) {
            EmptyView()
        }
    }
}

struct SettingsCapsulePicker<Option: Hashable>: View {
    private let options: [Option]
    @Binding private var selection: Option
    private let tokens: ThemeTokens
    private let compact: Bool
    private let label: (Option) -> String
    private let systemImage: ((Option) -> String?)?

    @State private var hoveredOption: Option?
    @Namespace private var selectionNamespace

    init(
        options: [Option],
        selection: Binding<Option>,
        tokens: ThemeTokens,
        compact: Bool = false,
        label: @escaping (Option) -> String,
        systemImage: ((Option) -> String?)? = nil
    ) {
        self.options = options
        self._selection = selection
        self.tokens = tokens
        self.compact = compact
        self.label = label
        self.systemImage = systemImage
    }

    var body: some View {
        HStack(spacing: 2) {
            ForEach(options, id: \.self) { option in
                let isSelected = selection == option
                let isHovered = hoveredOption == option
                let title = label(option)

                Button {
                    selection = option
                } label: {
                    HStack(spacing: 5) {
                        if let imageName = systemImage?(option) {
                            Image(systemName: imageName)
                                .font(.caption.weight(.semibold))
                        }
                        Text(title)
                            .font((compact ? Font.caption : Font.subheadline).weight(isSelected ? .semibold : .medium))
                    }
                    .foregroundStyle(isSelected ? tokens.accentForeground : (isHovered ? tokens.textPrimary : tokens.textSecondary))
                    .padding(.horizontal, compact ? 10 : 12)
                    .padding(.vertical, compact ? 5 : 6)
                    .background {
                        if isSelected {
                            Capsule(style: .continuous)
                                .fill(tokens.accent)
                                .matchedGeometryEffect(id: "capsuleSelection", in: selectionNamespace)
                                .shadow(color: tokens.shadow.opacity(0.35), radius: 3, x: 0, y: 1)
                        } else if isHovered {
                            Capsule(style: .continuous)
                                .fill(tokens.accentSoft.opacity(0.28))
                        }
                    }
                    .contentShape(Capsule(style: .continuous))
                }
                .buttonStyle(.plain)
                .onHover { hovering in
                    hoveredOption = hovering ? option : (hoveredOption == option ? nil : hoveredOption)
                }
                .accessibilityLabel(title)
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
        .padding(3)
        .background(tokens.backgroundSecondary, in: Capsule(style: .continuous))
        .overlay {
            Capsule(style: .continuous)
                .strokeBorder(tokens.borderSubtle, lineWidth: 1)
        }
        .paperAnimation(PaperMotion.quick, value: selection)
    }
}

struct SettingsPillBadge: View {
    private let text: String
    private let tokens: ThemeTokens
    private let tint: Color?
    private let monospacedDigits: Bool

    init(
        text: String,
        tokens: ThemeTokens,
        tint: Color? = nil,
        monospacedDigits: Bool = false
    ) {
        self.text = text
        self.tokens = tokens
        self.tint = tint
        self.monospacedDigits = monospacedDigits
    }

    var body: some View {
        Text(text)
            .font(monospacedDigits ? .caption.monospacedDigit() : .caption.weight(.medium))
            .foregroundStyle(tint ?? tokens.textSecondary)
            .lineLimit(1)
            .truncationMode(.middle)
            .help(text)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(
                (tint ?? tokens.backgroundSecondary).opacity(tint == nil ? 0.85 : 0.14),
                in: Capsule(style: .continuous)
            )
            .overlay {
                Capsule(style: .continuous)
                    .strokeBorder((tint ?? tokens.borderSubtle).opacity(tint == nil ? 0.7 : 0.28), lineWidth: 1)
            }
    }
}
