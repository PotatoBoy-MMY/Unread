//
//  PaperDialog.swift
//  PaperReaderCore
//
//  作用：提供统一的单色液态玻璃弹窗系统（PaperDialog），覆盖确认、危险操作、错误提示与单行文本输入对话框，并定义共用输入框外观容器（PaperTextFieldSurface）。
//  运行：在 Presentation 层各视图中通过 `.paperDialog`、`.paperErrorAlert`、`.paperTextInputDialog` 或 `DesignSystem.destructiveConfirm` 挂载呈现。
//  输入：弹窗语义基调（PaperDialogTone）、标题、可选正文、按钮动作清单及显示绑定状态。
//  输出：风格一致、自适应正文滚动且适配深浅色外观的 macOS 弹窗视图与纯几何布局策略（PaperDialogLayoutPolicy）。
//  注意事项：
//   - `.sheet(isPresented:)` 统一挂载在 `.background` 内的零尺寸视图上，避免与兄弟/链式 `.sheet` 发生 SwiftUI 弹窗冲突。
//   - 执行按钮回调前不提前重置 `isPresented`，确保依赖可选状态对象的删除或重试回调能安全读取目标数据。
//   - 关闭动效期间缓存最后一次渲染内容快照，避免状态置空导致的退出闪烁。
//

import SwiftUI

// MARK: - 语义模型与策略

public enum PaperDialogTone: Equatable, Sendable {
    case info
    case success
    case warning
    case error
    case destructive
}

public enum PaperDialogActionRole: Equatable, Sendable {
    case primary
    case secondary
    case destructive
    case cancel

    public func buttonProminence(actionCount: Int) -> PaperButtonProminence {
        switch self {
        case .primary:
            return .primary
        case .destructive:
            return .destructive
        case .secondary:
            return .secondary
        case .cancel:
            return actionCount >= 3 ? .ghost : .secondary
        }
    }

    public var isDefaultShortcutCandidate: Bool {
        self == .primary
    }

    public var isCancelShortcutCandidate: Bool {
        self == .cancel
    }
}

public struct PaperDialogAction: Identifiable {
    public let id: String
    public let title: String
    public let role: PaperDialogActionRole
    public let isDisabled: Bool
    public let action: () -> Void

    public init(
        id: String? = nil,
        title: String,
        role: PaperDialogActionRole = .secondary,
        isDisabled: Bool = false,
        action: @escaping () -> Void
    ) {
        self.id = id ?? "\(role)-\(title)"
        self.title = title
        self.role = role
        self.isDisabled = isDisabled
        self.action = action
    }
}

public struct PaperDialogPresentation {
    public let tone: PaperDialogTone
    public let systemImage: String?
    public let title: String
    public let message: String?
    public let isMessageSelectable: Bool
    public let actions: [PaperDialogAction]
    public let onCancelDismiss: (() -> Void)?

    public init(
        tone: PaperDialogTone = .info,
        systemImage: String? = nil,
        title: String,
        message: String? = nil,
        isMessageSelectable: Bool = false,
        actions: [PaperDialogAction],
        onCancelDismiss: (() -> Void)? = nil
    ) {
        self.tone = tone
        self.systemImage = systemImage
        self.title = title
        self.message = message
        self.isMessageSelectable = isMessageSelectable
        self.actions = actions
        self.onCancelDismiss = onCancelDismiss
    }
}

public enum PaperDialogLayoutPolicy {
    public static let standardWidth: CGFloat = 412
    public static let wideActionWidth: CGFloat = 456
    public static let maxScrollableMessageHeight: CGFloat = 180

    public static func preferredWidth(actionCount: Int) -> CGFloat {
        actionCount >= 3 ? wideActionWidth : standardWidth
    }

    public static func resolvedSystemImage(
        tone: PaperDialogTone,
        title: String,
        primaryActionTitle: String?,
        explicitImage: String?
    ) -> String {
        if let explicitImage {
            let trimmed = explicitImage.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                return trimmed
            }
        }
        switch tone {
        case .destructive:
            if title.contains("删除") || (primaryActionTitle?.contains("删除") == true) {
                return "trash"
            }
            return "exclamationmark.triangle"
        case .error, .warning:
            return "exclamationmark.triangle"
        case .success:
            return "checkmark.circle"
        case .info:
            return "info.circle"
        }
    }

    public static func orderedActionIndices(roles: [PaperDialogActionRole]) -> (leading: [Int], trailing: [Int]) {
        if roles.count >= 3 {
            let leading = roles.indices.filter { roles[$0] == .cancel }
            let trailing = roles.indices
                .filter { roles[$0] != .cancel }
                .sorted { lhs, rhs in
                    let lhsRank = trailingRank(for: roles[lhs])
                    let rhsRank = trailingRank(for: roles[rhs])
                    if lhsRank != rhsRank {
                        return lhsRank < rhsRank
                    }
                    return lhs < rhs
                }
            return (leading, trailing)
        }

        let trailing = roles.indices.sorted { lhs, rhs in
            let lhsRank = trailingRank(for: roles[lhs])
            let rhsRank = trailingRank(for: roles[rhs])
            if lhsRank != rhsRank {
                return lhsRank < rhsRank
            }
            return lhs < rhs
        }
        return ([], trailing)
    }

    private static func trailingRank(for role: PaperDialogActionRole) -> Int {
        switch role {
        case .cancel: return 0
        case .secondary: return 1
        case .primary, .destructive: return 2
        }
    }

    public static func normalizedTextInput(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}

