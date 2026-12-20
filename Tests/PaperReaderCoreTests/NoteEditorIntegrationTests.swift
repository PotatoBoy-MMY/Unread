import AppKit
import SwiftUI
import WebKit
@testable import PaperReaderCore

/// 通过真正的 SwiftUI → WebKit → Swift 回路检查资源加载、编辑回调及不同笔记的隔离。
@MainActor
enum NoteEditorIntegration {
    struct Failure: Error { let reason: String }

    static func verify() async throws {
        _ = NSApplication.shared
        let sharedID = UUID().uuidString
        let paper = NoteEditorScope.paperNote(sharedID)
        let project = NoteEditorScope.project(sharedID)
        defer { paper.forget(); project.forget() }
        let initial = "# 旧笔记\n\n- 证据\n  - 结果\n"
        guard paper.mode(for: initial) == .markdown, project.mode(for: "") == .outline else {
            throw Failure(reason: "新旧笔记没有按预期选择编辑器")
        }

        let controller = BlockEditorController()
        var changes: [String] = []
        var titleChanges: [String] = []
        func editor(_ scope: NoteEditorScope, _ markdown: String) -> BlockEditorView {
            BlockEditorView(
                controller: controller, scope: scope, title: "实验记录",
                onRename: { titleChanges.append($0) }, initialMarkdown: markdown,
                onContentChange: { changes.append($0) }
            )
        }
        let host = NSHostingView(rootView: editor(paper, initial))
        let window = NSWindow(
            contentRect: CGRect(x: 0, y: 0, width: 340, height: 560),
            styleMask: .borderless, backing: .buffered, defer: false
        )
        window.contentView = host
        defer { window.contentView = nil }
        host.layoutSubtreeIfNeeded()

        func childWebView(_ parent: NSView) -> WKWebView? {
            if let web = parent as? WKWebView { return web }
            return parent.subviews.lazy.compactMap { childWebView($0) }.first
        }
        func waitUntil(_ check: () -> Bool) async throws {
            for _ in 0..<200 {
                if check() { return }
                if let error = controller.errorMessage { throw Failure(reason: error) }
                try await Task.sleep(for: .milliseconds(25))
            }
            throw Failure(reason: "本机 WebKit 未完成加载或回调")
        }
        try await waitUntil { controller.isReady }
        guard let old = childWebView(host), await controller.getContentIfReady() == initial,
              controller.mode == .markdown, changes.isEmpty else {
            throw Failure(reason: "首次加载改变了原文")
        }
        var inactive = editor(paper, initial)
        inactive.isActive = false
        host.rootView = inactive
        host.layoutSubtreeIfNeeded()
        try await waitUntil { (old as? HeadingShortcutWebView)?.isActive == false }
        guard !old.acceptsFirstResponder else { throw Failure(reason: "隐藏面板仍然接受键盘输入") }
        host.rootView = editor(paper, initial)
        host.layoutSubtreeIfNeeded()
        try await waitUntil { (old as? HeadingShortcutWebView)?.isActive == true }
        func run(_ web: WKWebView, _ js: String) async throws {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                web.evaluateJavaScript(js) { _, error in
                    if let error { continuation.resume(throwing: error) }
                    else { continuation.resume() }
                }
            }
        }
        try await run(old, """
            document.querySelector('#noteBar [data-mode="outline"]').click()
            document.querySelector('.document-name').click()
            const name = document.querySelector('.document-title-input')
            name.value = '改名后'
            name.blur()
            """)
        try await waitUntil { controller.mode == .outline && !titleChanges.isEmpty }
        guard titleChanges == ["改名后"], changes.isEmpty,
              paper.mode(for: initial) == .outline, project.mode(for: initial) == .markdown else {
            throw Failure(reason: "视图偏好或改名串到了其他笔记")
        }
        try await run(old, """
            const field = document.querySelector('#outlinePage textarea')
            field.focus()
            field.value = '修订版'
            field.dispatchEvent(new Event('input'))
            document.querySelector('#noteBar [data-mode="map"]').click()
            """)
        try await waitUntil { changes.count == 1 && controller.mode == .map }
        let revised = "# 修订版\n\n- 证据\n  - 结果\n"
        guard changes.last == revised, await controller.getContentIfReady() == revised else {
            throw Failure(reason: "大纲、导图和保存回调中的正文不一致")
        }
        try await run(old, """
            document.querySelector('#mapLayout').click()
            document.querySelector('#mapOptions [data-layout="balanced"]').click()
            document.querySelector('#mapPalette').click()
            document.querySelector('#mapOptions [data-palette="night"]').click()
            """)
        try await waitUntil { paper.mapAppearance() == NoteMapAppearance(layout: .balanced, palette: .night) }
        guard project.mapAppearance() == NoteMapAppearance(), changes.count == 1 else {
            throw Failure(reason: "导图配色和结构不应改变正文或其他笔记的偏好")
        }
        let token = controller.session
        host.rootView = editor(project, "")
        host.layoutSubtreeIfNeeded()
        try await waitUntil { controller.isReady && controller.session != token }
        guard let fresh = childWebView(host), fresh !== old, controller.mode == .outline,
              await controller.getContentIfReady() == "" else {
            throw Failure(reason: "项目笔记复用了旧笔记的内容")
        }
        try await run(fresh, "noteShortcut('undo')")
        guard await controller.getContentIfReady() == "", changes.count == 1 else {
            throw Failure(reason: "撤销跨越了文档边界")
        }
        controller.loadContent("- 当前项目")
        controller.loadContent("- 当前项目\n  - 最新摘录")
        try await waitUntil { controller.isReady }
        guard await controller.getContentIfReady() == "- 当前项目\n  - 最新摘录", changes.count == 1 else {
            throw Failure(reason: "快速追加摘录时丢失了最新版本")
        }
        // 独立剪贴板验证从 AppKit 到 WebKit 的完整快捷键路径，不碰用户的剪贴板。
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        func pasteKey(_ flags: NSEvent.ModifierFlags = .command) throws -> NSEvent {
            guard let key = NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0,
                windowNumber: window.windowNumber, context: nil, characters: "v",
                charactersIgnoringModifiers: "v", isARepeat: false, keyCode: 9
            ) else { throw Failure(reason: "无法创建测试键盘事件") }
            return key
        }
        let key = try pasteKey()
        guard let web = fresh as? HeadingShortcutWebView, window.makeFirstResponder(web) else {
            throw Failure(reason: "笔记无法接收键盘焦点")
        }
        web.pasteboardProvider = { board }
        try await run(web, """
            const destination = document.querySelectorAll('#outlinePage textarea')[1]
            destination.focus()
            destination.setSelectionRange(0, 2)
            """)
        board.setString("摘要🔍", forType: .string)
        for flags: NSEvent.ModifierFlags in [[], [.command, .shift], .control, [.command, .option]] {
            guard !web.handlePasteShortcut(try pasteKey(flags)) else {
                throw Failure(reason: "笔记拦截了其他快捷键")
            }
        }
        guard window.performKeyEquivalent(with: key) else { throw Failure(reason: "大纲未接收 ⌘V") }
        try await waitUntil { changes.count >= 2 }
        guard changes.count == 2, await controller.getContentIfReady() == "- 当前项目\n  - 摘要🔍摘录" else {
            throw Failure(reason: "粘贴重复、选区替换或保存回调不正确")
        }
        try await run(web, "noteShortcut('note')")
        board.clearContents()
        board.setString("第一行\r\n第二行", forType: .string)
        guard window.performKeyEquivalent(with: key) else { throw Failure(reason: "备注未接收 ⌘V") }
        try await waitUntil { changes.count >= 3 }
        guard changes.last == "- 当前项目\n  - 摘要🔍摘录\n    > 第一行\n    > 第二行" else {
            throw Failure(reason: "备注粘贴丢失换行")
        }
        let other = NSTextView(frame: .zero)
        window.contentView?.addSubview(other)
        guard window.makeFirstResponder(other), !web.handlePasteShortcut(key) else {
            throw Failure(reason: "笔记拦截了其他控件的粘贴")
        }
        other.removeFromSuperview()
        window.makeFirstResponder(web)
        board.clearContents()
        board.setData(Data([0]), forType: .png)
        guard !web.handlePasteShortcut(key) else {
            throw Failure(reason: "纯图片不应被文字粘贴拦截")
        }
        board.clearContents()
        board.setString("标题", forType: .string)
        try await run(web, "workspace.switchTo('markdown')")
        try await waitUntil { controller.mode == .markdown }
        guard !web.handlePasteShortcut(key) else {
            throw Failure(reason: "大纲拦截了 Markdown 粘贴")
        }
        let projectToken = controller.session
        host.rootView = editor(paper, revised)
        host.layoutSubtreeIfNeeded()
        try await waitUntil { controller.isReady && controller.session != projectToken }
        guard let reopened = childWebView(host), controller.mode == .map,
              await controller.getContentIfReady() == revised else { throw Failure(reason: "再次打开笔记失败") }
        try await run(reopened, """
            if (!document.querySelector('#mapView[data-layout="balanced"][data-palette="night"]')) {
                throw Error('未恢复此笔记的导图结构与配色')
            }
            """)
    }
}

#if canImport(Testing)
import Testing

@MainActor
struct NoteEditorIntegrationTests {
    @Test func documentSwitchAndBridge() async throws {
        try await NoteEditorIntegration.verify()
    }
}
#endif
