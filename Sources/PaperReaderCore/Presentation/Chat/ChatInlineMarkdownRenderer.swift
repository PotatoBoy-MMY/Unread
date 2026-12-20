//
//  ChatInlineMarkdownRenderer.swift
//  PaperReaderCore
//
//  作用：提供对话消息的行内 Markdown 与 LaTeX 数学公式统一解析器及富文本 AttributedString 渲染器，修复中文标点邻接加粗失败、行内公式上下标降级乱码、反引号误包裹数学公式以及行内代码无区分样式等问题。
//  运行：由 ChatPanelView 中的 MarkdownInlineContent 与 MarkdownMessageText 调用，在正文、标题、引用块、列表项与表格单元格中按实际字号与主题动态生成 AttributedString。
//  输入：单块行内 Markdown 文本字符串、基础字号、字重及当前主题配色令牌。
//  输出：结构化的 [InlineMarkdownNode] AST 与可直接交由 SwiftUI Text 渲染的 AttributedString。
//  注意事项：严格区分普通编程标识符与数学表达式。页码及来源链接由消息视图校验并在应用内处理。
//

import Foundation
import SwiftUI

// MARK: - Inline Markdown AST

public enum InlineMarkdownNode: Equatable, Sendable {
    case text(String)
    case strong([InlineMarkdownNode])
    case emphasis([InlineMarkdownNode])
    case strikethrough([InlineMarkdownNode])
    case code(String)
    case math(String)
    case link(label: [InlineMarkdownNode], url: String)
}

// MARK: - Inline Markdown + Math Parser

public enum ChatInlineMarkdownParser {
    public static func parse(_ raw: String) -> [InlineMarkdownNode] {
        let chars = Array(raw)
        let parsed = parseSpan(chars: chars, start: 0, end: chars.count)
        return promoteSingleLetterMathVariablesIfNeeded(mergeAdjacentText(parsed))
    }