// MARK: - 共享输入框容器

/// 统一的弹窗/表单单行输入框外观容器：柔和圆角背景与单色液态玻璃描边。
public struct PaperTextFieldSurface<Content: View>: View {
    private let tokens: ThemeTokens
    private let content: Content

    public init(tokens: ThemeTokens, @ViewBuilder content: () -> Content) {
        self.tokens = tokens
        self.content = content()
    }

    public var body: some View {
        let shape = RoundedRectangle(cornerRadius: PaperRadius.md, style: .continuous)

        content
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(tokens.backgroundSecondary.opacity(0.75), in: shape)
            .overlay {
                LiquidGlassRimStroke(shape: shape, base: tokens.borderDefault)
            }
    }
}

// MARK: - 视觉视图

private struct PaperDialogBadge: View {
    let tone: PaperDialogTone
    let systemImage: String
    let tokens: ThemeTokens
    var size: CGFloat = 38

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let isDark = colorScheme == .dark

        Image(systemName: systemImage)
            .font(.system(size: round(size * 0.42), weight: .semibold))
            .foregroundStyle(iconColor)
            .frame(width: size, height: size)
            .background(fillColor(isDark: isDark), in: Circle())
            .overlay {
                LiquidGlassRimStroke(shape: Circle(), base: borderColor)
            }
            .accessibilityHidden(true)
    }

    private var iconColor: Color {
        switch tone {
        case .info: return tokens.textPrimary
        case .success: return tokens.success
        case .warning: return tokens.warning
        case .error, .destructive: return tokens.danger
        }
    }

    private func fillColor(isDark: Bool) -> Color {
        switch tone {
        case .info:
            return tokens.accentSoft.opacity(isDark ? 0.42 : 0.56)
        case .success:
            return tokens.success.opacity(isDark ? 0.16 : 0.12)
        case .warning:
            return tokens.warning.opacity(isDark ? 0.18 : 0.13)
        case .error, .destructive:
            return tokens.danger.opacity(isDark ? 0.18 : 0.11)
        }
    }

    private var borderColor: Color {
        switch tone {
        case .info: return tokens.borderDefault
        case .success: return tokens.success.opacity(0.32)
        case .warning: return tokens.warning.opacity(0.34)
        case .error, .destructive: return tokens.danger.opacity(0.32)
        }
    }
}

private struct PaperDialogCard<ExtraContent: View>: View {
    let presentation: PaperDialogPresentation
    let onTriggerAction: (PaperDialogAction) -> Void
    let onRequestDismiss: () -> Void
    @ViewBuilder let extraContent: () -> ExtraContent

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let tokens = ThemeTokens.forColorScheme(colorScheme)
        let actions = presentation.actions
        let primaryTitle = actions.last(where: { $0.role == .primary || $0.role == .destructive })?.title
        let resolvedIcon = PaperDialogLayoutPolicy.resolvedSystemImage(
            tone: presentation.tone,
            title: presentation.title,
            primaryActionTitle: primaryTitle,
            explicitImage: presentation.systemImage
        )
        let ordered = PaperDialogLayoutPolicy.orderedActionIndices(roles: actions.map(\.role))
        let defaultActionID = actions.last(where: { $0.role.isDefaultShortcutCandidate })?.id
        let cancelActionID = actions.first(where: { $0.role.isCancelShortcutCandidate })?.id

