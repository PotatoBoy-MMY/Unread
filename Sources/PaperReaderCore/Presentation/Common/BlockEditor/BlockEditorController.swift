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
    /// 当前是否已就绪（HTML + Tiptap 加载完成）
    @Published private(set) var isReady = false

    /// 弱引用 WKWebView，避免循环引用
    private weak var webView: WKWebView?
    /// 在 WebView 尚未就绪时暂存待加载的 Markdown，待 `editorReady` 时立即补加载
    private var pendingMarkdown: String?
    /// 在 WebView 尚未就绪时暂存待注入的主题配色
    private var pendingThemeVariables: [String: String]?

    // MARK: - 内部注入方法（由 Representable 调用）

    /// 绑定 WKWebView 实例
    func attachWebView(_ webView: WKWebView) {
        self.webView = webView
        isReady = false
    }

    /// 解除 WKWebView 绑定
    func detachWebView(_ webView: WKWebView) {
        guard self.webView === webView else {
            return
        }
        self.webView = nil
        isReady = false
    }

    /// 标记编辑器已就绪；若有待补加载内容则立即注入并返回 true
    @discardableResult
    func markReady() -> Bool {
        isReady = true
        if let pendingThemeVariables {
            applyTheme(cssVariables: pendingThemeVariables)
        }
        if let pending = pendingMarkdown {
            pendingMarkdown = nil
            loadContent(pending)
            return true
        }
        return false
    }

    // MARK: - 公开方法

    /// 加载 Markdown 内容到编辑器
    /// 使用 JSONEncoder 安全编码，防止 JS 注入
    /// - Parameter markdown: 要加载的 Markdown 文本
    func loadContent(_ markdown: String) {
        guard isReady, let webView else {
            pendingMarkdown = markdown
            return
        }
        pendingMarkdown = nil
        guard let jsonData = try? JSONEncoder().encode(markdown),
              let jsString = String(data: jsonData, encoding: .utf8) else { return }
        webView.evaluateJavaScript("loadMarkdown(\(jsString))")
    }

    /// 从编辑器获取当前 Markdown 内容
    /// - Parameter completion: 返回当前 Markdown 文本
    func getContent(completion: @escaping @Sendable (String) -> Void) {
        guard let webView else {
            completion("")
            return
        }
        webView.evaluateJavaScript("getMarkdown()") { result, _ in
            completion((result as? String) ?? "")
        }
    }

    /// 编辑器就绪时读取实时 Markdown；未就绪或执行异常时返回 nil，避免用空串覆盖有效内容。
    func getContentIfReady() async -> String? {
        guard isReady, let webView else {
            return nil
        }
        return await withCheckedContinuation { continuation in
            webView.evaluateJavaScript("getMarkdown()") { result, error in
                if error != nil {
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
        guard let webView,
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
        guard isReady, let webView else { return }
        guard let jsonData = try? JSONSerialization.data(withJSONObject: cssVariables),
              let jsonString = String(data: jsonData, encoding: .utf8) else { return }
        webView.evaluateJavaScript("applyTheme(\(jsonString))")
    }
}
