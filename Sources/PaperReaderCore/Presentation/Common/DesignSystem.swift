//
//  DesignSystem.swift
//  PaperReaderCore
//
//  作用：Presentation 层共享的设计系统。集中定义圆角/间距/动效常量，以及卡片、空状态、区块标题、
//        图标按钮、下拉菜单按钮、分隔线、危险操作确认等公共组件，替代各页面重复实现与散落的魔法数字。
//  运行：仅被 SwiftUI 视图引用，不依赖 Application / Domain / Infrastructure。
//  输入：各组件通过 `tokens: ThemeTokens` 显式接收主题，与既有视图风格保持一致。
//  输出：统一外观的 SwiftUI 视图组件。
//  注意事项：新增页面级样式时优先复用本文件组件，不要再在页面内直接写 border.opacity(...) 魔法数字。
//

import SwiftUI

// MARK: - 尺寸常量

/// 圆角档位。全项目只允许使用这三档。
public enum PaperRadius {
    /// 小圆角：内部小块、徽章、代码块
    public static let sm: CGFloat = 6
    /// 默认圆角：卡片、输入框、按钮
    public static let md: CGFloat = 8
    /// 大圆角：大面板、搜索框、浮层
    public static let lg: CGFloat = 12
}

/// 间距档位。优先使用语义名而不是裸数字。
public enum PaperSpacing {
    public static let xs: CGFloat = 4
    public static let sm: CGFloat = 8
    public static let md: CGFloat = 12
    public static let lg: CGFloat = 16
    public static let xl: CGFloat = 20
}

/// 动效时长。统一在这里定义，避免各页面各写一套。
public enum PaperMotion {
    /// 按压 / hover 反馈
    public static let quick: Animation = .easeOut(duration: 0.14)
    /// 常规过渡（展开、切换）
    public static let standard: Animation = .easeOut(duration: 0.20)
    /// 滚动跟随
    public static let scroll: Animation = .easeOut(duration: 0.18)
}

// MARK: - 减少动态效果适配

private struct PaperAnimationModifier<Value: Equatable>: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let animation: Animation
    let value: Value

    func body(content: Content) -> some View {
        content.animation(reduceMotion ? nil : animation, value: value)
    }
}

public extension View {
    /// 带「减少动态效果」适配的动画。系统开启该辅助功能时会自动退化为无动画。
    func paperAnimation<Value: Equatable>(_ animation: Animation, value: Value) -> some View {
        modifier(PaperAnimationModifier(animation: animation, value: value))
    }
}

// MARK: - 卡片表面

/// 统一的卡片表面：backgroundElevated 填充 + 描边 + 圆角。
public struct PaperCard<Content: View>: View {
    private let tokens: ThemeTokens
    private let padding: CGFloat
    private let cornerRadius: CGFloat
    private let fillOpacity: Double
    private let strength: PaperBorderStrength
    private let content: Content

    public init(
        tokens: ThemeTokens,
        padding: CGFloat = PaperSpacing.md,
        cornerRadius: CGFloat = PaperRadius.md,
        fillOpacity: Double = 0.68,
        borderStrength: PaperBorderStrength = .standard,
        @ViewBuilder content: () -> Content
    ) {
        self.tokens = tokens
        self.padding = padding
        self.cornerRadius = cornerRadius
        self.fillOpacity = fillOpacity
        self.strength = borderStrength
        self.content = content()
    }

    public var body: some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)

        return content
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(tokens.backgroundElevated.opacity(fillOpacity), in: shape)
            .overlay {
                LiquidGlassRimStroke(shape: shape, base: tokens.border(strength))
            }
    }
}

// MARK: - 分隔线

/// 统一的分隔线。
public struct PaperDivider: View {
    private let tokens: ThemeTokens
    private let strength: PaperBorderStrength
    private let isVertical: Bool

    public init(tokens: ThemeTokens, strength: PaperBorderStrength = .subtle, isVertical: Bool = false) {
        self.tokens = tokens
        self.strength = strength
        self.isVertical = isVertical
    }

    public var body: some View {
        Rectangle()
            .fill(tokens.border(strength))
            .frame(width: isVertical ? 1 : nil, height: isVertical ? nil : 1)
    }
}

// MARK: - 空状态

/// 统一的空状态：图标圆环 + 标题 + 可选说明 + 可选主操作。
///
/// `expandsVertically` 默认为 `true`，用于整页空状态（在可用空间内垂直居中）。
/// 当空状态嵌在卡片或区块里时，必须传 `false`，否则 `maxHeight: .infinity` 会把卡片撑开。
public struct PaperEmptyState<Action: View>: View {
    private let tokens: ThemeTokens
    private let systemImage: String
    private let title: String
    private let message: String?
    private let expandsVertically: Bool
    private let action: Action
    @Environment(\.colorScheme) private var colorScheme