        VStack(alignment: .leading, spacing: PaperSpacing.lg) {
            HStack(alignment: .top, spacing: PaperSpacing.md) {
                PaperDialogBadge(
                    tone: presentation.tone,
                    systemImage: resolvedIcon,
                    tokens: tokens
                )

                VStack(alignment: .leading, spacing: 6) {
                    Text(presentation.title)
                        .font(.headline)
                        .foregroundStyle(tokens.textPrimary)
                        .fixedSize(horizontal: false, vertical: true)

                    if let message = presentation.message, !message.isEmpty {
                        messageBody(message: message, tokens: tokens)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            extraContent()

            HStack(spacing: PaperSpacing.sm) {
                ForEach(ordered.leading, id: \.self) { index in
                    actionButton(
                        actions[index],
                        actionCount: actions.count,
                        defaultActionID: defaultActionID,
                        cancelActionID: cancelActionID
                    )
                }

                Spacer(minLength: PaperSpacing.sm)

                ForEach(ordered.trailing, id: \.self) { index in
                    actionButton(
                        actions[index],
                        actionCount: actions.count,
                        defaultActionID: defaultActionID,
                        cancelActionID: cancelActionID
                    )
                }
            }
        }
        .padding(22)
        .frame(width: PaperDialogLayoutPolicy.preferredWidth(actionCount: actions.count))
        .background(tokens.backgroundPrimary)
        .onExitCommand {
            onRequestDismiss()
        }
    }

    @ViewBuilder
    private func messageBody(message: String, tokens: ThemeTokens) -> some View {
        let textView = Text(message)
            .font(.callout)
            .foregroundStyle(tokens.textSecondary)
            .lineSpacing(3)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)

        ViewThatFits(in: .vertical) {
            selectableText(textView)

            PaperScrollView(indicatorStyle: .scrollOnly) {
                selectableText(textView)
                    .padding(.trailing, PaperSpacing.xs)
            }
            .frame(height: PaperDialogLayoutPolicy.maxScrollableMessageHeight)
        }
        .frame(maxHeight: PaperDialogLayoutPolicy.maxScrollableMessageHeight)
    }

    @ViewBuilder
    private func selectableText<Content: View>(_ textView: Content) -> some View {
        if presentation.isMessageSelectable {
            textView.textSelection(.enabled)
        } else {
            textView
        }
    }

    @ViewBuilder
    private func actionButton(
        _ action: PaperDialogAction,
        actionCount: Int,
        defaultActionID: String?,
        cancelActionID: String?
    ) -> some View {
        let baseButton = Button {
            onTriggerAction(action)
        } label: {
            Text(action.title)
        }
        .buttonStyle(PaperGlassButtonStyle(action.role.buttonProminence(actionCount: actionCount)))
        .disabled(action.isDisabled)

        if action.id == cancelActionID {
            baseButton.keyboardShortcut(.cancelAction)
        } else if action.id == defaultActionID {
            baseButton.keyboardShortcut(.defaultAction)
        } else {
            baseButton
        }
    }
}

// MARK: - 挂载修饰器

private struct PaperDialogModifier<ExtraContent: View>: ViewModifier {
    let title: String
    let message: String?
    let tone: PaperDialogTone
    let systemImage: String?
    let isMessageSelectable: Bool
    @Binding var isPresented: Bool
    let actions: [PaperDialogAction]
    let onCancelDismiss: (() -> Void)?
    let extraContent: ExtraContent

    @State private var cachedSnapshot: PaperDialogPresentation?

    private var livePresentation: PaperDialogPresentation {
        PaperDialogPresentation(
            tone: tone,
            systemImage: systemImage,
            title: title,
            message: message,
            isMessageSelectable: isMessageSelectable,
            actions: actions,
            onCancelDismiss: onCancelDismiss
        )
    }

    func body(content: Content) -> some View {
        content.background {
            Color.clear
                .frame(width: 0, height: 0)
                .sheet(isPresented: $isPresented) {
                    let presentation = isPresented ? livePresentation : (cachedSnapshot ?? livePresentation)
                    PaperDialogCard(
                        presentation: presentation,
                        onTriggerAction: { dialogAction in
                            dialogAction.action()
                            if dialogAction.role == .cancel {
                                onCancelDismiss?()
                            }
                            if isPresented {
                                isPresented = false
                            }
                        },
                        onRequestDismiss: {
                            onCancelDismiss?()
                            if isPresented {
                                isPresented = false
                            }
                        }
                    ) {
                        extraContent
                    }
                    .onAppear {
                        cachedSnapshot = livePresentation
                    }
                    .onChange(of: title) { _ in
                        if isPresented {
                            cachedSnapshot = livePresentation
                        }
                    }
                    .onChange(of: message) { _ in
                        if isPresented {
                            cachedSnapshot = livePresentation
                        }
                    }
                }
        }
    }
}

private struct PaperPresentedDialogModifier: ViewModifier {
    let presentation: PaperDialogPresentation?
    @State private var cachedSnapshot: PaperDialogPresentation?

    private var isPresentedBinding: Binding<Bool> {
        Binding(
            get: { presentation != nil },
            set: { newValue in
                if !newValue {
                    (presentation ?? cachedSnapshot)?.onCancelDismiss?()
                }
            }
        )
    }

