//
//  ChatSessionTitlePolicy.swift
//  PaperReaderCore
//
//  作用：定义对话会话默认标题判定、LLM 生成标题清洗规范与离线本地兜底标题提取规则。
//  运行：由 LoadChatUseCase、GenerateChatSessionTitleUseCase 及会话视图模型直接调用，无外部 I/O 依赖。
//  输入：原始会话标题字符串、LLM 原始输出文本或会话消息数组。
//  输出：默认标题常量、是否默认/旧版标题布尔判定，以及适合在历史列表中展示的极简标题。
//  注意事项：会自动剥离推理模型可能残留的 <think> 标签、引号、前缀与尾部标点，并按中英文视觉宽度控制长度。
//

import Foundation

public enum ChatSessionTitlePolicy {
    public static let defaultTitle = "新对话"
    public static let defaultMaxDisplayWidth = 36

    private static let legacyPaperPrefix = "chat about "
    private static let legacyProjectPrefixes = ["项目对话：", "项目对话:"]
    private static let placeholderDefaultTitles: Set<String> = [
        "新对话",
        "新项目对话",
        "对话"
    ]
    private static let imageOnlyPlaceholderPrompt = "请结合附带的论文截图回答或解释关键信息。"

    private static let leadingBoilerplatePrefixes: [String] = [
        "会话标题：", "会话标题:",
        "对话标题：", "对话标题:",
        "标题：", "标题:",
        "主题：", "主题:",
        "摘要：", "摘要:",
        "总结：", "总结:",
        "title:", "summary:", "topic:"
    ]

    private static let politeUserPrefixes: [String] = [
        "请帮我详细", "帮我详细", "能不能帮我", "可以帮我", "麻烦帮我", "麻烦你帮我",
        "请帮我", "请你帮我", "帮我看一下", "帮我看看", "帮我看下", "帮我",
        "请问一下", "请问", "请你", "请",
        "could you please ", "can you please ", "would you please ",
        "please help me ", "help me ", "could you ", "can you ", "please "
    ]