    public init(
        tokens: ThemeTokens,
        systemImage: String,
        title: String,
        message: String? = nil,
        expandsVertically: Bool = true,
        @ViewBuilder action: () -> Action
    ) {
        self.tokens = tokens
        self.systemImage = systemImage
        self.title = title
        self.message = message
        self.expandsVertically = expandsVertically
        self.action = action()
    }

    public var body: some View {
        VStack(spacing: 12) {
            Image(systemName: systemImage)
                .font(.system(size: 34, weight: .regular))
                .foregroundStyle(tokens.textSecondary)
                .frame(width: 72, height: 72)
                .background(tokens.accentSoft.opacity(colorScheme == .dark ? 0.36 : 0.42), in: Circle())
                .overlay {
                    LiquidGlassRimStroke(shape: Circle(), base: tokens.borderDefault)
                }

            Text(title)
                .font(.headline)
                .foregroundStyle(tokens.textPrimary)

            if let message, !message.isEmpty {
                Text(message)
                    .font(.callout)
                    .foregroundStyle(tokens.textSecondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }

            action
        }
        .frame(maxWidth: .infinity, maxHeight: expandsVertically ? .infinity : nil)
        .padding(PaperSpacing.xl)
    }
}

public extension PaperEmptyState where Action == EmptyView {
    init(
        tokens: ThemeTokens,
        systemImage: String,
        title: String,
        message: String? = nil,
        expandsVertically: Bool = true
    ) {
        self.init(
            tokens: tokens,
            systemImage: systemImage,
            title: title,
            message: message,
            expandsVertically: expandsVertically
        ) {
            EmptyView()
        }
    }
}

// MARK: - 区块标题

/// 统一的区块标题：可选图标 + 标题 + 可选计数 + 右侧内容。
public struct PaperSectionHeader<Trailing: View>: View {
    private let tokens: ThemeTokens
    private let title: String
    private let countText: String?
    private let systemImage: String?
    private let trailing: Trailing

    public init(
        tokens: ThemeTokens,
        title: String,
        countText: String? = nil,
        systemImage: String? = nil,
        @ViewBuilder trailing: () -> Trailing
    ) {
        self.tokens = tokens
        self.title = title
        self.countText = countText
        self.systemImage = systemImage
        self.trailing = trailing()
    }

    public var body: some View {
        HStack(spacing: PaperSpacing.sm) {
            if let systemImage {
                Image(systemName: systemImage)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(tokens.textSecondary)
            }

            Text(title)
                .font(.headline)
                .foregroundStyle(tokens.textPrimary)

            if let countText {
                Text(countText)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(tokens.textSecondary)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(tokens.backgroundSecondary.opacity(0.72), in: Capsule(style: .continuous))
            }

            Spacer(minLength: PaperSpacing.sm)

            trailing
        }
    }
}

public extension PaperSectionHeader where Trailing == EmptyView {
    init(tokens: ThemeTokens, title: String, countText: String? = nil, systemImage: String? = nil) {
        self.init(tokens: tokens, title: title, countText: countText, systemImage: systemImage) {
            EmptyView()
        }
    }
}

// MARK: - 图标按钮

/// 统一的纯图标按钮：自动补 accessibilityLabel 与 tooltip，避免出现「只有图标、无障碍读不出来」的按钮。
public struct PaperIconButton: View {
    private let tokens: ThemeTokens
    private let systemImage: String
    private let label: String
    private let prominence: PaperButtonProminence
    private let isDestructive: Bool
    private let isEnabled: Bool
    private let action: () -> Void

    public init(
        tokens: ThemeTokens,
        systemImage: String,
        label: String,
        prominence: PaperButtonProminence = .ghost,
        isDestructive: Bool = false,
        isEnabled: Bool = true,
        action: @escaping () -> Void
    ) {
        self.tokens = tokens
        self.systemImage = systemImage
        self.label = label
        self.prominence = prominence
        self.isDestructive = isDestructive
        self.isEnabled = isEnabled
        self.action = action
    }

    public var body: some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(foreground)
        }
        .buttonStyle(PaperGlassButtonStyle(prominence, compact: true))
        .disabled(!isEnabled)
        .help(label)
        .accessibilityLabel(label)
    }

    private var foreground: Color {
        if isDestructive { return tokens.danger }
        switch prominence {
        case .primary: return tokens.accentForeground
        case .destructive: return tokens.dangerForeground
        case .secondary, .ghost: return tokens.textSecondary
        }
    }
}