    private static func parseSpan(chars: [Character], start: Int, end: Int) -> [InlineMarkdownNode] {
        var nodes: [InlineMarkdownNode] = []
        var buffer = ""
        var i = start

        func flushText() {
            if !buffer.isEmpty {
                nodes.append(.text(buffer))
                buffer = ""
            }
        }

        while i < end {
            let ch = chars[i]

            // 1. Inline math \( ... \) and \[ ... \]
            if ch == "\\", i + 1 < end {
                let next = chars[i + 1]
                if next == "(" {
                    if let close = findPattern(chars: chars, from: i + 2, end: end, pattern: ["\\", ")"]) {
                        let expr = String(chars[(i + 2)..<close]).trimmingCharacters(in: .whitespacesAndNewlines)
                        if !expr.isEmpty {
                            flushText()
                            nodes.append(.math(expr))
                            i = close + 2
                            continue
                        }
                    }
                } else if next == "[" {
                    if let close = findPattern(chars: chars, from: i + 2, end: end, pattern: ["\\", "]"]) {
                        let expr = String(chars[(i + 2)..<close]).trimmingCharacters(in: .whitespacesAndNewlines)
                        if !expr.isEmpty {
                            flushText()
                            nodes.append(.math(expr))
                            i = close + 2
                            continue
                        }
                    }
                } else if isEscapableMarkdownPunctuation(next) {
                    buffer.append(next)
                    i += 2
                    continue
                }
            }

            // 2. Backtick code spans (`...`, ``...``, etc.)
            if ch == "`" {
                var run = 0
                while i + run < end, chars[i + run] == "`" {
                    run += 1
                }
                if let close = findClosingBackticks(chars: chars, from: i + run, end: end, count: run) {
                    var code = String(chars[(i + run)..<close])
                    if code.count >= 2, code.hasPrefix(" "), code.hasSuffix(" "),
                       !code.allSatisfy({ $0 == " " }) {
                        code = String(code.dropFirst().dropLast())
                    }
                    flushText()
                    if run == 1, let mathExpr = extractMathFromBacktickCode(code) {
                        nodes.append(.math(mathExpr))
                    } else {
                        nodes.append(.code(code))
                    }
                    i = close + run
                    continue
                } else {
                    buffer.append(contentsOf: chars[i..<(i + run)])
                    i += run
                    continue
                }
            }

            // 3. Inline math $$...$$ and $...$
            if ch == "$" {
                if i + 1 < end, chars[i + 1] == "$" {
                    if let close = findClosingDoubleDollar(chars: chars, from: i + 2, end: end) {
                        let expr = String(chars[(i + 2)..<close]).trimmingCharacters(in: .whitespacesAndNewlines)
                        if !expr.isEmpty {
                            flushText()
                            nodes.append(.math(expr))
                            i = close + 2
                            continue
                        }
                    }
                } else if let close = findClosingSingleDollar(chars: chars, from: i + 1, end: end) {
                    let expr = String(chars[(i + 1)..<close]).trimmingCharacters(in: .whitespacesAndNewlines)
                    if !expr.isEmpty {
                        flushText()
                        nodes.append(.math(expr))
                        i = close + 1
                        continue
                    }
                }
            }

            // 4. Markdown links [label](url)
            if ch == "[" {
                if let link = parseMarkdownLink(chars: chars, from: i, end: end) {
                    flushText()
                    let labelNodes = parseSpan(chars: chars, start: link.labelStart, end: link.labelEnd)
                    nodes.append(.link(label: labelNodes, url: link.url))
                    i = link.nextIndex
                    continue
                }
            }

            // 5. Bold+Italic ***...***
            if ch == "*", i + 2 < end, chars[i + 1] == "*", chars[i + 2] == "*" {
                if let close = findClosingDelimiter(chars: chars, from: i + 3, end: end, delimiter: ["*", "*", "*"]) {
                    let inner = parseSpan(chars: chars, start: i + 3, end: close)
                    if !inner.isEmpty {
                        flushText()
                        nodes.append(.strong([.emphasis(inner)]))
                        i = close + 3
                        continue
                    }
                }
            }

            // 6. Strong **...** (CJK-punctuation friendly)
            if ch == "*", i + 1 < end, chars[i + 1] == "*" {
                if let close = findClosingDelimiter(chars: chars, from: i + 2, end: end, delimiter: ["*", "*"]) {
                    let inner = parseSpan(chars: chars, start: i + 2, end: close)
                    if !inner.isEmpty {
                        flushText()
                        nodes.append(.strong(inner))
                        i = close + 2
                        continue
                    }
                }
            }

            // 7. Strong __...__ (avoid intraword snake__case)
            if ch == "_", i + 1 < end, chars[i + 1] == "_",
               !isASCIIWordChar(chars, at: i - 1, boundStart: start, boundEnd: end) {
                if let close = findClosingUnderscoreDelimiter(chars: chars, from: i + 2, end: end, count: 2) {
                    let inner = parseSpan(chars: chars, start: i + 2, end: close)
                    if !inner.isEmpty {
                        flushText()
                        nodes.append(.strong(inner))
                        i = close + 2
                        continue
                    }
                }
            }

            // 8. Strikethrough ~~...~~
            if ch == "~", i + 1 < end, chars[i + 1] == "~" {
                if let close = findClosingDelimiter(chars: chars, from: i + 2, end: end, delimiter: ["~", "~"]) {
                    let inner = parseSpan(chars: chars, start: i + 2, end: close)
                    if !inner.isEmpty {
                        flushText()
                        nodes.append(.strikethrough(inner))
                        i = close + 2
                        continue
                    }
                }
            }

            // 9. Italic *...* (must not have whitespace right inside markers, avoiding 2 * 3 * 4)
            if ch == "*", i + 1 < end, !chars[i + 1].isWhitespace, chars[i + 1] != "*" {
                if let close = findClosingSingleAsterisk(chars: chars, from: i + 1, end: end) {
                    let inner = parseSpan(chars: chars, start: i + 1, end: close)
                    if !inner.isEmpty {
                        flushText()
                        nodes.append(.emphasis(inner))
                        i = close + 1
                        continue
                    }
                }
            }

            // 10. Italic _..._ (strict word-boundary guard to protect snake_case_identifiers)
            if ch == "_", i + 1 < end, !chars[i + 1].isWhitespace, chars[i + 1] != "_",
               !isASCIIWordChar(chars, at: i - 1, boundStart: start, boundEnd: end) {
                if let close = findClosingUnderscoreDelimiter(chars: chars, from: i + 1, end: end, count: 1) {
                    let inner = parseSpan(chars: chars, start: i + 1, end: close)
                    if !inner.isEmpty {
                        flushText()
                        nodes.append(.emphasis(inner))
                        i = close + 1
                        continue
                    }
                }
            }

            buffer.append(ch)
            i += 1
        }

        flushText()
        return nodes
    }