    /// 判断标题是否仍为未总结的默认占位标题（含历史版本遗留的 "Chat about ..." 与 "项目对话：..."）。
    public static func isDefaultTitle(_ title: String) -> Bool {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            return true
        }
        if placeholderDefaultTitles.contains(trimmed) {
            return true
        }
        return isLegacyDefaultTitle(trimmed)
    }

    /// 判断标题是否为旧版本遗留的默认标题格式（不包含当前通用的“新对话”）。
    public static func isLegacyDefaultTitle(_ title: String) -> Bool {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.lowercased().hasPrefix(legacyPaperPrefix) {
            return true
        }
        return legacyProjectPrefixes.contains { trimmed.hasPrefix($0) }
    }

    /// 清洗并规范化模型或规则生成的候选标题，输出简洁的一行短标题。
    public static func sanitize(
        _ rawTitle: String,
        maxDisplayWidth: Int = defaultMaxDisplayWidth
    ) -> String? {
        let withoutThink = stripThinkBlocks(from: rawTitle)
        let candidateLine = firstMeaningfulLine(in: withoutThink)
        guard !candidateLine.isEmpty else {
            return nil
        }

        var cleaned = collapseWhitespace(candidateLine)
        cleaned = stripLeadingFormattingAndPrefixes(from: cleaned)
        cleaned = stripSurroundingWrappers(from: cleaned)
        cleaned = stripLeadingFormattingAndPrefixes(from: cleaned)
        cleaned = stripSurroundingWrappers(from: cleaned)
        cleaned = stripTrailingPunctuation(from: cleaned)
        cleaned = collapseWhitespace(cleaned)

        guard !cleaned.isEmpty, !isDefaultTitle(cleaned) else {
            return nil
        }

        let bounded = truncate(cleaned, maxDisplayWidth: max(12, maxDisplayWidth))
        let final = stripTrailingPunctuation(from: bounded).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !final.isEmpty, !isDefaultTitle(final) else {
            return nil
        }
        return final
    }

    /// 离线或模型不可用时，基于首轮消息生成确定性的简洁本地标题。
    public static func fallbackTitle(
        from messages: [ChatMessage],
        maxDisplayWidth: Int = defaultMaxDisplayWidth
    ) -> String? {
        let firstUser = messages.first { message in
            message.role == .user && (
                !message.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    || !message.attachments.isEmpty
            )
        }

        if let firstUser {
            let trimmedUser = firstUser.content.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmedUser.isEmpty || trimmedUser == imageOnlyPlaceholderPrompt {
                if let assistant = messages.first(where: {
                    $0.role == .assistant && !$0.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                }), let derived = deriveTitleFromAssistant(assistant.content, maxDisplayWidth: maxDisplayWidth) {
                    return derived
                }
                return firstUser.attachments.isEmpty ? nil : "论文截图问答"
            }

            let cleanedPrompt = cleanedUserPromptForFallback(trimmedUser)
            if let sanitized = sanitize(cleanedPrompt, maxDisplayWidth: maxDisplayWidth) {
                return sanitized
            }
        }

        if let assistant = messages.first(where: {
            $0.role == .assistant && !$0.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }) {
            return deriveTitleFromAssistant(assistant.content, maxDisplayWidth: maxDisplayWidth)
        }
        return nil
    }

    /// 计算用于视觉长度限制的宽度权重：ASCII 记 1，非 ASCII（中文/全角等）记 2。
    public static func displayWidth(of text: String) -> Int {
        text.reduce(0) { partial, character in
            partial + characterDisplayWidth(character)
        }
    }

    private static func deriveTitleFromAssistant(_ content: String, maxDisplayWidth: Int) -> String? {
        let withoutThink = stripThinkBlocks(from: content)
        let firstLine = firstMeaningfulLine(in: withoutThink)
        let clause = firstClause(of: firstLine)
        return sanitize(clause, maxDisplayWidth: maxDisplayWidth)
    }

    private static func cleanedUserPromptForFallback(_ raw: String) -> String {
        let withoutMentions = stripLeadingMentions(from: raw)
        let base: String
        if !withoutMentions.isEmpty {
            base = withoutMentions
        } else {
            // 仅包含 $技能 或 @工具 时，提取去符号后的名称作为兜底。
            base = raw
                .split(whereSeparator: \.isWhitespace)
                .map { token -> String in
                    if token.hasPrefix("$") || token.hasPrefix("@") {
                        return String(token.dropFirst())
                    }
                    return String(token)
                }
                .joined(separator: " ")
        }

        var stripped = collapseWhitespace(firstMeaningfulLine(in: base))
        stripped = stripPolitePrefixes(from: stripped)
        stripped = firstClause(of: stripped)
        return stripped
    }

    private static func stripLeadingMentions(from text: String) -> String {
        let tokens = text.split(whereSeparator: \.isWhitespace)
        var startIndex = 0
        while startIndex < tokens.count {
            let token = tokens[startIndex]
            if (token.hasPrefix("$") || token.hasPrefix("@")) && token.count > 1 {
                startIndex += 1
            } else {
                break
            }
        }
        guard startIndex > 0 else {
            return text
        }
        return tokens[startIndex...].joined(separator: " ")
    }

    private static func stripPolitePrefixes(from text: String) -> String {
        var result = text
        var changed = true
        while changed {
            changed = false
            let lower = result.lowercased()
            for prefix in politeUserPrefixes {
                if lower.hasPrefix(prefix) {
                    let remainder = String(result.dropFirst(prefix.count))
                        .trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "，,：:")))
                    if displayWidth(of: remainder) >= 4 {
                        result = remainder
                        changed = true
                        break
                    }
                }
            }
        }
        return result
    }

    private static func firstClause(of text: String) -> String {
        let separators = CharacterSet(charactersIn: "。？！?!；;\n")
        if let range = text.rangeOfCharacter(from: separators) {
            let prefix = String(text[..<range.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
            if displayWidth(of: prefix) >= 4 {
                return prefix
            }
        }
        return text
    }

    private static func stripThinkBlocks(from text: String) -> String {
        var result = text
        while let openRange = result.range(of: "<think>", options: .caseInsensitive) {
            if let closeRange = result.range(
                of: "</think>",
                options: .caseInsensitive,
                range: openRange.upperBound..<result.endIndex
            ) {
                result.removeSubrange(openRange.lowerBound..<closeRange.upperBound)
            } else {
                result.removeSubrange(openRange.lowerBound..<result.endIndex)
                break
            }
        }
        return result
    }

    private static func firstMeaningfulLine(in text: String) -> String {
        let lines = text.components(separatedBy: .newlines)
        for line in lines {
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty { continue }
            if trimmed.hasPrefix("```") { continue }
            return trimmed
        }
        return ""
    }

    private static func stripLeadingFormattingAndPrefixes(from text: String) -> String {
        var result = text.trimmingCharacters(in: .whitespacesAndNewlines)
        var changed = true
        while changed {
            changed = false
            if result.hasPrefix("#") {
                result = result.drop(while: { $0 == "#" }).trimmingCharacters(in: .whitespacesAndNewlines)
                changed = true
                continue
            }
            if result.hasPrefix("- ") || result.hasPrefix("* ") || result.hasPrefix("• ") {
                result = String(result.dropFirst(2)).trimmingCharacters(in: .whitespacesAndNewlines)
                changed = true
                continue
            }
            if let dotIndex = numberedListPrefixEnd(in: result) {
                result = String(result[dotIndex...]).trimmingCharacters(in: .whitespacesAndNewlines)
                changed = true
                continue
            }
            let lower = result.lowercased()
            for prefix in leadingBoilerplatePrefixes {
                if lower.hasPrefix(prefix) {
                    result = String(result.dropFirst(prefix.count)).trimmingCharacters(in: .whitespacesAndNewlines)
                    changed = true
                    break
                }
            }
        }
        return result
    }

    private static func numberedListPrefixEnd(in text: String) -> String.Index? {
        var index = text.startIndex
        var digitCount = 0
        while index < text.endIndex, text[index].isASCII, text[index].isNumber {
            digitCount += 1
            index = text.index(after: index)
        }
        guard digitCount > 0, digitCount <= 2, index < text.endIndex else {
            return nil
        }
        let marker = text[index]
        guard marker == "." || marker == "、" || marker == ")" else {
            return nil
        }
        let afterMarker = text.index(after: index)
        guard afterMarker < text.endIndex else {
            return nil
        }
        if marker == "." && !text[afterMarker].isWhitespace {
            return nil
        }
        return afterMarker
    }

    private static func stripSurroundingWrappers(from text: String) -> String {
        let pairs: [(String, String)] = [
            ("**", "**"), ("__", "__"), ("`", "`"),
            ("\"", "\""), ("'", "'"),
            ("“", "”"), ("‘", "’"),
            ("「", "」"), ("『", "』"),
            ("《", "》"), ("【", "】"),
            ("[", "]")
        ]
        var result = text.trimmingCharacters(in: .whitespacesAndNewlines)
        var changed = true
        while changed {
            changed = false
            for (open, close) in pairs {
                if result.hasPrefix(open), result.hasSuffix(close),
                   result.count > open.count + close.count {
                    result = String(result.dropFirst(open.count).dropLast(close.count))
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                    changed = true
                    break
                }
            }
        }
        return result
    }

    private static func stripTrailingPunctuation(from text: String) -> String {
        let trailingPunctuation = CharacterSet(charactersIn: "。.！!？?；;：:，,、·~～")
        var result = text.trimmingCharacters(in: .whitespacesAndNewlines)
        while let last = result.unicodeScalars.last, trailingPunctuation.contains(last) {
            result.unicodeScalars.removeLast()
            result = result.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return result
    }

    private static func collapseWhitespace(_ text: String) -> String {
        text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    private static func truncate(_ text: String, maxDisplayWidth: Int) -> String {
        guard displayWidth(of: text) > maxDisplayWidth else {
            return text
        }
        var currentWidth = 0
        var endIndex = text.startIndex
        var lastWordBoundary: String.Index?

        for index in text.indices {
            let character = text[index]
            let charWidth = characterDisplayWidth(character)
            if currentWidth + charWidth > maxDisplayWidth {
                break
            }
            currentWidth += charWidth
            endIndex = text.index(after: index)
            if character.isWhitespace {
                lastWordBoundary = index
            }
        }

        // 若截断点处于纯英文单词中间，尽量回退到前一个空格边界以保持可读性。
        if endIndex < text.endIndex,
           text[endIndex].isASCII, text[endIndex].isLetter,
           let boundary = lastWordBoundary {
            let prefixToBoundary = String(text[..<boundary]).trimmingCharacters(in: .whitespacesAndNewlines)
            if displayWidth(of: prefixToBoundary) >= maxDisplayWidth / 2 {
                return prefixToBoundary
            }
        }

        return String(text[..<endIndex]).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func characterDisplayWidth(_ character: Character) -> Int {
        character.unicodeScalars.allSatisfy(\.isASCII) ? 1 : 2
    }
}
