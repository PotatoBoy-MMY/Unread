import AppKit

/// 只在用户发起粘贴时解码，优先使用文字，避免把带预览图的论文摘录当作图片。
@MainActor
enum PaperPasteboardText {
    static func read(from board: NSPasteboard) -> String? {
        if let text = board.string(forType: .string), !text.isEmpty { return text }
        guard let data = board.data(forType: .rtf),
              let rich = NSAttributedString(rtf: data, documentAttributes: nil) else { return nil }
        let text = rich.string.replacingOccurrences(of: "\u{FFFC}", with: "")
        return text.isEmpty ? nil : text
    }
}
