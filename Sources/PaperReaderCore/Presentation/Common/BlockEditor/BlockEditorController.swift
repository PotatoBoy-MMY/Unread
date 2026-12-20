//
//  BlockEditorController.swift
//  PaperReaderCore
//
//  作用：管理 BlockEditor WKWebView 实例并提供 Swift → JS 桥接方法（加载、读取 Markdown、插入图片/表格/公式与主题同步）。
//  运行：由 ReaderView / ProjectDetailView 持有并传给 BlockEditorView。
//  输入：待加载 Markdown、主题 CSS 变量或光标插入指令。
//  输出：通过 WKWebView JavaScript 执行编辑状态同步。
//  注意事项：通过弱引用持有 WKWebView 防止循环引用；未就绪前暂存 pending 状态。
//

import Foundation
import WebKit

/// 块编辑器的控制器，负责管理 WKWebView 引用并提供 JS 桥接方法
/// 通过弱引用持有 WKWebView，避免循环引用
/// 所有方法均在 @MainActor 上执行，与 WKWebView 的线程要求一致
@MainActor
final class BlockEditorController: ObservableObject {
    private(set) var isReady = false
    @Published private(set) var mode: NoteEditorMode = .outline
    @Published var errorMessage: String?
    private(set) var session = ""
    private var pageReady = false
    private var scope: NoteEditorScope?
    private var title = ""
    private var canRename = false

    /// 弱引用 WKWebView，避免循环引用
    private weak var webView: WKWebView?
    /// 在 WebView 尚未就绪时暂存待加载的 Markdown，待 `editorReady` 时立即补加载
    private var pendingMarkdown: String?
    /// 在 WebView 尚未就绪时暂存待注入的主题配色
    private var pendingThemeVariables: [String: String]?

    // MARK: - 内部注入方法（由 Representable 调用）

    /// 绑定 WKWebView 实例
    func attachWebView(
        _ webView: WKWebView, scope: NoteEditorScope, title: String, canRename: Bool
    ) {
        self.webView = webView
        self.scope = scope
        self.title = title
        self.canRename = canRename
        pageReady = false
        pendingMarkdown = nil
        session = ""
        isReady = false
    }

    func owns(_ candidate: WKWebView?) -> Bool {
        webView != nil && webView === candidate
    }

    /// 解除 WKWebView 绑定
    func detachWebView(_ webView: WKWebView) {
        guard self.webView === webView else {
            return
        }
        self.webView = nil
        pendingMarkdown = nil
        pageReady = false
        session = ""
        isReady = false
    }

    func markReady(initialMarkdown: String) {
        pageReady = true
        if let pendingThemeVariables {
            applyTheme(cssVariables: pendingThemeVariables)
        }
        loadContent(pendingMarkdown ?? initialMarkdown)
    }

    func pageUnavailable(_ message: String? = nil) {
        pageReady = false
        isReady = false
        session = ""
        errorMessage = message
    }

    func retry(_ content: String) {
        if pageReady {
            loadContent(content)
        } else {
            pendingMarkdown = content
            webView?.reload()
        }
    }

    func didSwitch(to mode: NoteEditorMode) {
        self.mode = mode
        scope?.remember(mode)
        (webView as? HeadingShortcutWebView)?.usesTopics = mode != .markdown
    }

    func updateTitle(_ title: String) {
        guard self.title != title else { return }
        self.title = title
        guard pageReady else { return }
        webView?.callAsyncJavaScript("window.setNoteTitle(title)", arguments: ["title": title], in: nil, in: .page)
    }

    // MARK: - 公开方法

    /// 加载 Markdown 内容到编辑器
    func loadContent(_ markdown: String) {
        guard pageReady, let webView, let scope else {
            pendingMarkdown = markdown
            return
        }
        pendingMarkdown = nil
        let token = UUID().uuidString
        let initial = session.isEmpty
        if initial { mode = scope.mode(for: markdown) }
        (webView as? HeadingShortcutWebView)?.usesTopics = mode != .markdown
        session = token
        isReady = false
        errorMessage = nil
        let appearance = scope.mapAppearance()
        let options: [String: Any] = [
            "key": scope.key, "mode": mode.rawValue, "title": title, "canRename": canRename,
            "mapLayout": appearance.layout.rawValue, "mapPalette": appearance.palette.rawValue,
            "session": token, "autofocus": initial && markdown.isEmpty && (webView as? HeadingShortcutWebView)?.isActive == true
        ]
        webView.callAsyncJavaScript(
            "window.loadMarkdown(md, options)", arguments: ["md": markdown, "options": options],
            in: nil, in: .page
        ) { [weak self] result in
            guard let self, self.session == token else { return }
            switch result {
            case .success: self.isReady = true
            case .failure(let error): self.errorMessage = "笔记打开失败：\(error.localizedDescription)"
            }
        }
    }

    /// 编辑器就绪时读取实时 Markdown；未就绪或执行异常时返回 nil，避免用空串覆盖有效内容。
    func getContentIfReady() async -> String? {
        guard isReady, let webView else {
            return nil
        }
        let token = session
        return await withCheckedContinuation { continuation in
            webView.evaluateJavaScript("getMarkdown()") { [weak self] result, error in
                if error != nil || self?.session != token {
                    continuation.resume(returning: nil)
                } else {
                    continuation.resume(returning: result as? String)
                }
            }
        }
    }

    /// 在编辑器光标位置插入图片
    /// 使用 JSONEncoder 安全编码，防止 JS 注入
    /// - Parameter url: 图片的 URL 字符串
    func insertImage(_ url: String) {
        guard isReady, let webView,
              let jsonData = try? JSONEncoder().encode(url),
              let jsString = String(data: jsonData, encoding: .utf8) else { return }
        webView.evaluateJavaScript("insertImage(\(jsString))")
    }

    /// 聚焦编辑器
    func focus() {
        guard let webView else { return }
        webView.evaluateJavaScript("focusEditor()")
    }

    /// 注入主题配色到编辑器 CSS 变量
    /// 使用 JSONSerialization 安全编码键值，防止 JS 注入
    /// - Parameter cssVariables: 形如 `["--pr-bg": "#FFFFFF"]` 的 CSS 变量字典
    func applyTheme(cssVariables: [String: String]) {
        guard !cssVariables.isEmpty else { return }
        pendingThemeVariables = cssVariables
        guard pageReady, let webView else { return }
        guard let jsonData = try? JSONSerialization.data(withJSONObject: cssVariables),
              let jsonString = String(data: jsonData, encoding: .utf8) else { return }
        webView.evaluateJavaScript("applyTheme(\(jsonString))")
    }
}