    // MARK: - Smart Math-in-Backticks Recovery

    static func extractMathFromBacktickCode(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !trimmed.contains("\n") else { return nil }

        // Exclude obvious programming syntax, CLI commands, URLs, and file paths
        if looksLikeCodeOrPath(trimmed) {
            return nil
        }

        // Case 1: Explicitly wrapped in $...$ or \(...\) inside backticks
        if trimmed.count >= 3, trimmed.hasPrefix("$"), trimmed.hasSuffix("$"), !trimmed.hasPrefix("$$") {
            let inner = String(trimmed.dropFirst().dropLast()).trimmingCharacters(in: .whitespaces)
            if !inner.isEmpty, inner != "...", inner != "expr", inner != "formula", !inner.hasPrefix("...") {
                return inner
            }
            return nil
        }
        if trimmed.count >= 5, trimmed.hasPrefix("\\("), trimmed.hasSuffix("\\)") {
            let inner = String(trimmed.dropFirst(2).dropLast(2)).trimmingCharacters(in: .whitespaces)
            if !inner.isEmpty, inner != "..." {
                return inner
            }
            return nil
        }

        // Case 2: Contains explicit LaTeX math commands
        if containsExplicitLatexCommand(trimmed) {
            return trimmed
        }

        // Case 3: Contains Unicode math symbols or Unicode sub/superscripts
        if containsUnicodeMathCharacter(trimmed) {
            return normalizeShorthandMath(trimmed)
        }

        // Case 4: Contains explicit math optimization/limit operator with subscript (argmax_p, lim_n, etc.)
        if containsMathOperatorWithSubscript(trimmed) {
            return normalizeShorthandMath(trimmed)
        }

        // Case 5: Single-letter variable with subscript (e.g. D_train, L_CE, W_q, d_k, p_0, x_i)
        if isSingleLetterSubscriptVariable(trimmed) {
            return normalizeShorthandMath(trimmed)
        }

        return nil
    }

    static func normalizeShorthandMath(_ raw: String) -> String {
        var s = raw
        // Normalize raw ℓ to \ell so LatexParser treats it consistently as a math symbol
        s = s.replacingOccurrences(of: "ℓ", with: "\\ell ")

        // Convert Unicode superscripts/subscripts into LaTeX scripts so they share identical baseline styling
        s = expandUnicodeScripts(in: s)

        // Normalize argmax / argmin operators
        s = replaceWordPrefix(in: s, word: "argmax", replacement: "\\arg\\max")
        s = replaceWordPrefix(in: s, word: "argmin", replacement: "\\arg\\min")

        // Normalize variable followed immediately by * (e.g. p* = ..., x*, f*(x)) into superscript *
        s = replaceTrailingStarSuperscript(in: s)

        // Wrap unbraced subscripts after '_' (e.g. D_train -> D_{\text{train}}, \ell_eval -> \ell_{\text{eval}}, _p -> _{p})
        s = normalizeUnbracedScripts(in: s)
        return s
    }

    private static func promoteSingleLetterMathVariablesIfNeeded(_ nodes: [InlineMarkdownNode]) -> [InlineMarkdownNode] {
        guard containsMathNode(nodes) else { return nodes }
        return promoteSingleLetterCodes(nodes)
    }

    private static func containsMathNode(_ nodes: [InlineMarkdownNode]) -> Bool {
        for node in nodes {
            switch node {
            case .math:
                return true
            case let .strong(children), let .emphasis(children), let .strikethrough(children), let .link(children, _):
                if containsMathNode(children) { return true }
            case .text, .code:
                break
            }
        }
        return false
    }

    private static func promoteSingleLetterCodes(_ nodes: [InlineMarkdownNode]) -> [InlineMarkdownNode] {
        nodes.map { node in
            switch node {
            case let .code(text):
                if text.count == 1, let ch = text.first, ch.isASCII, ch.isLetter {
                    return .math(text)
                }
                return node
            case let .strong(children):
                return .strong(promoteSingleLetterCodes(children))
            case let .emphasis(children):
                return .emphasis(promoteSingleLetterCodes(children))
            case let .strikethrough(children):
                return .strikethrough(promoteSingleLetterCodes(children))
            case let .link(label, url):
                return .link(label: promoteSingleLetterCodes(label), url: url)
            case .text, .math:
                return node
            }
        }
    }

