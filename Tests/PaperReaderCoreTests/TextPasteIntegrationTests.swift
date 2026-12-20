import AppKit
import SwiftUI
@testable import PaperReaderCore

/// 用隔离的剪贴板和临时窗口验证各类输入控件，不读取或改写系统剪贴板。
@MainActor
enum TextPasteIntegration {
    struct Failure: Error { let reason: String }

    private static func find<T: NSView>(_ type: T.Type, in view: NSView) -> T? {
        if let match = view as? T { return match }
        for child in view.subviews {
            if let match = find(type, in: child) { return match }
        }
        return nil
    }

    static func verify() async throws {
        _ = NSApplication.shared
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        let sample = "示例文字"
        let rich = NSAttributedString(string: sample)
        let rtf = try rich.data(from: NSRange(location: 0, length: rich.length), documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf])
        board.setData(rtf, forType: .rtf)
        guard PaperPasteboardText.read(from: board) == sample else { throw Failure(reason: "无法提取富文本") }
        board.setString("优先纯文本", forType: .string)
        guard PaperPasteboardText.read(from: board) == "优先纯文本" else { throw Failure(reason: "未优先使用纯文本") }
        board.clearContents()
        board.setData(Data([0]), forType: .png)
        guard PaperPasteboardText.read(from: board) == nil else { throw Failure(reason: "不应把图片当作文字") }

        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 520, height: 460),
                              styleMask: .titled, backing: .buffered, defer: false)
        defer { window.contentView = nil }
        var draft = ""
        let text = Binding(get: { draft }, set: { draft = $0 })
        func mount<V: View>(_ view: V) async throws -> NSHostingView<V> {
            let host = NSHostingView(rootView: view)
            window.contentView = host
            host.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(70))
            return host
        }
        board.clearContents()
        board.setString(sample, forType: .string)
        let inputs = [
            AnyView(TextField("普通输入", text: text)),
            AnyView(SecureField("安全输入", text: text)),
            AnyView(PaperPasteableTextField("单行输入", text: text)),
            AnyView(PaperAPIKeyField(tokens: .light, placeholder: "安全输入", text: text))
        ]
        for (i, input) in inputs.enumerated() {
            draft = ""
            let host = try await mount(input)
            guard let field = find(NSTextField.self, in: host), window.makeFirstResponder(field),
                  let editor = field.currentEditor() as? NSTextView,
                  editor.readSelection(from: board, type: .string) else {
                throw Failure(reason: "单行输入控件 \(i) 无法粘贴")
            }
            try await Task.sleep(for: .milliseconds(40))
            guard draft == sample else { throw Failure(reason: "单行输入控件 \(i) 未同步粘贴结果") }
            window.makeFirstResponder(nil)
        }

        board.clearContents()
        let multiline = "第一行\n第二行"
        board.setString(multiline, forType: .string)
        draft = ""
        let editorHost = try await mount(TextEditor(text: text))
        guard let editor = find(NSTextView.self, in: editorHost), window.makeFirstResponder(editor),
              editor.readSelection(from: board, type: .string) else { throw Failure(reason: "多行输入控件无法粘贴") }
        try await Task.sleep(for: .milliseconds(40))
        guard draft == multiline else { throw Failure(reason: "多行输入控件粘贴后丢失换行") }
        window.makeFirstResponder(nil)

        let theme = ThemeManager()
        func chat(active: Bool) -> some View {
            ChatPanelView.makeLayoutPreview(messages: [], isShortcutActive: active, inputText: text).environmentObject(theme)
        }
        draft = ""
        let host = try await mount(chat(active: true))
        guard let prompt = find(NSTextView.self, in: host), window.makeFirstResponder(prompt),
              prompt.readSelection(from: board, type: .string), draft == multiline else {
            throw Failure(reason: "聊天框无法接收多行文字")
        }
        host.rootView = chat(active: false)
        host.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(70))
        guard window.firstResponder !== prompt, !prompt.isEditable else {
            throw Failure(reason: "隐藏聊天框仍可接收粘贴")
        }
        host.rootView = chat(active: true)
        host.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(70))
        guard prompt.isEditable, draft == multiline else { throw Failure(reason: "重新打开聊天框后草稿或编辑能力丢失") }
    }
}

#if canImport(Testing)
import Testing
@MainActor
struct TextPasteIntegrationTests {
    @Test func clipboardFormatsAndPanelFocus() async throws {
        try await TextPasteIntegration.verify()
    }
}
#endif