    func body(content: Content) -> some View {
        content.background {
            Color.clear
                .frame(width: 0, height: 0)
                .sheet(isPresented: isPresentedBinding) {
                    if let active = presentation ?? cachedSnapshot {
                        PaperDialogCard(
                            presentation: active,
                            onTriggerAction: { dialogAction in
                                dialogAction.action()
                            },
                            onRequestDismiss: {
                                active.onCancelDismiss?()
                            }
                        ) {
                            EmptyView()
                        }
                        .onAppear {
                            if let presentation {
                                cachedSnapshot = presentation
                            }
                        }
                        .onChange(of: presentation?.title) { _ in
                            if let presentation {
                                cachedSnapshot = presentation
                            }
                        }
                        .onChange(of: presentation?.message) { _ in
                            if let presentation {
                                cachedSnapshot = presentation
                            }
                        }
                    }
                }
        }
    }
}

private struct PaperTextInputDialogModifier: ViewModifier {
    let title: String
    let message: String?
    let systemImage: String
    let placeholder: String
    @Binding var text: String
    @Binding var isPresented: Bool
    let confirmTitle: String
    let cancelTitle: String
    let onConfirm: (String) -> Void

    @Environment(\.colorScheme) private var colorScheme

    func body(content: Content) -> some View {
        let tokens = ThemeTokens.forColorScheme(colorScheme)
        let trimmed = PaperDialogLayoutPolicy.normalizedTextInput(text)

        return content.modifier(
            PaperDialogModifier(
                title: title,
                message: message,
                tone: .info,
                systemImage: systemImage,
                isMessageSelectable: false,
                isPresented: $isPresented,
                actions: [
                    PaperDialogAction(id: "cancel", title: cancelTitle, role: .cancel) {},
                    PaperDialogAction(
                        id: "confirm",
                        title: confirmTitle,
                        role: .primary,
                        isDisabled: trimmed == nil
                    ) {
                        if let normalized = PaperDialogLayoutPolicy.normalizedTextInput(text) {
                            onConfirm(normalized)
                        }
                    }
                ],
                onCancelDismiss: nil,
                extraContent: PaperTextFieldSurface(tokens: tokens) {
                    PaperPasteableTextField(
                        placeholder,
                        text: $text,
                        autoFocus: true,
                        onSubmit: {
                            guard let normalized = PaperDialogLayoutPolicy.normalizedTextInput(text) else {
                                return
                            }
                            onConfirm(normalized)
                            if isPresented {
                                isPresented = false
                            }
                        }
                    )
                }
            )
        )
    }
}

// MARK: - 公开 View 扩展

public extension View {
    /// 呈现由可选 `PaperDialogPresentation` 驱动的统一单色玻璃弹窗，支持状态在多条提示间平滑切换。
    func paperDialog(presentation: PaperDialogPresentation?) -> some View {
        modifier(PaperPresentedDialogModifier(presentation: presentation))
    }

    /// 呈现统一单色玻璃弹窗。
    func paperDialog(
        _ title: String,
        message: String? = nil,
        tone: PaperDialogTone = .info,
        systemImage: String? = nil,
        isMessageSelectable: Bool = false,
        isPresented: Binding<Bool>,
        actions: [PaperDialogAction],
        onCancelDismiss: (() -> Void)? = nil
    ) -> some View {
        modifier(
            PaperDialogModifier(
                title: title,
                message: message,
                tone: tone,
                systemImage: systemImage,
                isMessageSelectable: isMessageSelectable,
                isPresented: isPresented,
                actions: actions,
                onCancelDismiss: onCancelDismiss,
                extraContent: EmptyView()
            )
        )
    }

    /// 统一的错误提示弹窗（可选中复制正文）。
    func paperErrorAlert(
        _ title: String = "操作失败",
        message: String,
        isPresented: Binding<Bool>,
        dismissTitle: String = "确定",
        onDismiss: (() -> Void)? = nil
    ) -> some View {
        paperDialog(
            title,
            message: message,
            tone: .error,
            isMessageSelectable: true,
            isPresented: isPresented,
            actions: [
                PaperDialogAction(id: "dismiss", title: dismissTitle, role: .primary) {
                    onDismiss?()
                }
            ],
            onCancelDismiss: onDismiss
        )
    }

    /// 统一的单行文本输入弹窗（自动聚焦与回车提交，空输入禁用确认）。
    func paperTextInputDialog(
        _ title: String,
        message: String? = nil,
        systemImage: String = "folder.badge.plus",
        placeholder: String,
        text: Binding<String>,
        isPresented: Binding<Bool>,
        confirmTitle: String = "确定",
        cancelTitle: String = "取消",
        onConfirm: @escaping (String) -> Void
    ) -> some View {
        modifier(
            PaperTextInputDialogModifier(
                title: title,
                message: message,
                systemImage: systemImage,
                placeholder: placeholder,
                text: text,
                isPresented: isPresented,
                confirmTitle: confirmTitle,
                cancelTitle: cancelTitle,
                onConfirm: onConfirm
            )
        )
    }
}