    private static func looksLikeCodeOrPath(_ s: String) -> Bool {
        let forbiddenSubstrings = [
            "://", "::", "==", "!=", "&&", "||", ":=", "=>", "//", "/*", "*/",
            "~/Library", "/Users/", "/System/", ".swift", ".py", ".js", ".ts", ".json", ".md", ".html", ".pdf",
            "import ", "func ", "def ", "class ", "struct ", "return ", "const ", "let ", "var ", "swift ", "git ", "npm ", "pip "
        ]
        for token in forbiddenSubstrings where s.contains(token) {
            return true
        }
        // Windows path like C:\Users\...
        let chars = Array(s)
        if chars.count >= 3, chars[0].isASCII, chars[0].isLetter, chars[1] == ":", chars[2] == "\\" {
            return true
        }
        // CLI flag like -v or --help
        if s.hasPrefix("--") || (s.hasPrefix("-") && s.count >= 2 && chars[1].isASCII && chars[1].isLetter && !s.contains(" ")) {
            return true
        }
        return false
    }

    private static func containsExplicitLatexCommand(_ s: String) -> Bool {
        guard s.contains("\\") else { return false }
        let chars = Array(s)
        var i = 0
        while i < chars.count {
            if chars[i] == "\\" {
                var j = i + 1
                while j < chars.count, chars[j].isASCII, chars[j].isLetter {
                    j += 1
                }
                if j > i + 1 {
                    let cmd = String(chars[(i + 1)..<j])
                    if cmd.count >= 2 && (
                        LatexSymbols.map[cmd] != nil ||
                        ["frac", "dfrac", "tfrac", "sqrt", "mathbb", "mathcal", "mathscr", "mathfrak",
                         "mathbf", "boldsymbol", "bm", "mathrm", "text", "textbf", "textit", "operatorname",
                         "hat", "widehat", "bar", "overline", "underline", "vec", "tilde", "dot", "ddot",
                         "left", "right", "begin", "binom", "overset", "underset", "underbrace", "overbrace"].contains(cmd)
                    ) {
                        return true
                    }
                }
                i = max(i + 1, j)
                continue
            }
            i += 1
        }
        return false
    }

    private static func containsUnicodeMathCharacter(_ s: String) -> Bool {
        for scalar in s.unicodeScalars {
            let v = scalar.value
            // Greek letters (α-ω, Γ-Ω)
            if (0x0391...0x03A9).contains(v) || (0x03B1...0x03C9).contains(v) {
                return true
            }
            // Mathematical operators (∀..⋿), arrows (←..⇿), superscripts/subscripts (⁰..ₜ), ℓ, ℝ, 𝔼, 𝒫, etc.
            if (0x2070...0x209F).contains(v) ||
               (0x2190...0x21FF).contains(v) ||
               (0x2200...0x22FF).contains(v) ||
               (0x27C0...0x27EF).contains(v) ||
               (0x2A00...0x2AFF).contains(v) ||
               (0x1D400...0x1D7FF).contains(v) {
                return true
            }
            if [0x2113, 0x211D, 0x2115, 0x2124, 0x211A, 0x2102, 0x2119, 0x00B1, 0x00D7, 0x00F7, 0x00B2, 0x00B3, 0x00B9, 0x2032, 0x2033].contains(v) {
                return true
            }
        }
        return false
    }

    private static func containsMathOperatorWithSubscript(_ s: String) -> Bool {
        let markers = ["argmax_", "argmin_", "arg max_", "arg min_", "lim_", "sup_", "inf_"]
        return markers.contains(where: { s.contains($0) })
    }

