import SwiftUI

/// 表单内的反馈跟随操作显示，避免把连接结果误当成保存结果。
enum SettingsFeedback: Equatable {
    case success(String)
    case warning(String)
    case failure(String)

    var text: String {
        switch self {
        case .success(let text), .warning(let text), .failure(let text): return text
        }
    }

    var icon: String {
        switch self {
        case .success: return "checkmark.circle.fill"
        case .warning: return "exclamationmark.triangle"
        case .failure: return "exclamationmark.circle.fill"
        }
    }

    func color(_ tokens: ThemeTokens) -> Color {
        switch self {
        case .success: return tokens.success
        case .warning: return tokens.warning
        case .failure: return tokens.danger
        }
    }
}

struct SettingsFeedbackLabel: View {
    let feedback: SettingsFeedback
    let tokens: ThemeTokens

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: PaperSpacing.xs) {
            Image(systemName: feedback.icon)
                .accessibilityHidden(true)
            Text(feedback.text)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
        }
        .font(.callout)
        .foregroundStyle(feedback.color(tokens))
        .accessibilityElement(children: .combine)
    }
}

struct SettingsSaveAction: View {
    let title: String
    let tokens: ThemeTokens
    let isSaving: Bool
    let hasChanges: Bool
    let didSave: Bool
    let save: () -> Void

    var body: some View {
        HStack(spacing: PaperSpacing.md) {
            if isSaving {
                ProgressView().controlSize(.small)
                    .accessibilityLabel("正在保存")
            } else if hasChanges {
                SettingsPillBadge(text: "未保存", tokens: tokens, tint: tokens.warning)
            } else if didSave {
                SettingsPillBadge(text: "已保存", tokens: tokens, tint: tokens.success)
            }
            Button(action: save) {
                Label(title, systemImage: "checkmark")
            }
            .buttonStyle(PaperGlassButtonStyle(.primary, compact: true))
            .keyboardShortcut("s", modifiers: .command)
            .fixedSize()
            .disabled(isSaving)
        }
    }
}

struct SettingsConnectionTest: View {
    let tokens: ThemeTokens
    let isTesting: Bool
    let feedback: SettingsFeedback?
    var title = "测试连接"
    let test: () async -> Void

    @State private var task: Task<Void, Never>?

    var body: some View {
        HStack(alignment: .center, spacing: PaperSpacing.md) {
            Button {
                task?.cancel()
                task = Task { await test() }
            } label: {
                if isTesting {
                    HStack(spacing: PaperSpacing.xs) {
                        ProgressView().controlSize(.small)
                        Text("测试中…")
                    }
                } else {
                    Label(title, systemImage: "bolt.horizontal.circle")
                }
            }
            .buttonStyle(PaperGlassButtonStyle(.secondary, compact: true))
            .fixedSize()
            .disabled(isTesting)

            if let feedback {
                SettingsFeedbackLabel(feedback: feedback, tokens: tokens)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .onChange(of: isTesting) { testing in
            if !testing { task?.cancel() }
        }
        .onDisappear { task?.cancel() }
    }
}

struct SettingsTextField: View {
    let tokens: ThemeTokens
    let label: String
    let placeholder: String
    @Binding var text: String
    var onSubmit: (() -> Void)?

    var body: some View {
        PaperTextFieldSurface(tokens: tokens) {
            PaperPasteableTextField(placeholder, text: $text, onSubmit: onSubmit)
                .accessibilityLabel(label)
        }
    }
}

struct SettingsOptions<Content: View>: View {
    let title: String
    let tokens: ThemeTokens
    var summary: String?
    @Binding var isExpanded: Bool
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button {
                isExpanded.toggle()
            } label: {
                HStack(spacing: PaperSpacing.sm) {
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.semibold))
                        .rotationEffect(.degrees(isExpanded ? 90 : 0))
                        .accessibilityHidden(true)
                    Text(title)
                        .font(.body.weight(.medium))
                        .fixedSize()
                    Spacer(minLength: 0)
                    if let summary, !isExpanded {
                        Text(summary)
                            .font(.callout)
                            .foregroundStyle(tokens.textSecondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .help(summary)
                    }
                }
                .foregroundStyle(tokens.textPrimary)
                .frame(minHeight: 36)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityValue(isExpanded ? "已展开" : "已收起")
            if isExpanded { content() }
        }
    }
}

struct SettingsOptionalKeyField: View {
    let tokens: ThemeTokens
    @Binding var text: String
    let placeholder: String
    let hasStoredKey: Bool
    let pendingRemoval: Bool
    let clear: () -> Void
    let undo: () -> Void

    private var currentPlaceholder: String {
        if pendingRemoval { return "保存后清除密钥" }
        return hasStoredKey ? "留空沿用已有密钥" : placeholder
    }

    var body: some View {
        HStack(spacing: PaperSpacing.sm) {
            PaperAPIKeyField(tokens: tokens, placeholder: currentPlaceholder, text: $text, bordered: true)
            if pendingRemoval || hasStoredKey {
                Button(pendingRemoval ? "撤销清除" : "清除密钥", action: pendingRemoval ? undo : clear)
                    .buttonStyle(PaperGlassButtonStyle(.ghost, compact: true))
                    .fixedSize()
            }
        }
    }
}

struct SettingsLoadFailure: View {
    let message: String
    let tokens: ThemeTokens
    let retry: () async -> Void

    var body: some View {
        VStack(spacing: PaperSpacing.md) {
            SettingsFeedbackLabel(feedback: .failure(message), tokens: tokens)
            Button("重新加载") { Task { await retry() } }
                .buttonStyle(PaperGlassButtonStyle(.secondary, compact: true))
        }
        .padding(PaperSpacing.xl)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
