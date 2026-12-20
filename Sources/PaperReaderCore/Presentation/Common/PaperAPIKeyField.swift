//
//  PaperAPIKeyField.swift
//  PaperReaderCore
//
//  作用：提供支持稳定复制粘贴、换行清洗、明文/密文切换及一键剪贴板粘贴的 macOS 文本与 API 密钥输入组件。
//  运行：用于「本地 API 与模型」「翻译设置」「嵌入设置」等需要输入配置文本或敏感密钥的界面与弹窗。
//  输入：主题 Token、占位提示、双向绑定的字符串、是否带边框样式及可选粘贴回调。
//  输出：渲染文本/密钥输入框、显隐切换按钮和「粘贴」按钮，并同步清洗后的文本。
//  注意事项：基于 AppKit NSTextField/NSSecureTextField 桥接，绕过 SwiftUI TextField/SecureField 在 macOS .sheet 中的复制粘贴限制，并保护中文 IME 输入态。
//

import AppKit
import SwiftUI

/// API 密钥粘贴清洗工具，确保换行符和首尾空白不会污染密钥或导致请求头失效。
public enum APIKeyPasteSanitizer {
    /// 清洗从剪贴板粘贴的文本；去除换行符并裁剪首尾空白，若结果为空则返回 `nil` 以免覆盖已有输入。
    public static func sanitizePastedText(_ raw: String) -> String? {
        let sanitized = sanitizeInline(raw).trimmingCharacters(in: .whitespacesAndNewlines)
        return sanitized.isEmpty ? nil : sanitized
    }

    /// 清洗行内编辑或粘贴产生的换行符，保留其余字符位置以便正常输入。
    public static func sanitizeInline(_ raw: String) -> String {
        raw
            .replacingOccurrences(of: "\r\n", with: "")
            .replacingOccurrences(of: "\n", with: "")
            .replacingOccurrences(of: "\r", with: "")
    }
}

/// 支持在 macOS 弹窗（`.sheet`）中稳定复制、剪切、粘贴、全选与撤销重做的单行文本输入组件。
public struct PaperPasteableTextField: View {
    private let placeholder: String
    @Binding private var text: String
    private let autoFocus: Bool
    private let onPaste: ((String) -> Void)?
    private let onSubmit: (() -> Void)?

    public init(
        _ placeholder: String,
        text: Binding<String>,
        autoFocus: Bool = false,
        onPaste: ((String) -> Void)? = nil,
        onSubmit: (() -> Void)? = nil
    ) {
        self.placeholder = placeholder
        self._text = text
        self.autoFocus = autoFocus
        self.onPaste = onPaste
        self.onSubmit = onSubmit
    }