// MARK: - 下拉菜单按钮

/// 下拉菜单按钮的尺寸档位，对齐 `PaperGlassButtonStyle` 并提供小号筛选栏尺寸。
public enum PaperMenuButtonSize: Sendable {
    case regular
    case compact
    case small

    func labelFont(prominence: PaperButtonProminence) -> Font {
        let weight: Font.Weight = (prominence == .primary || prominence == .destructive) ? .semibold : .medium
        switch self {
        case .regular, .compact:
            return .body.weight(weight)
        case .small:
            return .caption.weight(weight)
        }
    }

    var horizontalPadding: CGFloat {
        switch self {
        case .regular: return 15
        case .compact: return 11
        case .small: return 10
        }
    }

    var verticalPadding: CGFloat {
        switch self {
        case .regular: return 8
        case .compact: return 6
        case .small: return 4
        }
    }

    var minHeight: CGFloat {
        switch self {
        case .regular: return 36
        case .compact: return 30
        case .small: return 26
        }
    }

    var iconFontSize: CGFloat {
        switch self {
        case .regular, .compact: return 13
        case .small: return 11
        }
    }

    var chevronFontSize: CGFloat {
        switch self {
        case .regular, .compact: return 10
        case .small: return 9
        }
    }

    var spacing: CGFloat {
        switch self {
        case .regular, .compact: return 6
        case .small: return 5
        }
    }

    var primaryShadowRadius: CGFloat {
        switch self {
        case .regular, .compact: return 6
        case .small: return 4
        }
    }
}

/// 统一的胶囊按钮式下拉菜单：宽度紧贴内容，点击后展开原生列表，避免 `.borderlessButton` 横向拉长。
public struct PaperMenuButton<Content: View>: View {
    private let tokens: ThemeTokens
    private let title: String
    private let systemImage: String?
    private let prominence: PaperButtonProminence
    private let size: PaperMenuButtonSize
    private let maxLabelWidth: CGFloat?
    private let content: Content

    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @State private var isHovering = false

    public init(
        tokens: ThemeTokens,
        title: String,
        systemImage: String? = nil,
        prominence: PaperButtonProminence = .secondary,
        size: PaperMenuButtonSize = .compact,
        maxLabelWidth: CGFloat? = nil,
        @ViewBuilder content: () -> Content
    ) {
        self.tokens = tokens
        self.title = title
        self.systemImage = systemImage
        self.prominence = prominence
        self.size = size
        self.maxLabelWidth = maxLabelWidth
        self.content = content()
    }

    public var body: some View {
        let shape = Capsule(style: .continuous)

        Menu {
            content
        } label: {
            HStack(spacing: size.spacing) {
                if let systemImage {
                    Image(systemName: systemImage)
                        .font(.system(size: size.iconFontSize, weight: .semibold))
                }
                titleText
                Image(systemName: "chevron.down")
                    .font(.system(size: size.chevronFontSize, weight: .semibold))
                    .opacity((prominence == .primary || prominence == .destructive) ? 0.85 : 0.72)
            }
            .font(size.labelFont(prominence: prominence))
            .foregroundStyle(foreground)
            .padding(.horizontal, size.horizontalPadding)
            .padding(.vertical, size.verticalPadding)
            .frame(minHeight: size.minHeight)
            .background {
                switch prominence {
                case .primary:
                    shape.fill(tokens.accent)
                    shape.fill(tokens.accentForeground.opacity(isHovering ? 0.07 : 0))
                    LiquidGlassRimStroke(shape: shape, base: Color.black.opacity(0.10), highlightOpacity: 0.26)
                case .secondary:
                    if reduceTransparency {
                        shape.fill(tokens.backgroundSecondary)
                    } else {
                        shape.fill(.ultraThinMaterial)
                    }
                    shape.fill(tokens.accentSoft.opacity(isHovering ? 0.48 : 0.32))
                    LiquidGlassRimStroke(shape: shape, base: tokens.borderDefault)
                case .ghost:
                    shape.fill(tokens.accentSoft.opacity(isHovering ? 0.26 : 0))
                case .destructive:
                    shape.fill(tokens.dangerFill)
                    shape.fill(tokens.dangerForeground.opacity(isHovering ? 0.08 : 0))
                    LiquidGlassRimStroke(shape: shape, base: Color.black.opacity(0.14), highlightOpacity: 0.24)
                }
            }
            .contentShape(shape)
            .shadow(
                color: prominence == .ghost || !isEnabled ? .clear : tokens.shadow.opacity(0.5),
                radius: (prominence == .primary || prominence == .destructive) ? size.primaryShadowRadius : 4,
                x: 0,
                y: 2
            )
            .opacity(isEnabled ? 1 : 0.48)
            .onHover { isHovering = $0 && isEnabled }
            .paperAnimation(PaperMotion.quick, value: isHovering)
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
    }

    @ViewBuilder
    private var titleText: some View {
        let text = Text(title)
            .lineLimit(1)
            .truncationMode(.tail)
        if let maxLabelWidth {
            text.frame(maxWidth: maxLabelWidth, alignment: .leading)
        } else {
            text
        }
    }

    private var foreground: Color {
        switch prominence {
        case .primary:
            return tokens.accentForeground
        case .secondary:
            return tokens.textPrimary
        case .ghost:
            return tokens.textSecondary
        case .destructive:
            return tokens.dangerForeground
        }
    }
}

// MARK: - 危险操作确认

private struct DestructiveConfirmModifier: ViewModifier {
    let title: String
    let message: String
    let systemImage: String?
    @Binding var isPresented: Bool
    let confirmTitle: String
    let cancelTitle: String
    let onConfirm: () -> Void