    private static func isSingleLetterSubscriptVariable(_ s: String) -> Bool {
        let chars = Array(s)
        guard chars.count >= 3, chars.count <= 11 else { return false }
        guard chars[0].isASCII, chars[0].isLetter, chars[1] == "_" else { return false }
        let suffix = chars[2...]
        guard !suffix.isEmpty, suffix.count <= 9 else { return false }
        return suffix.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber) }
    }

    private static func expandUnicodeScripts(in input: String) -> String {
        let supReverse: [Character: Character] = [
            "⁰": "0", "¹": "1", "²": "2", "³": "3", "⁴": "4",
            "⁵": "5", "⁶": "6", "⁷": "7", "⁸": "8", "⁹": "9",
            "⁺": "+", "⁻": "-", "⁼": "=", "⁽": "(", "⁾": ")",
            "ⁿ": "n", "ⁱ": "i", "ᵀ": "T", "ᵗ": "t", "⁎": "*"
        ]
        let subReverse: [Character: Character] = [
            "₀": "0", "₁": "1", "₂": "2", "₃": "3", "₄": "4",
            "₅": "5", "₆": "6", "₇": "7", "₈": "8", "₉": "9",
            "₊": "+", "₋": "-", "₌": "=", "₍": "(", "₎": ")",
            "ₐ": "a", "ₑ": "e", "ₕ": "h", "ᵢ": "i", "ⱼ": "j",
            "ₖ": "k", "ₗ": "l", "ₘ": "m", "ₙ": "n", "ₒ": "o",
            "ₚ": "p", "ᵣ": "r", "ₛ": "s", "ₜ": "t", "ᵤ": "u",
            "ᵥ": "v", "ₓ": "x"
        ]

        let chars = Array(input)
        var output = ""
        var i = 0
        while i < chars.count {
            if supReverse[chars[i]] != nil {
                var group = ""
                while i < chars.count, let mapped = supReverse[chars[i]] {
                    group.append(mapped)
                    i += 1
                }
                output += "^{\(group)}"
                continue
            }
            if subReverse[chars[i]] != nil {
                var group = ""
                while i < chars.count, let mapped = subReverse[chars[i]] {
                    group.append(mapped)
                    i += 1
                }
                output += "_{\(group)}"
                continue
            }
            output.append(chars[i])
            i += 1
        }
        return output
    }

    private static func replaceWordPrefix(in input: String, word: String, replacement: String) -> String {
        let chars = Array(input)
        let target = Array(word)
        var output = ""
        var i = 0
        while i < chars.count {
            if i + target.count <= chars.count,
               Array(chars[i..<(i + target.count)]) == target {
                let prevIsLetter = i > 0 && (chars[i - 1].isLetter || chars[i - 1] == "\\")
                let nextIdx = i + target.count
                let nextIsLetter = nextIdx < chars.count && chars[nextIdx].isLetter
                if !prevIsLetter && !nextIsLetter {
                    output += replacement
                    i = nextIdx
                    continue
                }
            }
            output.append(chars[i])
            i += 1
        }
        return output
    }

    private static func replaceTrailingStarSuperscript(in input: String) -> String {
        let chars = Array(input)
        var output = ""
        var i = 0
        while i < chars.count {
            if chars[i] == "*",
               i > 0,
               chars[i - 1].isLetter || chars[i - 1] == ")" || chars[i - 1] == "}",
               (i == 1 || chars[i - 1] != "^") {
                let nextIsBoundary = (i + 1 == chars.count) ||
                    chars[i + 1].isWhitespace ||
                    ["=", ",", ";", ")", "]", "_", "+" , "-", "∈", "≤", "≥", "≈"].contains(chars[i + 1])
                if nextIsBoundary {
                    output += "^{*}"
                    i += 1
                    continue
                }
            }
            output.append(chars[i])
            i += 1
        }
        return output
    }

    private static func normalizeUnbracedScripts(in input: String) -> String {
        let chars = Array(input)
        var output = ""
        var i = 0
        while i < chars.count {
            let ch = chars[i]
            if (ch == "_" || ch == "^"), (i == 0 || chars[i - 1] != "\\"), i + 1 < chars.count {
                let next = chars[i + 1]
                if next != "{" && next != "\\" && (next.isASCII && (next.isLetter || next.isNumber)) {
                    var j = i + 1
                    while j < chars.count, chars[j].isASCII, (chars[j].isLetter || chars[j].isNumber) {
                        j += 1
                    }
                    let token = String(chars[(i + 1)..<j])
                    if ch == "_", token.count >= 2, token.allSatisfy({ $0.isASCII && $0.isLetter }) {
                        output += "_{\\text{\(token)}}"
                    } else {
                        output += "\(ch){\(token)}"
                    }
                    i = j
                    continue
                }
            }
            output.append(ch)
            i += 1
        }
        return output
    }

    // MARK: - Low-level Scanning Helpers

    private static func isEscapableMarkdownPunctuation(_ ch: Character) -> Bool {
        ["\\", "*", "_", "`", "$", "[", "]", "~", "(", ")", "#", "+", "-", ".", "!"].contains(ch)
    }

    private static func isASCIIWordChar(_ chars: [Character], at index: Int, boundStart: Int, boundEnd: Int) -> Bool {
        guard index >= boundStart, index < boundEnd else { return false }
        let c = chars[index]
        return c.isASCII && (c.isLetter || c.isNumber)
    }

    private static func findPattern(chars: [Character], from start: Int, end: Int, pattern: [Character]) -> Int? {
        var i = start
        while i + pattern.count <= end {
            if Array(chars[i..<(i + pattern.count)]) == pattern {
                return i
            }
            i += 1
        }
        return nil
    }

    private static func findClosingBackticks(chars: [Character], from start: Int, end: Int, count: Int) -> Int? {
        var i = start
        while i < end {
            if chars[i] == "`" {
                var run = 0
                while i + run < end, chars[i + run] == "`" {
                    run += 1
                }
                if run == count {
                    return i
                }
                i += run
                continue
            }
            i += 1
        }
        return nil
    }

    private static func findClosingDoubleDollar(chars: [Character], from start: Int, end: Int) -> Int? {
        var i = start
        while i + 1 < end {
            if chars[i] == "$", chars[i + 1] == "$", chars[i - 1] != "\\" {
                return i
            }
            i += 1
        }
        return nil
    }

    private static func findClosingSingleDollar(chars: [Character], from start: Int, end: Int) -> Int? {
        guard start < end else { return nil }
        if chars[start].isWhitespace { return nil }
        let startsWithDigit = chars[start].isASCII && chars[start].isNumber
        var i = start
        while i < end {
            if chars[i] == "\n" {
                if startsWithDigit || (i + 1 < end && chars[i + 1] == "\n") {
                    return nil
                }
            }
            if chars[i] == "$", chars[i - 1] != "\\" {
                if i == start || chars[i - 1].isWhitespace {
                    return nil
                }
                if i + 1 < end, chars[i + 1].isASCII && chars[i + 1].isNumber {
                    return nil
                }
                let candidate = String(chars[start..<i])
                if candidate.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    return nil
                }
                return i
            }
            i += 1
        }
        return nil
    }

    private static func parseMarkdownLink(
        chars: [Character],
        from openBracket: Int,
        end: Int
    ) -> (labelStart: Int, labelEnd: Int, url: String, nextIndex: Int)? {
        var depth = 0
        var i = openBracket
        var closeBracket: Int?
        while i < end {
            let ch = chars[i]
            if ch == "\\", i + 1 < end {
                i += 2
                continue
            }
            if ch == "`" {
                var run = 0
                while i + run < end, chars[i + run] == "`" { run += 1 }
                if let closeTick = findClosingBackticks(chars: chars, from: i + run, end: end, count: run) {
                    i = closeTick + run
                    continue
                }
                i += run
                continue
            }
            if ch == "[" {
                depth += 1
            } else if ch == "]" {
                depth -= 1
                if depth == 0 {
                    closeBracket = i
                    break
                }
            }
            i += 1
        }
        guard let labelEnd = closeBracket,
              labelEnd + 1 < end,
              chars[labelEnd + 1] == "(" else {
            return nil
        }

        var parenDepth = 0
        var j = labelEnd + 1
        var closeParen: Int?
        while j < end {
            let ch = chars[j]
            if ch == "\n" { return nil }
            if ch == "\\", j + 1 < end {
                j += 2
                continue
            }
            if ch == "(" {
                parenDepth += 1
            } else if ch == ")" {
                parenDepth -= 1
                if parenDepth == 0 {
                    closeParen = j
                    break
                }
            }
            j += 1
        }
        guard let urlEnd = closeParen else { return nil }
        let rawURL = String(chars[(labelEnd + 2)..<urlEnd]).trimmingCharacters(in: .whitespaces)
        guard !rawURL.isEmpty else { return nil }
        return (openBracket + 1, labelEnd, rawURL, urlEnd + 1)
    }

    private static func findClosingDelimiter(
        chars: [Character],
        from start: Int,
        end: Int,
        delimiter: [Character]
    ) -> Int? {
        var i = start
        while i + delimiter.count <= end {
            let ch = chars[i]
            if ch == "\\", i + 1 < end {
                i += 2
                continue
            }
            if ch == "`" {
                var run = 0
                while i + run < end, chars[i + run] == "`" { run += 1 }
                if let closeTick = findClosingBackticks(chars: chars, from: i + run, end: end, count: run) {
                    i = closeTick + run
                    continue
                }
                i += run
                continue
            }
            if ch == "$", (i == start || chars[i - 1] != "\\") {
                if i + 1 < end, chars[i + 1] == "$",
                   let close = findClosingDoubleDollar(chars: chars, from: i + 2, end: end) {
                    i = close + 2
                    continue
                } else if let close = findClosingSingleDollar(chars: chars, from: i + 1, end: end) {
                    i = close + 1
                    continue
                }
            }
            if Array(chars[i..<(i + delimiter.count)]) == delimiter {
                if i > start {
                    return i
                }
            }
            i += 1
        }
        return nil
    }

    private static func findClosingSingleAsterisk(chars: [Character], from start: Int, end: Int) -> Int? {
        var i = start
        while i < end {
            let ch = chars[i]
            if ch == "\\", i + 1 < end {
                i += 2
                continue
            }
            if ch == "`" {
                var run = 0
                while i + run < end, chars[i + run] == "`" { run += 1 }
                if let closeTick = findClosingBackticks(chars: chars, from: i + run, end: end, count: run) {
                    i = closeTick + run
                    continue
                }
                i += run
                continue
            }
            if ch == "$", (i == start || chars[i - 1] != "\\") {
                if let close = findClosingSingleDollar(chars: chars, from: i + 1, end: end) {
                    i = close + 1
                    continue
                }
            }
            if ch == "*" {
                // Skip ** run inside italic
                if i + 1 < end, chars[i + 1] == "*" {
                    i += 2
                    continue
                }
                if i > start, !chars[i - 1].isWhitespace {
                    return i
                }
            }
            i += 1
        }
        return nil
    }

    private static func findClosingUnderscoreDelimiter(
        chars: [Character],
        from start: Int,
        end: Int,
        count: Int
    ) -> Int? {
        let target = Array(repeating: Character("_"), count: count)
        var i = start
        while i + count <= end {
            let ch = chars[i]
            if ch == "\\", i + 1 < end {
                i += 2
                continue
            }
            if ch == "`" {
                var run = 0
                while i + run < end, chars[i + run] == "`" { run += 1 }
                if let closeTick = findClosingBackticks(chars: chars, from: i + run, end: end, count: run) {
                    i = closeTick + run
                    continue
                }
                i += run
                continue
            }
            if ch == "$", (i == start || chars[i - 1] != "\\") {
                if let close = findClosingSingleDollar(chars: chars, from: i + 1, end: end) {
                    i = close + 1
                    continue
                }
            }
            if Array(chars[i..<(i + count)]) == target {
                let afterIsWord = isASCIIWordChar(chars, at: i + count, boundStart: start, boundEnd: end)
                let beforeIsSpace = i > start && chars[i - 1].isWhitespace
                if i > start && !afterIsWord && !(count == 1 && beforeIsSpace) {
                    return i
                }
            }
            i += 1
        }
        return nil
    }

    private static func mergeAdjacentText(_ nodes: [InlineMarkdownNode]) -> [InlineMarkdownNode] {
        var result: [InlineMarkdownNode] = []
        for node in nodes {
            if case .text(let s) = node, case .text(let prev)? = result.last {
                result[result.count - 1] = .text(prev + s)
            } else {
                result.append(node)
            }
        }
        return result
    }
}

