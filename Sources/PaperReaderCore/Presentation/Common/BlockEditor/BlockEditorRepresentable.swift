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
    override func keyDown(with event: NSEvent) {
        // 仅拦截 Option + 数字键 1/2/3
        if event.modifierFlags.contains(.option)
            && !event.modifierFlags.contains(.command)
            && !event.modifierFlags.contains(.control) {
            let level: Int?
            switch event.keyCode {
            case 18: level = 1  // 物理按键 "1"
            case 19: level = 2  // 物理按键 "2"
            case 20: level = 3  // 物理按键 "3"
            default: level = nil
            }
            if let level {
                evaluateJavaScript("editor.chain().focus().toggleHeading({ level: \(level) }).run(); updateToolbarState();")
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

    func makeNSView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        let contentController = config.userContentController

        // 注册 JS → Swift 消息通道
        contentController.add(context.coordinator, name: "contentChange")
        contentController.add(context.coordinator, name: "editorReady")
        contentController.add(context.coordinator, name: "requestImage")
        contentController.add(context.coordinator, name: "jumpToPage")

        let webView = HeadingShortcutWebView(frame: .zero, configuration: config)
        webView.navigationDelegate = context.coordinator

        // 绑定 WebView 到控制器
        controller.attachWebView(webView)

        // 加载本地 HTML 资源
        if let url = AppResourceBundle.current().url(
            forResource: "editor",
            withExtension: "html",
            subdirectory: "block-editor"
        ) {
            // 注意：allowingReadAccessTo 包含整个目录是因为 tiptap-bundle.min.js
            // 等资源文件与 editor.html 位于同一目录。JS 注入防护由 JSONSerialization 编码保证。
            webView.loadFileURL(url, allowingReadAccessTo: url.deletingLastPathComponent())
        }

        context.coordinator.appliedPalette = nil
        return webView
    }

    func updateNSView(_ webView: WKWebView, context: Context) {
        context.coordinator.parent = self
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
        nonisolated static let messageNames = ["contentChange", "editorReady", "requestImage", "jumpToPage"]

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
            switch message.name {
            case "editorReady":
                // 编辑器 JS 初始化完成：先注入主题配色，再加载初始/待加载内容
                webView = message.webView
                appliedPalette = parent.palette
                parent.controller.applyTheme(cssVariables: parent.palette.cssVariables)
                let didFlushPending = parent.controller.markReady()
                if !didFlushPending {
                    parent.controller.loadContent(parent.initialMarkdown)
                }
                DispatchQueue.main.async { [weak self] in
                    self?.parent.onReady?()
                }

            case "contentChange":
                // 编辑器内容变化，提取 markdown 并回调（限制最大长度防止内存滥用）
                if let body = message.body as? [String: Any],
                   let md = body["markdown"] as? String,
                   md.count <= 10_000_000 {
                    DispatchQueue.main.async { [weak self] in
                        self?.parent.onContentChange?(md)
                    }
                }

            case "requestImage":
                // 用户点击插入图片按钮
                DispatchQueue.main.async { [weak self] in
                    self?.parent.onRequestImage?()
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

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            // 页面加载完成（Tiptap 初始化由 editorReady 消息通知）
        }
    }
}