    func body(content: Content) -> some View {
        content.paperDialog(
            title,
            message: message,
            tone: .destructive,
            systemImage: systemImage,
            isPresented: $isPresented,
            actions: [
                PaperDialogAction(id: "cancel", title: cancelTitle, role: .cancel) {},
                PaperDialogAction(id: "confirm", title: confirmTitle, role: .destructive, action: onConfirm)
            ]
        )
    }
}

public extension View {
    /// 统一的危险操作二次确认（基于统一单色液态玻璃弹窗 `PaperDialog`，替代系统原生 alert / confirmationDialog）。
    func destructiveConfirm(
        _ title: String,
        message: String,
        systemImage: String? = nil,
        isPresented: Binding<Bool>,
        confirmTitle: String = "删除",
        cancelTitle: String = "取消",
        onConfirm: @escaping () -> Void
    ) -> some View {
        modifier(DestructiveConfirmModifier(
            title: title,
            message: message,
            systemImage: systemImage,
            isPresented: isPresented,
            confirmTitle: confirmTitle,
            cancelTitle: cancelTitle,
            onConfirm: onConfirm
        ))
    }
}

// MARK: - 设置项行

/// 统一的「标签 + 控件」设置行，供设置页复用。
public struct PaperSettingsRow<Content: View>: View {
    private let tokens: ThemeTokens
    private let title: String
    private let labelWidth: CGFloat
    private let content: Content

    public init(
        tokens: ThemeTokens,
        title: String,
        labelWidth: CGFloat = 120,
        @ViewBuilder content: () -> Content
    ) {
        self.tokens = tokens
        self.title = title
        self.labelWidth = labelWidth
        self.content = content()
    }

    public var body: some View {
        HStack(spacing: 18) {
            Text(title)
                .font(.body.weight(.semibold))
                .foregroundStyle(tokens.textPrimary)
                .frame(width: labelWidth, alignment: .leading)

            content
                .font(.body)
                .foregroundStyle(tokens.textPrimary)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(minHeight: 46)
    }
}

/// 与 `PaperSettingsRow` 配套的缩进分隔线。
public struct PaperSettingsRowDivider: View {
    private let tokens: ThemeTokens
    private let labelWidth: CGFloat

    public init(tokens: ThemeTokens, labelWidth: CGFloat = 120) {
        self.tokens = tokens
        self.labelWidth = labelWidth
    }

    public var body: some View {
        Rectangle()
            .fill(tokens.borderSubtle)
            .frame(height: 1)
            .padding(.leading, labelWidth + 18)
    }
}

// MARK: - 宽度受限的版心

/// 统一的版心：内容居中并限制最大宽度，避免宽窗口下内容全部挤在左侧。
public struct PaperContentColumn<Content: View>: View {
    private let maxWidth: CGFloat
    private let content: Content

    public init(maxWidth: CGFloat = 880, @ViewBuilder content: () -> Content) {
        self.maxWidth = maxWidth
        self.content = content()
    }

    public var body: some View {
        HStack(spacing: 0) {
            Spacer(minLength: 0)
            content
                .frame(maxWidth: maxWidth, alignment: .leading)
            Spacer(minLength: 0)
        }
    }
}
