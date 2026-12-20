//
//  BlockEditorRepresentable.swift
//  PaperReaderCore
//
//  作用：使用 NSViewRepresentable 封装 Tiptap WKWebView 笔记编辑器，并双向桥接内容更新、插图请求与页面跳转消息。
//  运行：由 BlockEditorView 包装使用。
//  输入：BlockEditorController、初始 Markdown、主题配色与事件回调。
//  输出：可交互的 macOS 富文本/Markdown 编辑器视图。
//  注意事项：dismantleNSView 与 Coordinator deinit 均须移除已注册的 scriptMessageHandler 以防内存泄漏。
//

import AppKit
import SwiftUI
import WebKit

/// 编辑器配色。由 Swift 侧从 `ThemeTokens` 推导后注入 WKWebView 的 CSS 变量，
/// 使笔记编辑器跟随 App 主题，而不是写死深色。
struct BlockEditorPalette: Equatable {
    let background: Color
    let foreground: Color
    let foregroundMuted: Color
    let accent: Color
    let accentForeground: Color
    let border: Color
    let toolbarBackground: Color
    let buttonHover: Color
    let codeBackground: Color
    let preBackground: Color
    let placeholder: Color

    init(tokens: ThemeTokens, colorScheme: ColorScheme) {
        background = tokens.backgroundPrimary
        foreground = tokens.textPrimary
        foregroundMuted = tokens.textSecondary
        accent = tokens.accent
        accentForeground = tokens.accentForeground
        border = tokens.border
        toolbarBackground = tokens.backgroundSecondary
        buttonHover = colorScheme == .dark ? Color.white.opacity(0.08) : Color.black.opacity(0.06)
        codeBackground = tokens.backgroundElevated
        preBackground = colorScheme == .dark ? tokens.backgroundPrimary : tokens.backgroundSecondary
        placeholder = tokens.textTertiary
    }

    /// 转换为 CSS 变量字典，键名与 editor.html 中的 `:root` 变量一致。
    var cssVariables: [String: String] {
        [
            "--pr-bg": Self.cssColor(background),
            "--pr-fg": Self.cssColor(foreground),
            "--pr-fg-muted": Self.cssColor(foregroundMuted),
            "--pr-accent": Self.cssColor(accent),
            "--pr-accent-fg": Self.cssColor(accentForeground),
            "--pr-border": Self.cssColor(border),
            "--pr-toolbar-bg": Self.cssColor(toolbarBackground),
            "--pr-btn-hover": Self.cssColor(buttonHover),
            "--pr-code-bg": Self.cssColor(codeBackground),
            "--pr-pre-bg": Self.cssColor(preBackground),
            "--pr-placeholder": Self.cssColor(placeholder)
        ]
    }

    /// 把 SwiftUI Color 转成 CSS 可用的 #RRGGBB / rgba(...) 字符串。
    private static func cssColor(_ color: Color) -> String {
        let nsColor = NSColor(color).usingColorSpace(.sRGB) ?? NSColor.black
        let red = Int((nsColor.redComponent * 255).rounded())
        let green = Int((nsColor.greenComponent * 255).rounded())
        let blue = Int((nsColor.blueComponent * 255).rounded())
        let alpha = nsColor.alphaComponent
        if alpha >= 0.999 {
            return String(format: "#%02X%02X%02X", red, green, blue)
        }
        return String(format: "rgba(%d, %d, %d, %.3f)", red, green, blue, alpha)
    }
}

/// 自定义 WKWebView，在 Swift 层拦截 Option+1/2/3 快捷键
/// 避免 WKWebView 原生文本输入系统插入额外字符
@MainActor
final class HeadingShortcutWebView: WKWebView {
    var usesTopics = false
    weak var editorController: BlockEditorController?
    var pasteboardProvider: () -> NSPasteboard = { .general }
    var isActive = true {
        didSet {
            guard !isActive, oldValue, hasEditorFocus else { return }
            window?.makeFirstResponder(nil)
            evaluateJavaScript("document.activeElement?.blur()")
        }
    }
    override var acceptsFirstResponder: Bool { isActive && super.acceptsFirstResponder }

    private var hasEditorFocus: Bool {
        guard let responder = window?.firstResponder as? NSView else { return false }
        return responder === self || responder.isDescendant(of: self)
    }

    override func mouseDown(with event: NSEvent) {
        if isActive, !hasEditorFocus, !event.modifierFlags.contains(.control) {
            window?.makeFirstResponder(self)
        }
        super.mouseDown(with: event)
    }

