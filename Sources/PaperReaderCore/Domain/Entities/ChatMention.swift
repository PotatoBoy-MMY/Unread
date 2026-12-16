import Foundation

/// 输入框和发送用例共用引用边界。只有目录中完整的名字才会生效。
package enum ChatMention {
    package static func canStart(in text: String, at index: String.Index) -> Bool {
        guard index > text.startIndex else { return true }
        let previous = text[text.index(before: index)]
        if text[index] == "$", !previous.isASCII, previous.isLetter,
           text[..<index].reversed().prefix(while: { !$0.isWhitespace }).contains("$") {
            return false
        }
        return previous.isWhitespace || "，。！？；：（【「『、([{<\"'".contains(previous)
            || (!previous.isASCII && previous.isLetter)
    }

    package static func matches(in text: String, tokens: [String]) -> [(token: String, range: NSRange)] {
        guard !tokens.isEmpty, text.contains("@") || text.contains("$") else { return [] }
        let candidates = tokens.filter { !$0.isEmpty }.sorted { $0.count > $1.count }
        var result: [(String, NSRange)] = []
        var index = text.startIndex
        while index < text.endIndex {
            let start = index
            index = text.index(after: index)
            guard text[start] == "@" || text[start] == "$", canStart(in: text, at: start) else { continue }
            for token in candidates where text[start...].hasPrefix(token) {
                let end = text.index(start, offsetBy: token.count)
                if end < text.endIndex {
                    let next = text[end]
                    guard next.isWhitespace || "，。！？；：、）】」』,!?;)]}>\"'".contains(next)
                        || (".:".contains(next) && (end == text.index(before: text.endIndex)
                            || text[text.index(after: end)].isWhitespace)) else { continue }
                }
                result.append((token, NSRange(start..<end, in: text)))
                index = end
                break
            }
        }
        return result
    }

    static func tools(
        for text: String,
        available: [LLMTool],
        previouslyOffered: Set<String> = [],
        enabled: Bool = true
    ) throws -> [LLMTool] {
        guard text.contains("@") else { return available }
        let current = Set(available.map(\.name))
        let catalog = current.union(previouslyOffered)
        let mentions = matches(in: text, tokens: catalog.map { "@" + $0 })
        let names = Set(mentions.map { String($0.token.dropFirst()) })
        if !enabled, !names.isEmpty {
            throw AppError.validation("工具调用已关闭，请在 @ 列表中开启或移除工具引用。")
        }
        if let missing = names.subtracting(current).sorted().first {
            throw AppError.validation("@\(missing) 当前不可用，请重新连接或移除该引用。")
        }
        return names.isEmpty ? available : available.filter { names.contains($0.name) }
    }
}