    public var body: some View {
        AppKitAPIKeyTextField<PasteablePlainTextField>(
            placeholder: placeholder,
            text: $text,
            autoFocus: autoFocus,
            onPaste: onPaste,
            onSubmit: onSubmit
        )
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// 专用于设置页及弹窗的 API 密钥输入组件，内置显隐切换与「粘贴」按钮。
public struct PaperAPIKeyField: View {
    private let tokens: ThemeTokens
    private let placeholder: String
    @Binding private var text: String
    private let bordered: Bool
    private let onPaste: ((String) -> Void)?

    @State private var isRevealed = false

    public init(
        tokens: ThemeTokens,
        placeholder: String,
        text: Binding<String>,
        bordered: Bool = false,
        onPaste: ((String) -> Void)? = nil
    ) {
        self.tokens = tokens
        self.placeholder = placeholder
        self._text = text
        self.bordered = bordered
        self.onPaste = onPaste
    }

    public var body: some View {
        HStack(alignment: .center, spacing: PaperSpacing.xs) {
            fieldContainer
                .frame(maxWidth: .infinity, alignment: .leading)

            PaperIconButton(
                tokens: tokens,
                systemImage: isRevealed ? "eye.slash" : "eye",
                label: isRevealed ? "隐藏 API 密钥" : "显示 API 密钥"
            ) {
                isRevealed.toggle()
            }

            Button("粘贴") {
                pasteFromClipboard()
            }
            .buttonStyle(PaperGlassButtonStyle(.secondary, compact: true))
            .help("从剪贴板粘贴 API 密钥")
            .accessibilityLabel("从剪贴板粘贴 API 密钥")
        }
    }

    @ViewBuilder
    private var fieldContainer: some View {
        let input = Group {
            if isRevealed {
                AppKitAPIKeyTextField<PasteablePlainTextField>(
                    placeholder: placeholder,
                    text: $text,
                    onPaste: onPaste
                )
            } else {
                AppKitAPIKeyTextField<PasteableSecureTextField>(
                    placeholder: placeholder,
                    text: $text,
                    onPaste: onPaste
                )
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)

        if bordered {
            input
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(
                    tokens.backgroundSecondary.opacity(0.6),
                    in: RoundedRectangle(cornerRadius: PaperRadius.sm, style: .continuous)
                )
                .overlay {
                    RoundedRectangle(cornerRadius: PaperRadius.sm, style: .continuous)
                        .strokeBorder(tokens.borderDefault, lineWidth: 1)
                }
        } else {
            input
        }
    }

    private func pasteFromClipboard() {
        guard let raw = PaperPasteboardText.read(from: .general),
              let sanitized = APIKeyPasteSanitizer.sanitizePastedText(raw) else {
            return
        }
        text = sanitized
        onPaste?(sanitized)
    }
}

// MARK: - AppKit TextField 桥接

@MainActor
private protocol APIKeyPasteableField: NSTextField {
    var onValueCommitted: ((String) -> Void)? { get set }
    var onPasteApplied: ((String) -> Void)? { get set }
}

private struct AppKitAPIKeyTextField<Field: APIKeyPasteableField>: NSViewRepresentable {
    @Environment(\.isEnabled) private var isEnabled
    let placeholder: String
    @Binding var text: String
    var autoFocus: Bool = false
    let onPaste: ((String) -> Void)?
    var onSubmit: (() -> Void)? = nil

    func makeCoordinator() -> APIKeyFieldCoordinator {
        APIKeyFieldCoordinator(text: $text, onPaste: onPaste, onSubmit: onSubmit)
    }

    func makeNSView(context: Context) -> APIKeyContainerView<Field> {
        let field = Field()
        field.configureAPIKeyAppearance(placeholder: placeholder)
        field.isEnabled = isEnabled
        field.delegate = context.coordinator
        field.stringValue = text
        bindCallbacks(field: field, coordinator: context.coordinator)
        return APIKeyContainerView(textField: field, shouldAutoFocus: autoFocus && isEnabled)
    }

    func updateNSView(_ nsView: APIKeyContainerView<Field>, context: Context) {
        context.coordinator.updateBindings(text: $text, onPaste: onPaste, onSubmit: onSubmit)
        nsView.textField.isEnabled = isEnabled
        nsView.shouldAutoFocus = autoFocus && isEnabled
        nsView.attemptAutoFocusIfNeeded()
        let field = nsView.textField
        bindCallbacks(field: field, coordinator: context.coordinator)
        if field.placeholderString != placeholder {
            field.placeholderString = placeholder
        }
        let hasMarkedText = (field.currentEditor() as? NSTextView)?.hasMarkedText() ?? false
        if !hasMarkedText && field.stringValue != text {
            context.coordinator.isUpdatingFromSwiftUI = true
            field.stringValue = text
            context.coordinator.isUpdatingFromSwiftUI = false
        }
    }

    private func bindCallbacks(field: Field, coordinator: APIKeyFieldCoordinator) {
        field.onValueCommitted = { [weak coordinator] value in
            coordinator?.commitText(value)
        }
        field.onPasteApplied = { [weak coordinator] value in
            coordinator?.notifyPaste(value)
        }
    }
}

/// 将单行 AppKit 输入框垂直居中并提供更大的点击聚焦热区。
private final class APIKeyContainerView<Field: NSTextField>: NSView {
    let textField: Field
    var shouldAutoFocus: Bool
    private var hasAutoFocused = false

    init(textField: Field, shouldAutoFocus: Bool = false) {
        self.textField = textField
        self.shouldAutoFocus = shouldAutoFocus
        super.init(frame: .zero)
        textField.translatesAutoresizingMaskIntoConstraints = false
        addSubview(textField)
        NSLayoutConstraint.activate([
            textField.leadingAnchor.constraint(equalTo: leadingAnchor),
            textField.trailingAnchor.constraint(equalTo: trailingAnchor),
            textField.centerYAnchor.constraint(equalTo: centerYAnchor),
            heightAnchor.constraint(greaterThanOrEqualToConstant: 26)
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var intrinsicContentSize: NSSize {
        let fieldHeight = textField.intrinsicContentSize.height
        return NSSize(width: NSView.noIntrinsicMetric, height: max(fieldHeight, 26))
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        attemptAutoFocusIfNeeded()
    }

    func attemptAutoFocusIfNeeded() {
        guard shouldAutoFocus, !hasAutoFocused, let targetWindow = window else {
            return
        }
        hasAutoFocused = true
        DispatchQueue.main.async { [weak self, weak targetWindow] in
            guard let self, self.shouldAutoFocus, self.textField.isEnabled,
                  let targetWindow, self.window === targetWindow else {
                return
            }
            targetWindow.makeFirstResponder(self.textField)
            if let editor = self.textField.currentEditor() {
                let length = (self.textField.stringValue as NSString).length
                editor.selectedRange = NSRange(location: length, length: 0)
            }
        }
    }

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(textField)
    }
}

@MainActor
private final class APIKeyFieldCoordinator: NSObject, NSTextFieldDelegate {
    private var text: Binding<String>
    private var onPaste: ((String) -> Void)?
    private var onSubmit: (() -> Void)?
    var isUpdatingFromSwiftUI = false

    init(text: Binding<String>, onPaste: ((String) -> Void)?, onSubmit: (() -> Void)?) {
        self.text = text
        self.onPaste = onPaste
        self.onSubmit = onSubmit
    }

    func updateBindings(text: Binding<String>, onPaste: ((String) -> Void)?, onSubmit: (() -> Void)?) {
        self.text = text
        self.onPaste = onPaste
        self.onSubmit = onSubmit
    }

    func commitText(_ value: String) {
        if text.wrappedValue != value {
            text.wrappedValue = value
        }
    }

    func notifyPaste(_ value: String) {
        onPaste?(value)
    }

    func controlTextDidChange(_ notification: Notification) {
        guard !isUpdatingFromSwiftUI,
              let textField = notification.object as? NSTextField else {
            return
        }
        let sanitized = APIKeyPasteSanitizer.sanitizeInline(textField.stringValue)
        if textField.stringValue != sanitized {
            isUpdatingFromSwiftUI = true
            textField.stringValue = sanitized
            isUpdatingFromSwiftUI = false
        }
        if text.wrappedValue != sanitized {
            text.wrappedValue = sanitized
        }
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        if commandSelector == #selector(NSResponder.insertNewline(_:)),
           !textView.hasMarkedText(),
           let onSubmit {
            onSubmit()
            return true
        }
        return false
    }
}

private final class PasteableSecureTextField: NSSecureTextField, APIKeyPasteableField {
    var onValueCommitted: ((String) -> Void)?
    var onPasteApplied: ((String) -> Void)?

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if handleAPIKeyEquivalent(
            event: event,
            allowCopyCut: false,
            onValueCommitted: onValueCommitted,
            onPasteApplied: onPasteApplied
        ) {
            return true
        }
        return super.performKeyEquivalent(with: event)
    }
}

private final class PasteablePlainTextField: NSTextField, APIKeyPasteableField {
    var onValueCommitted: ((String) -> Void)?
    var onPasteApplied: ((String) -> Void)?

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if handleAPIKeyEquivalent(
            event: event,
            allowCopyCut: true,
            onValueCommitted: onValueCommitted,
            onPasteApplied: onPasteApplied
        ) {
            return true
        }
        return super.performKeyEquivalent(with: event)
    }
}

private extension NSTextField {
    func configureAPIKeyAppearance(placeholder: String) {
        isEditable = true
        isSelectable = true
        isBordered = false
        drawsBackground = false
        focusRingType = .none
        usesSingleLineMode = true
        allowsEditingTextAttributes = false
        importsGraphics = false
        cell?.isScrollable = true
        cell?.wraps = false
        lineBreakMode = .byTruncatingTail
        font = .systemFont(ofSize: NSFont.systemFontSize)
        textColor = .labelColor
        placeholderString = placeholder
        setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        setContentHuggingPriority(.defaultLow, for: .horizontal)
        setContentCompressionResistancePriority(.required, for: .vertical)
        setContentHuggingPriority(.required, for: .vertical)
    }

    func handleAPIKeyEquivalent(
        event: NSEvent,
        allowCopyCut: Bool,
        onValueCommitted: ((String) -> Void)?,
        onPasteApplied: ((String) -> Void)?
    ) -> Bool {
        guard event.type == .keyDown else {
            return false
        }
        guard isEnabled, isEditable, !isHiddenOrHasHiddenAncestor, let window,
              let responder = window.firstResponder,
              responder === self || responder === currentEditor() else {
            return false
        }
        let modifiers = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        guard modifiers.contains(.command),
              !modifiers.contains(.control),
              !modifiers.contains(.option),
              let key = event.charactersIgnoringModifiers?.lowercased() else {
            return false
        }

        let isShift = modifiers.contains(.shift)
        switch key {
        case "v" where !isShift:
            guard (currentEditor() as? NSTextView)?.hasMarkedText() != true,
                  let raw = PaperPasteboardText.read(from: .general) else { return false }
            guard let sanitized = APIKeyPasteSanitizer.sanitizePastedText(raw) else { return true }
            if let editor = currentEditor() as? NSTextView {
                let range = editor.selectedRange()
                if editor.shouldChangeText(in: range, replacementString: sanitized) {
                    editor.replaceCharacters(in: range, with: sanitized)
                    editor.didChangeText()
                    onValueCommitted?(stringValue)
                    onPasteApplied?(stringValue)
                }
            } else {
                stringValue = sanitized
                onValueCommitted?(sanitized)
                onPasteApplied?(sanitized)
            }
            return true
        case "a" where !isShift:
            if let editor = currentEditor() {
                editor.selectAll(nil)
            } else {
                selectText(nil)
            }
            return true
        case "c" where allowCopyCut && !isShift:
            if let editor = currentEditor() {
                editor.copy(nil)
            } else if !stringValue.isEmpty {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(stringValue, forType: .string)
            }
            return true
        case "x" where allowCopyCut && !isShift:
            if let editor = currentEditor() {
                editor.cut(nil)
                onValueCommitted?(stringValue)
            } else if !stringValue.isEmpty {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(stringValue, forType: .string)
                stringValue = ""
                onValueCommitted?("")
            }
            return true
        case "z":
            if isShift {
                currentEditor()?.undoManager?.redo()
            } else {
                currentEditor()?.undoManager?.undo()
            }
            return true
        default:
            return false
        }
    }
}