    // 仅在当前笔记收到 ⌘V 时读取文字。图片、富文本编辑器等仍由 WebKit 处理。
    func handlePasteShortcut(_ event: NSEvent) -> Bool {
        guard event.type == .keyDown,
              event.modifierFlags.intersection([.command, .control, .option, .shift]) == .command,
              event.charactersIgnoringModifiers?.lowercased() == "v",
              isActive, usesTopics, !isHiddenOrHasHiddenAncestor, hasEditorFocus,
              let window, window.attachedSheet == nil,
              event.window === window || (event.window == nil && window.isKeyWindow),
              let controller = editorController, controller.owns(self), controller.isReady else { return false }
        guard let text = PaperPasteboardText.read(from: pasteboardProvider()) else { return false }
        let session = controller.session
        callAsyncJavaScript(
            "return window.pasteNoteText(text, session)",
            arguments: ["text": text, "session": session], in: nil, in: .page
        ) { [weak self] result in
            guard let self, self.editorController?.session == session, self.isActive else { return }
            if (try? result.get() as? Bool) != true { NSSound.beep() }
        }
        return true
    }

    // 只有笔记拥有键盘焦点时才能接管项目导航和系统撤销快捷键。
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if handlePasteShortcut(event) { return true }
        let flags = event.modifierFlags.intersection([.command, .option, .control, .shift])
        if isActive, usesTopics, hasEditorFocus, window?.attachedSheet == nil,
           flags == .command || flags == [.command, .shift] {
            let command: String?
            switch event.charactersIgnoringModifiers?.lowercased() {
            case "z": command = flags.contains(.shift) ? "redo" : "undo"
            case "y": command = "redo"
            case "[": command = "back"
            case "]": command = "focus"
            default: command = nil
            }
            if let command {
                evaluateJavaScript("noteShortcut('\(command)')")
                return true
            }
        }
        return super.performKeyEquivalent(with: event)
    }

    override func keyDown(with event: NSEvent) {
        if handlePasteShortcut(event) { return }
        // Option + 数字键，避免输入特殊字符
        if event.modifierFlags.contains(.option)
            && !event.modifierFlags.contains(.command)
            && !event.modifierFlags.contains(.control) {
            let level: Int?
            switch event.keyCode {
            case 18: level = 1  // 物理按键 "1"
            case 19: level = 2  // 物理按键 "2"
            case 20: level = 3  // 物理按键 "3"
            case 21: level = 4
            default: level = nil
            }
            if let level {
                evaluateJavaScript("applyHeading(\(level))")
                return
            }
        }
        super.keyDown(with: event)
    }
}

/// WKWebView 包装的 Tiptap 富文本编辑器（macOS NSViewRepresentable）
/// 负责：加载本地 HTML、注册 JS 桥接消息、转发编辑器事件、注入主题配色
struct BlockEditorRepresentable: NSViewRepresentable {
    /// 控制器，持有 WKWebView 弱引用并提供 JS 桥接方法
    let controller: BlockEditorController
    let scope: NoteEditorScope
    let title: String
    let isActive: Bool
    let onRename: ((String) -> Void)?
    /// 初始 Markdown 内容（仅在编辑器就绪时加载一次，避免循环更新）
    let initialMarkdown: String
    /// 当前主题配色，用于注入 CSS 变量
    let palette: BlockEditorPalette
    /// 内容变化回调（JS → Swift）
    let onContentChange: ((String) -> Void)?
    /// 编辑器就绪回调
    let onReady: (() -> Void)?
    /// 请求插入图片回调（由上层处理图片选择器）
    let onRequestImage: (() -> Void)?
    /// 点击笔记中页码引用链接回调（接收 0-based pageIndex）
    let onJumpToPage: ((Int) -> Void)?
    var onJumpToSource: ((ProjectReadingLocation) -> Void)? = nil

    func makeNSView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        let contentController = config.userContentController

        // 注册 JS → Swift 消息通道
        for name in Coordinator.messageNames {
            contentController.add(context.coordinator, name: name)
        }

        let webView = HeadingShortcutWebView(frame: .zero, configuration: config)
        webView.isActive = isActive
        webView.editorController = controller
        webView.navigationDelegate = context.coordinator

        // 绑定 WebView 到控制器
        controller.attachWebView(webView, scope: scope, title: title, canRename: onRename != nil)

        // 加载本地 HTML 资源
        if let url = AppResourceBundle.current().url(
            forResource: "editor",
            withExtension: "html",
            subdirectory: "block-editor"
        ) {
            // 注意：allowingReadAccessTo 包含整个目录是因为 tiptap-bundle.min.js
            // 等资源文件与 editor.html 位于同一目录。JS 注入防护由 JSONSerialization 编码保证。
            webView.loadFileURL(url, allowingReadAccessTo: url.deletingLastPathComponent())
        } else {
            DispatchQueue.main.async { controller.errorMessage = "未找到笔记编辑器资源。" }
        }