// MARK: - Rich AttributedString Builder

public enum ChatInlineMarkdownRenderer {
    private struct StyleContext {
        var baseFontSize: CGFloat
        var baseWeight: Font.Weight
        var isBold: Bool
        var isItalic: Bool
        var isStrikethrough: Bool
        var textColor: Color
        var codeBackgroundColor: Color
        var linkColor: Color
        var activeLink: URL?

        var resolvedFont: Font {
            let weight: Font.Weight = isBold ? .semibold : baseWeight
            let base = Font.system(size: baseFontSize, weight: weight)
            return isItalic ? base.italic() : base
        }
    }

    public static func attributedString(
        from nodes: [InlineMarkdownNode],
        baseFontSize: CGFloat,
        baseWeight: Font.Weight = .regular,
        textColor: Color,
        codeBackgroundColor: Color,
        linkColor: Color
    ) -> AttributedString {
        var output = AttributedString()
        let context = StyleContext(
            baseFontSize: baseFontSize,
            baseWeight: baseWeight,
            isBold: false,
            isItalic: false,
            isStrikethrough: false,
            textColor: textColor,
            codeBackgroundColor: codeBackgroundColor,
            linkColor: linkColor,
            activeLink: nil
        )
        append(nodes, context: context, to: &output)
        return output
    }

