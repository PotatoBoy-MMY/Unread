import AppKit
import PDFKit
import WebKit

@MainActor
package enum PDFSelectionCopy {
    // 分屏和后台标签页也会收到窗口的本地事件，只处理拥有键盘焦点的 PDF。
    package static func handle(
        _ event: NSEvent, in reader: NSView, pasteboard target: NSPasteboard? = nil
    ) -> Bool {
        guard event.type == .keyDown,
              event.modifierFlags.intersection([.command, .control, .option, .shift]) == .command,
              event.charactersIgnoringModifiers?.lowercased() == "c",
              let window = reader.window, window.attachedSheet == nil,
              event.window === window || (event.window == nil && window.isKeyWindow),
              !reader.isHiddenOrHasHiddenAncestor,
              let responder = window.firstResponder as? NSView,
              !(responder is NSText), responder === reader || responder.isDescendant(of: reader)
        else { return false }

        let pasteboard = target ?? .general
        if let pdf = reader as? PDFView {
            guard pdf.document?.allowsCopying == true else { return false }
            return write(pdf.currentSelection?.string, to: pasteboard)
        }
        guard let web = reader as? WKWebView else { return false }
        // PDF.js 给翻译浮窗的快照会截断长选区，复制时直接读取完整 DOM 选区。
        let changeCount = pasteboard.changeCount
        let url = web.url
        web.evaluateJavaScript("document.getSelection()?.toString()") { [weak web] result, error in
            guard let web, web.window != nil, web.url == url,
                  pasteboard.changeCount == changeCount else { return }
            if error != nil {
                NSSound.beep()
                return
            }
            write(result as? String, to: pasteboard)
        }
        return true
    }

    @discardableResult
    static func write(_ text: String?, to pasteboard: NSPasteboard = .general) -> Bool {
        guard let text, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return false
        }
        pasteboard.clearContents()
        return pasteboard.setString(text, forType: .string)
    }
}