        context.coordinator.appliedPalette = nil
        return webView
    }

    func updateNSView(_ webView: WKWebView, context: Context) {
        context.coordinator.parent = self
        (webView as? HeadingShortcutWebView)?.isActive = isActive
        controller.updateTitle(title)
        // 不在此处同步外部内容变化，避免 JS 编辑 → Swift 更新 → JS 重载的循环；
        // 仅在配色变化时重新注入 CSS 变量。
        guard context.coordinator.appliedPalette != palette else {
            return
        }
        context.coordinator.appliedPalette = palette
        controller.applyTheme(cssVariables: palette.cssVariables)
    }

    static func dismantleNSView(_ webView: WKWebView, coordinator: Coordinator) {
        for name in Coordinator.messageNames {
            webView.configuration.userContentController.removeScriptMessageHandler(forName: name)
        }
        webView.navigationDelegate = nil
        coordinator.parent.controller.detachWebView(webView)
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    // MARK: - Coordinator

    /// 处理 WKWebView 的 JS 消息和导航事件
    @MainActor
    class Coordinator: NSObject, WKScriptMessageHandler, WKNavigationDelegate {
        var parent: BlockEditorRepresentable
        nonisolated(unsafe) weak var webView: WKWebView?
        /// 记录最近一次已注入的配色，避免重复注入
        var appliedPalette: BlockEditorPalette?

        /// 注册的 JS 消息通道名称，用于 dismantle/deinit 时统一清理
        nonisolated static let messageNames = [
            "contentChange", "editorReady", "requestImage", "jumpToPage", "jumpToSource", "modeChanged", "titleChanged",
            "mapAppearanceChanged"
        ]

        init(_ parent: BlockEditorRepresentable) {
            self.parent = parent
        }

        deinit {
            let names = Self.messageNames
            Task { @MainActor [weak webView] in
                guard let webView else { return }
                for name in names {
                    webView.configuration.userContentController.removeScriptMessageHandler(forName: name)
                }
            }
        }

        // MARK: WKScriptMessageHandler

        func userContentController(
            _ userContentController: WKUserContentController,
            didReceive message: WKScriptMessage
        ) {
            guard message.frameInfo.isMainFrame, parent.controller.owns(message.webView) else { return }
            let payload = message.body as? [String: Any]
            if let token = payload?["session"] as? String, token != parent.controller.session { return }
            switch message.name {
            case "editorReady":
                // 编辑器 JS 初始化完成：先注入主题配色，再加载初始/待加载内容
                webView = message.webView
                appliedPalette = parent.palette
                parent.controller.applyTheme(cssVariables: parent.palette.cssVariables)
                parent.controller.markReady(initialMarkdown: parent.initialMarkdown)
                DispatchQueue.main.async { [weak self] in
                    self?.parent.onReady?()
                }

            case "modeChanged":
                if let raw = payload?["mode"] as? String, let mode = NoteEditorMode(rawValue: raw) {
                    parent.controller.didSwitch(to: mode)
                }

            case "mapAppearanceChanged":
                guard let values = payload as? [String: String], values["session"] == parent.controller.session,
                      let layout = values["layout"].flatMap(NoteMapAppearance.Layout.init(rawValue:)),
                      let palette = values["palette"].flatMap(NoteMapAppearance.Palette.init(rawValue:)) else { return }
                parent.scope.rememberMap(NoteMapAppearance(layout: layout, palette: palette))

            case "titleChanged":
                if let title = payload?["title"] as? String, !title.isEmpty {
                    parent.controller.updateTitle(title)
                    parent.onRename?(title)
                }

            case "contentChange":
                // 编辑器内容变化，提取 markdown 并回调（限制最大长度防止内存滥用）
                if let body = message.body as? [String: Any],
                   let md = body["markdown"] as? String,
                   md.utf16.count <= 10_000_000 {
                    guard message.webView === webView else { return }
                    parent.onContentChange?(md)
                }

            case "requestImage":
                // 用户点击插入图片按钮
                DispatchQueue.main.async { [weak self] in
                    self?.parent.onRequestImage?()
                }

            case "jumpToSource":
                if message.webView === webView, message.frameInfo.isMainFrame,
                   let url = message.body as? String, let location = ProjectSourceLink.parse(url) {
                    parent.onJumpToSource?(location)
                }

            case "jumpToPage":
                if let body = message.body as? [String: Any],
                   let page = body["page"] as? Int, page > 0 {
                    DispatchQueue.main.async { [weak self] in
                        self?.parent.onJumpToPage?(page - 1)
                    }
                }

            default:
                break
            }
        }

        // MARK: WKNavigationDelegate

        func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
            guard let url = action.request.url else { return .cancel }
            if action.navigationType == .linkActivated {
                if ["https", "http", "mailto"].contains(url.scheme?.lowercased()) { NSWorkspace.shared.open(url) }
                return .cancel
            }
            return url.isFileURL && url.lastPathComponent == "editor.html" ? .allow : .cancel
        }

        func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
            guard parent.controller.owns(webView) else { return }
            parent.controller.pageUnavailable()
            webView.reload()
        }

        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
            if parent.controller.owns(webView) {
                parent.controller.pageUnavailable("笔记加载失败：\(error.localizedDescription)")
            }
        }
    }
}