    public static func plainText(from nodes: [InlineMarkdownNode]) -> String {
        var result = ""
        for node in nodes {
            switch node {
            case let .text(s):
                result += s
            case let .code(s):
                result += s
            case let .math(expr):
                result += LatexInlineConverter.convertExpression(expr)
            case let .strong(children), let .emphasis(children), let .strikethrough(children), let .link(children, _):
                result += plainText(from: children)
            }
        }
        return result
    }

    private static func append(
        _ nodes: [InlineMarkdownNode],
        context: StyleContext,
        to output: inout AttributedString
    ) {
        for node in nodes {
            switch node {
            case let .text(s):
                var piece = AttributedString(s)
                piece.font = context.resolvedFont
                piece.foregroundColor = context.activeLink != nil ? context.linkColor : context.textColor
                if context.isStrikethrough {
                    piece.strikethroughStyle = .single
                }
                if let url = context.activeLink {
                    piece.link = url
                    piece.underlineStyle = .single
                }
                output += piece

            case let .strong(children):
                var next = context
                next.isBold = true
                append(children, context: next, to: &output)

            case let .emphasis(children):
                var next = context
                next.isItalic = true
                append(children, context: next, to: &output)

            case let .strikethrough(children):
                var next = context
                next.isStrikethrough = true
                append(children, context: next, to: &output)

            case let .code(code):
                var piece = AttributedString(code)
                piece.font = .system(size: max(9.5, context.baseFontSize * 0.90), design: .monospaced)
                piece.foregroundColor = context.activeLink != nil ? context.linkColor : context.textColor
                piece.backgroundColor = context.codeBackgroundColor
                if context.isStrikethrough {
                    piece.strikethroughStyle = .single
                }
                if let url = context.activeLink {
                    piece.link = url
                    piece.underlineStyle = .single
                }
                output += piece

            case let .math(expr):
                let color = context.activeLink != nil ? context.linkColor : context.textColor
                var mathAttr = LatexInlineAttributedRenderer.render(
                    expr,
                    fontSize: context.baseFontSize,
                    textColor: color
                )
                if context.isStrikethrough {
                    mathAttr.strikethroughStyle = .single
                }
                if let url = context.activeLink {
                    mathAttr.link = url
                    mathAttr.underlineStyle = .single
                }
                output += mathAttr

            case let .link(label, rawURL):
                var next = context
                next.activeLink = safeURL(from: rawURL)
                if let url = next.activeLink, url.scheme == "paperreader-citation",
                   let number = url.host.flatMap(Int.init), number > 0,
                   plainText(from: label) == "【S\(number)】" {
                    var citation = AttributedString("\u{202f}S\(number)\u{202f}")
                    citation.font = .system(size: max(10, context.baseFontSize * 0.8), weight: .semibold, design: .rounded)
                    citation.foregroundColor = context.textColor.opacity(0.78)
                    citation.backgroundColor = context.codeBackgroundColor
                    citation.link = url
                    output += citation
                    continue
                }
                append(label, context: next, to: &output)
            }
        }
    }

    private static func safeURL(from raw: String) -> URL? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: trimmed),
              let scheme = url.scheme?.lowercased(),
              ["http", "https", "mailto", "paperreader-page", "paperreader-citation"].contains(scheme) else {
            return nil
        }
        return url
    }
}
