//
//  MathFormulaRenderer.swift
//  PaperReaderCore
//
//  作用：提供完全离线的纯 Swift LaTeX 数学公式解析器与渲染器（支持行内数学 Unicode 排版与块级公式 SwiftUI AST 结构渲染）。
//  运行：由 ChatPanelView 等视图用于渲染模型回复中的 $$...$$ / \[...\] / $...$ / \(...\) 科学公式。
//  输入：原始 LaTeX 公式字符串或包含行内数学片段的 Markdown 文本。
//  输出：MarkdownMathBlockView（分式、根号、上下标、求和/积分限、矩阵对齐等）与格式化后的行内文本。
//  注意事项：不依赖外部 JS 引擎或网络字体，内置常见希腊字母、算符及结构语法的优雅降级。
//

import AppKit
import SwiftUI

// MARK: - Block LaTeX AST & View

struct MarkdownMathBlockView: View {
    let latex: String
    let tokens: ThemeTokens
    @Environment(\.colorScheme) private var colorScheme

    private var nodes: [LatexNode] {
        LatexParser.parse(latex)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            ScrollView(.horizontal, showsIndicators: false) {
                LatexRowView(nodes: nodes, fontSize: 15, textColor: tokens.textPrimary)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10)
                    .frame(minWidth: 80, alignment: .leading)
            }
            .background(
                tokens.backgroundSecondary.opacity(colorScheme == .dark ? 0.36 : 0.62),
                in: RoundedRectangle(cornerRadius: PaperRadius.sm, style: .continuous)
            )
            .overlay {
                RoundedRectangle(cornerRadius: PaperRadius.sm, style: .continuous)
                    .strokeBorder(tokens.borderSubtle, lineWidth: 1)
            }
        }
        .contextMenu {
            Button("复制 LaTeX 源码") {
                let pb = NSPasteboard.general
                pb.clearContents()
                pb.setString(latex, forType: .string)
            }
            Button("复制可读数学文本") {
                let pb = NSPasteboard.general
                pb.clearContents()
                pb.setString(LatexInlineConverter.convertExpression(latex), forType: .string)
            }
        }
    }
}

private indirect enum LatexNode {
    case text(String, italic: Bool)
    case symbol(String)
    case fraction(numerator: [LatexNode], denominator: [LatexNode])
    case sqrt(index: [LatexNode]?, radicand: [LatexNode])
    case scripted(base: [LatexNode], sup: [LatexNode]?, sub: [LatexNode]?)
    case largeOp(symbol: String, sup: [LatexNode]?, sub: [LatexNode]?)
    case accent(base: [LatexNode], mark: String)
    case matrix(leftDelim: String, rightDelim: String, rows: [[[LatexNode]]])
    case group([LatexNode])
}

private enum LatexParser {
    static func parse(_ source: String) -> [LatexNode] {
        var scanner = LatexScanner(source)
        return parseSequence(&scanner, stopAt: nil)
    }

    private static func parseSequence(_ scanner: inout LatexScanner, stopAt terminators: Set<Character>?) -> [LatexNode] {
        var result: [LatexNode] = []
        while let ch = scanner.peek() {
            if let terminators, terminators.contains(ch) {
                break
            }
            if ch == "}" {
                break
            }
            if ch.isWhitespace {
                scanner.advance()
                if let last = result.last {
                    if case .text(let s, _) = last, s.hasSuffix(" ") {
                        continue
                    }
                    result.append(.symbol(" "))
                }
                continue
            }

            if ch == "^" || ch == "_" {
                let base: [LatexNode] = result.isEmpty ? [] : [result.removeLast()]
                var sup: [LatexNode]?
                var sub: [LatexNode]?
                while let scriptChar = scanner.peek(), scriptChar == "^" || scriptChar == "_" {
                    scanner.advance()
                    let arg = parseSingleArg(&scanner)
                    if scriptChar == "^" {
                        sup = arg
                    } else {
                        sub = arg
                    }
                }
                if case .symbol(let op)? = base.first, isLargeOperator(op) {
                    result.append(.largeOp(symbol: op, sup: sup, sub: sub))
                } else {
                    result.append(.scripted(base: base, sup: sup, sub: sub))
                }
                continue
            }

            if ch == "{" {
                scanner.advance()
                let inner = parseSequence(&scanner, stopAt: nil)
                if scanner.peek() == "}" {
                    scanner.advance()
                }
                result.append(.group(inner))
                continue
            }

            if ch == "\\" {
                let node = parseCommand(&scanner)
                // 检查紧随其后的上下标（例如 \sum_{i=1}^n）
                if let next = scanner.peek(), next == "^" || next == "_" {
                    var sup: [LatexNode]?
                    var sub: [LatexNode]?
                    while let scriptChar = scanner.peek(), scriptChar == "^" || scriptChar == "_" {
                        scanner.advance()
                        let arg = parseSingleArg(&scanner)
                        if scriptChar == "^" { sup = arg } else { sub = arg }
                    }
                    if case .symbol(let op) = node, isLargeOperator(op) {
                        result.append(.largeOp(symbol: op, sup: sup, sub: sub))
                    } else {
                        result.append(.scripted(base: [node], sup: sup, sub: sub))
                    }
                } else {
                    result.append(node)
                }
                continue
            }

            scanner.advance()
            let str = String(ch)
            if ch.isLetter {
                result.append(.text(str, italic: true))
            } else {
                result.append(.text(str, italic: false))
            }
        }
        return result
    }

    private static func parseSingleArg(_ scanner: inout LatexScanner) -> [LatexNode] {
        scanner.skipWhitespace()
        guard let ch = scanner.peek() else { return [] }
        if ch == "{" {
            scanner.advance()
            let nodes = parseSequence(&scanner, stopAt: nil)
            if scanner.peek() == "}" { scanner.advance() }
            return nodes
        }
        if ch == "\\" {
            return [parseCommand(&scanner)]
        }
        scanner.advance()
        let s = String(ch)
        return [.text(s, italic: ch.isLetter)]
    }

    private static func parseCommand(_ scanner: inout LatexScanner) -> LatexNode {
        scanner.advance() // skip '\\'
        guard let first = scanner.peek() else {
            return .symbol("\\")
        }
        if !first.isLetter {
            scanner.advance()
            switch first {
            case "\\": return .symbol("\n")
            case ",", ";", ":", " ": return .symbol(" ")
            case "{", "}", "$", "%", "&", "#", "_": return .symbol(String(first))
            default: return .symbol(String(first))
            }
        }

        let cmd = scanner.readLetters()
        switch cmd {
        case "frac", "dfrac", "tfrac":
            let num = parseSingleArg(&scanner)
            let den = parseSingleArg(&scanner)
            return .fraction(numerator: num, denominator: den)
        case "sqrt":
            scanner.skipWhitespace()
            var indexNodes: [LatexNode]?
            if scanner.peek() == "[" {
                scanner.advance()
                indexNodes = parseSequence(&scanner, stopAt: ["]"])
                if scanner.peek() == "]" { scanner.advance() }
            }
            let rad = parseSingleArg(&scanner)
            return .sqrt(index: indexNodes, radicand: rad)
        case "text", "mathrm", "operatorname":
            scanner.skipWhitespace()
            if scanner.peek() == "{" {
                scanner.advance()
                let raw = scanner.readUntilClosingBrace()
                return .text(raw, italic: false)
            }
            return .text(cmd, italic: false)
        case "mathbf", "boldsymbol", "textbf":
            let arg = parseSingleArg(&scanner)
            return .group(forceNonItalic(arg))
        case "mathcal", "mathbb":
            let arg = parseSingleArg(&scanner)
            return .group(arg.map { node in
                if case .text(let s, _) = node, cmd == "mathbb" {
                    return .symbol(LatexSymbols.blackboard(s))
                }
                return node
            })
        case "hat":
            return .accent(base: parseSingleArg(&scanner), mark: "\u{0302}")
        case "bar", "overline":
            return .accent(base: parseSingleArg(&scanner), mark: "\u{0304}")
        case "vec", "overrightarrow":
            return .accent(base: parseSingleArg(&scanner), mark: "\u{20D7}")
        case "tilde", "widetilde":
            return .accent(base: parseSingleArg(&scanner), mark: "\u{0303}")
        case "dot":
            return .accent(base: parseSingleArg(&scanner), mark: "\u{0307}")
        case "left":
            scanner.skipWhitespace()
            let delim = readDelimiter(&scanner)
            return .symbol(delim)
        case "right":
            scanner.skipWhitespace()
            let delim = readDelimiter(&scanner)
            return .symbol(delim)
        case "begin":
            return parseEnvironment(&scanner)
        default:
            if let sym = LatexSymbols.map[cmd] {
                return .symbol(sym)
            }
            return .text(cmd, italic: false)
        }
    }

    private static func readDelimiter(_ scanner: inout LatexScanner) -> String {
        guard let ch = scanner.peek() else { return "" }
        if ch == "." {
            scanner.advance()
            return ""
        }
        if ch == "\\" {
            scanner.advance()
            if scanner.peek() == "{" { scanner.advance(); return "{" }
            if scanner.peek() == "}" { scanner.advance(); return "}" }
            let cmd = scanner.readLetters()
            return LatexSymbols.map[cmd] ?? ""
        }
        scanner.advance()
        return String(ch)
    }

    private static func parseEnvironment(_ scanner: inout LatexScanner) -> LatexNode {
        scanner.skipWhitespace()
        guard scanner.peek() == "{" else { return .symbol("") }
        scanner.advance()
        let env = scanner.readUntilClosingBrace()
        let rawBody = scanner.readUntilEndEnvironment(env)

        let leftDelim: String
        let rightDelim: String
        switch env {
        case "pmatrix": leftDelim = "("; rightDelim = ")"
        case "bmatrix": leftDelim = "["; rightDelim = "]"
        case "Bmatrix": leftDelim = "{"; rightDelim = "}"
        case "vmatrix": leftDelim = "|"; rightDelim = "|"
        case "cases": leftDelim = "{"; rightDelim = ""
        default: leftDelim = ""; rightDelim = ""
        }

        let rowStrings = rawBody
            .replacingOccurrences(of: "\\\\", with: "\n")
            .split(separator: "\n", omittingEmptySubsequences: false)
            .map(String.init)
            .filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

        let parsedRows: [[[LatexNode]]] = rowStrings.map { rowStr in
            let cellStrings = rowStr.components(separatedBy: "&")
            return cellStrings.map { cell in
                LatexParser.parse(cell.trimmingCharacters(in: .whitespaces))
            }
        }
        return .matrix(leftDelim: leftDelim, rightDelim: rightDelim, rows: parsedRows)
    }

    private static func forceNonItalic(_ nodes: [LatexNode]) -> [LatexNode] {
        nodes.map { node in
            switch node {
            case .text(let s, _): return .text(s, italic: false)
            case .group(let inner): return .group(forceNonItalic(inner))
            default: return node
            }
        }
    }

    private static func isLargeOperator(_ sym: String) -> Bool {
        ["∑", "∏", "∫", "∬", "∮", "⋃", "⋂", "lim", "sup", "inf", "max", "min", "arg max", "arg min"].contains(sym)
    }
}

private struct LatexScanner {
    private let chars: [Character]
    private var index = 0

    init(_ string: String) {
        self.chars = Array(string)
    }

    func peek() -> Character? {
        index < chars.count ? chars[index] : nil
    }

    mutating func advance() {
        if index < chars.count { index += 1 }
    }

    mutating func skipWhitespace() {
        while let ch = peek(), ch.isWhitespace {
            advance()
        }
    }

    mutating func readLetters() -> String {
        var result = ""
        while let ch = peek(), ch.isLetter {
            result.append(ch)
            advance()
        }
        return result
    }

    mutating func readUntilClosingBrace() -> String {
        var depth = 1
        var result = ""
        while let ch = peek() {
            advance()
            if ch == "{" { depth += 1 }
            else if ch == "}" {
                depth -= 1
                if depth == 0 { break }
            }
            result.append(ch)
        }
        return result
    }

    mutating func readUntilEndEnvironment(_ env: String) -> String {
        let marker = "\\end{\(env)}"
        let remaining = String(chars[index...])
        if let range = remaining.range(of: marker) {
            let body = String(remaining[..<range.lowerBound])
            let consumedCount = remaining.distance(from: remaining.startIndex, to: range.upperBound)
            index += consumedCount
            return body
        }
        index = chars.count
        return remaining
    }
}

// MARK: - SwiftUI Render Views

private struct LatexRowView: View {
    let nodes: [LatexNode]
    let fontSize: CGFloat
    let textColor: Color

    var body: some View {
        HStack(alignment: .center, spacing: 1) {
            ForEach(Array(nodes.enumerated()), id: \.offset) { _, node in
                LatexNodeView(node: node, fontSize: fontSize, textColor: textColor)
            }
        }
    }
}

private struct LatexNodeView: View {
    let node: LatexNode
    let fontSize: CGFloat
    let textColor: Color

    var body: some View {
        switch node {
        case .text(let s, let italic):
            let base = Text(s)
                .font(.system(size: fontSize, design: .serif))
                .foregroundStyle(textColor)
            if italic { base.italic() } else { base }

        case .symbol(let sym):
            Text(sym)
                .font(.system(size: fontSize, design: .serif))
                .foregroundStyle(textColor)

        case .group(let inner):
            LatexRowView(nodes: inner, fontSize: fontSize, textColor: textColor)

        case .fraction(let num, let den):
            VStack(spacing: 2) {
                LatexRowView(nodes: num, fontSize: max(10, fontSize * 0.82), textColor: textColor)
                    .padding(.horizontal, 3)
                Rectangle()
                    .fill(textColor.opacity(0.82))
                    .frame(height: 1)
                LatexRowView(nodes: den, fontSize: max(10, fontSize * 0.82), textColor: textColor)
                    .padding(.horizontal, 3)
            }
            .fixedSize()

        case .sqrt(let indexNodes, let radicand):
            HStack(alignment: .center, spacing: 1) {
                if let indexNodes, !indexNodes.isEmpty {
                    LatexRowView(nodes: indexNodes, fontSize: max(9, fontSize * 0.62), textColor: textColor)
                        .offset(y: -fontSize * 0.28)
                }
                Text("√")
                    .font(.system(size: fontSize * 1.12, design: .serif))
                    .foregroundStyle(textColor)
                LatexRowView(nodes: radicand, fontSize: fontSize, textColor: textColor)
                    .padding(.top, 2)
                    .padding(.horizontal, 2)
                    .overlay(alignment: .top) {
                        Rectangle()
                            .fill(textColor.opacity(0.82))
                            .frame(height: 1)
                    }
            }

        case .scripted(let base, let sup, let sub):
            HStack(alignment: .center, spacing: 1) {
                LatexRowView(nodes: base, fontSize: fontSize, textColor: textColor)
                if sup != nil || sub != nil {
                    VStack(alignment: .leading, spacing: 1) {
                        if let sup {
                            LatexRowView(nodes: sup, fontSize: max(9, fontSize * 0.68), textColor: textColor)
                        } else {
                            Spacer().frame(height: max(6, fontSize * 0.45))
                        }
                        if let sub {
                            LatexRowView(nodes: sub, fontSize: max(9, fontSize * 0.68), textColor: textColor)
                        }
                    }
                    .offset(y: sup != nil && sub == nil ? -fontSize * 0.22 : (sub != nil && sup == nil ? fontSize * 0.18 : 0))
                }
            }

        case .largeOp(let sym, let sup, let sub):
            VStack(spacing: 0) {
                if let sup {
                    LatexRowView(nodes: sup, fontSize: max(9, fontSize * 0.65), textColor: textColor)
                }
                Text(sym)
                    .font(.system(size: sym.count == 1 ? fontSize * 1.35 : fontSize, design: .serif))
                    .foregroundStyle(textColor)
                if let sub {
                    LatexRowView(nodes: sub, fontSize: max(9, fontSize * 0.65), textColor: textColor)
                }
            }
            .padding(.horizontal, 2)

        case .accent(let base, let mark):
            let accentText: String = {
                switch mark {
                case "\u{0302}": return "^"
                case "\u{0304}": return "ˉ"
                case "\u{20D7}": return "→"
                case "\u{0307}": return "˙"
                default: return "~"
                }
            }()
            ZStack(alignment: .top) {
                LatexRowView(nodes: base, fontSize: fontSize, textColor: textColor)
                Text(accentText)
                    .font(.system(size: max(9, fontSize * 0.68)))
                    .foregroundStyle(textColor)
                    .offset(y: -fontSize * 0.55)
            }
            .padding(.top, 3)

        case .matrix(let leftDelim, let rightDelim, let rows):
            HStack(alignment: .center, spacing: 4) {
                if !leftDelim.isEmpty {
                    Text(leftDelim)
                        .font(.system(size: max(fontSize, CGFloat(rows.count) * fontSize * 1.15), weight: .ultraLight))
                        .foregroundStyle(textColor)
                }
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                        HStack(alignment: .center, spacing: 10) {
                            ForEach(Array(row.enumerated()), id: \.offset) { _, cell in
                                LatexRowView(nodes: cell, fontSize: fontSize * 0.92, textColor: textColor)
                            }
                        }
                    }
                }
                if !rightDelim.isEmpty {
                    Text(rightDelim)
                        .font(.system(size: max(fontSize, CGFloat(rows.count) * fontSize * 1.15), weight: .ultraLight))
                        .foregroundStyle(textColor)
                }
            }
        }
    }
}

// MARK: - Inline LaTeX -> Readable Mathematical Unicode

public enum LatexInlineConverter {
    private static let symbolCommandRegex = try? NSRegularExpression(pattern: "\\\\([A-Za-z]+)")

    public static func formatMarkdownPreservingLinksAndCode(_ raw: String) -> String {
        guard raw.contains("$") || raw.contains("\\(") else {
            return raw
        }
        var output = ""
        let chars = Array(raw)
        var i = 0
        var backtickFenceLength = 0

        while i < chars.count {
            let ch = chars[i]
            if ch == "`" {
                var run = 0
                while i + run < chars.count, chars[i + run] == "`" {
                    run += 1
                }
                output.append(contentsOf: chars[i..<(i + run)])
                if backtickFenceLength == 0 {
                    backtickFenceLength = run
                } else if backtickFenceLength == run {
                    backtickFenceLength = 0
                }
                i += run
                continue
            }
            if backtickFenceLength == 0 {
                // Skip Markdown link URL destination: ](https://...)
                if ch == "]", i + 1 < chars.count, chars[i + 1] == "(", (i == 0 || chars[i - 1] != "\\") {
                    if let destEnd = findMarkdownLinkDestinationEnd(chars: chars, openParenIndex: i + 1) {
                        output.append(contentsOf: chars[i...destEnd])
                        i = destEnd + 1
                        continue
                    }
                }
                // \( ... \)
                if ch == "\\", i + 1 < chars.count, chars[i + 1] == "(" {
                    if let endRange = findClosing(chars: chars, from: i + 2, pattern: ["\\", ")"]) {
                        let expr = String(chars[(i + 2)..<endRange])
                        output += escapeMarkdownEmphasis(convertExpression(expr))
                        i = endRange + 2
                        continue
                    }
                }
                // $...$ (avoid matching $$ which is handled at block level, and avoid escaped \$)
                if ch == "$", (i == 0 || chars[i - 1] != "\\") {
                    if i + 1 < chars.count, chars[i + 1] == "$" {
                        if let end = findClosingDoubleDollar(chars: chars, from: i + 2) {
                            let expr = String(chars[(i + 2)..<end])
                            output += escapeMarkdownEmphasis(convertExpression(expr))
                            i = end + 2
                            continue
                        }
                    } else if let end = findClosingSingleDollar(chars: chars, from: i + 1) {
                        let expr = String(chars[(i + 1)..<end])
                        output += escapeMarkdownEmphasis(convertExpression(expr))
                        i = end + 1
                        continue
                    }
                }
            }
            output.append(ch)
            i += 1
        }
        return output
    }

    private static func findMarkdownLinkDestinationEnd(chars: [Character], openParenIndex: Int) -> Int? {
        var depth = 0
        var idx = openParenIndex
        while idx < chars.count {
            let ch = chars[idx]
            if ch == "\n" {
                return nil
            }
            if ch == "\\", idx + 1 < chars.count {
                idx += 2
                continue
            }
            if ch == "(" {
                depth += 1
            } else if ch == ")" {
                depth -= 1
                if depth == 0 {
                    return idx
                }
            }
            idx += 1
        }
        return nil
    }

    private static func escapeMarkdownEmphasis(_ text: String) -> String {
        guard text.contains("_") || text.contains("*") || text.contains("~") || text.contains("`") else {
            return text
        }
        var result = ""
        result.reserveCapacity(text.count + 4)
        var escaped = false
        for ch in text {
            if escaped {
                result.append(ch)
                escaped = false
                continue
            }
            if ch == "\\" {
                result.append(ch)
                escaped = true
                continue
            }
            if ch == "_" || ch == "*" || ch == "~" || ch == "`" {
                result.append("\\")
            }
            result.append(ch)
        }
        return result
    }

    public static func convertExpression(_ raw: String) -> String {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        // Simple structural rewrites for readable inline flow
        s = replaceFrac(in: s)
        s = replaceSqrt(in: s)
        for plainCmd in ["text", "textbf", "textit", "textrm", "mathrm", "mathbf", "boldsymbol", "mathcal"] {
            s = replaceSimpleCommand(in: s, command: plainCmd, replacement: { $0 })
        }
        s = replaceSimpleCommand(in: s, command: "hat", replacement: { "\($0)\u{0302}" })
        s = replaceSimpleCommand(in: s, command: "bar", replacement: { "\($0)\u{0304}" })
        s = replaceSimpleCommand(in: s, command: "vec", replacement: { "\($0)\u{20D7}" })
        s = replaceSimpleCommand(in: s, command: "tilde", replacement: { "\($0)\u{0303}" })
        s = replaceSimpleCommand(in: s, command: "dot", replacement: { "\($0)\u{0307}" })

        s = replaceSymbolCommands(in: s)
        s = s.replacingOccurrences(of: "\\left", with: "")
            .replacingOccurrences(of: "\\right", with: "")
            .replacingOccurrences(of: "\\,", with: " ")
            .replacingOccurrences(of: "\\;", with: " ")
            .replacingOccurrences(of: "\\ ", with: " ")

        s = convertScripts(in: s)
        s = s.replacingOccurrences(of: "{", with: "").replacingOccurrences(of: "}", with: "")
        return s
    }

    private static func findClosing(chars: [Character], from start: Int, pattern: [Character]) -> Int? {
        var i = start
        while i + pattern.count - 1 < chars.count {
            if Array(chars[i..<(i + pattern.count)]) == pattern {
                return i
            }
            i += 1
        }
        return nil
    }

    private static func findClosingDoubleDollar(chars: [Character], from start: Int) -> Int? {
        var i = start
        while i + 1 < chars.count {
            if chars[i] == "$" && chars[i + 1] == "$" && chars[i - 1] != "\\" {
                return i
            }
            i += 1
        }
        return nil
    }

    private static func findClosingSingleDollar(chars: [Character], from start: Int) -> Int? {
        guard start < chars.count else { return nil }
        if chars[start].isWhitespace { return nil }
        var i = start
        while i < chars.count {
            if chars[i] == "\n" { return nil }
            if chars[i] == "$", chars[i - 1] != "\\" {
                if i == start || chars[i - 1].isWhitespace {
                    return nil
                }
                if i + 1 < chars.count, chars[i + 1].isASCII && chars[i + 1].isNumber {
                    return nil
                }
                let candidate = String(chars[start..<i])
                if candidate.trimmingCharacters(in: .whitespaces).isEmpty {
                    return nil
                }
                return i
            }
            i += 1
        }
        return nil
    }

    private static func replaceSymbolCommands(in input: String) -> String {
        guard let regex = symbolCommandRegex, input.contains("\\") else {
            return input
        }
        let nsString = input as NSString
        let matches = regex.matches(in: input, range: NSRange(location: 0, length: nsString.length))
        guard !matches.isEmpty else {
            return input
        }
        var output = ""
        var currentLocation = 0
        for match in matches {
            let fullRange = match.range(at: 0)
            let cmdRange = match.range(at: 1)
            if fullRange.location > currentLocation {
                output += nsString.substring(with: NSRange(location: currentLocation, length: fullRange.location - currentLocation))
            }
            let cmd = nsString.substring(with: cmdRange)
            if let replacement = LatexSymbols.map[cmd] {
                output += replacement
            } else {
                output += nsString.substring(with: fullRange)
            }
            currentLocation = fullRange.location + fullRange.length
        }
        if currentLocation < nsString.length {
            output += nsString.substring(from: currentLocation)
        }
        return output
    }

    private static func replaceSqrt(in input: String) -> String {
        var result = input
        let prefix = "\\sqrt"
        var searchStart = result.startIndex
        while searchStart < result.endIndex,
              let range = result.range(of: prefix, range: searchStart..<result.endIndex) {
            let nextIndex = range.upperBound
            if nextIndex < result.endIndex, result[nextIndex].isLetter {
                searchStart = nextIndex
                continue
            }
            var cursor = result[nextIndex...].drop(while: \.isWhitespace)
            var indexText: String?
            if cursor.first == "[" {
                let afterBracket = cursor.dropFirst()
                if let closeIdx = afterBracket.firstIndex(of: "]") {
                    indexText = String(afterBracket[..<closeIdx]).trimmingCharacters(in: .whitespaces)
                    cursor = afterBracket[afterBracket.index(after: closeIdx)...].drop(while: \.isWhitespace)
                }
            }
            guard let (radicand, rest) = readBraceGroup(cursor) else {
                searchStart = nextIndex
                continue
            }
            let formattedIndex = (indexText.flatMap { $0.isEmpty ? nil : convertScripts(in: "^{\($0)}") }) ?? ""
            let replacement = "\(formattedIndex)√(\(radicand))"
            let prefixStr = String(result[..<range.lowerBound])
            let suffixStr = String(rest)
            result = prefixStr + replacement + suffixStr
            let advanceCount = prefixStr.count + replacement.count
            searchStart = result.index(result.startIndex, offsetBy: min(advanceCount, result.count))
        }
        return result
    }

    private static func replaceFrac(in input: String) -> String {
        var result = input
        for cmd in ["\\dfrac", "\\tfrac", "\\frac"] {
            while let range = result.range(of: cmd) {
                let after = result[range.upperBound...].drop(while: \.isWhitespace)
                guard let (num, rest1) = readBraceGroup(after),
                      let (den, rest2) = readBraceGroup(rest1.drop(while: \.isWhitespace)) else {
                    break
                }
                let formatted = "(\(num))/(\(den))"
                result = String(result[..<range.lowerBound]) + formatted + String(rest2)
            }
        }
        return result
    }

    private static func replaceSimpleCommand(
        in input: String,
        command: String,
        replacement: (String) -> String
    ) -> String {
        var result = input
        let prefix = "\\\(command)"
        var searchStart = result.startIndex
        while searchStart < result.endIndex,
              let range = result.range(of: prefix, range: searchStart..<result.endIndex) {
            let nextIndex = range.upperBound
            if nextIndex < result.endIndex, result[nextIndex].isLetter {
                searchStart = nextIndex
                continue
            }
            let after = result[nextIndex...].drop(while: \.isWhitespace)
            guard let (arg, rest) = readBraceGroup(after) else {
                searchStart = nextIndex
                continue
            }
            let prefixStr = String(result[..<range.lowerBound])
            let substituted = replacement(arg)
            let suffixStr = String(rest)
            result = prefixStr + substituted + suffixStr
            let advanceCount = prefixStr.count + substituted.count
            searchStart = result.index(result.startIndex, offsetBy: min(advanceCount, result.count))
        }
        return result
    }

    private static func readBraceGroup(_ slice: Substring) -> (String, Substring)? {
        guard slice.first == "{" else { return nil }
        var depth = 0
        var idx = slice.startIndex
        var contentStart: String.Index?
        while idx < slice.endIndex {
            let ch = slice[idx]
            if ch == "{" {
                if depth == 0 {
                    contentStart = slice.index(after: idx)
                }
                depth += 1
            } else if ch == "}" {
                depth -= 1
                if depth == 0, let contentStart {
                    let inner = String(slice[contentStart..<idx])
                    let rest = slice[slice.index(after: idx)...]
                    return (inner, rest)
                }
            }
            idx = slice.index(after: idx)
        }
        return nil
    }

    private static func convertScripts(in input: String) -> String {
        let supMap: [Character: Character] = [
            "0": "⁰", "1": "¹", "2": "²", "3": "³", "4": "⁴",
            "5": "⁵", "6": "⁶", "7": "⁷", "8": "⁸", "9": "⁹",
            "+": "⁺", "-": "⁻", "=": "⁼", "(": "⁽", ")": "⁾",
            "n": "ⁿ", "i": "ⁱ", "T": "ᵀ", "t": "ᵗ", "*": "⁎"
        ]
        let subMap: [Character: Character] = [
            "0": "₀", "1": "₁", "2": "₂", "3": "₃", "4": "₄",
            "5": "₅", "6": "₆", "7": "₇", "8": "₈", "9": "₉",
            "+": "₊", "-": "₋", "=": "₌", "(": "₍", ")": "₎",
            "a": "ₐ", "e": "ₑ", "h": "ₕ", "i": "ᵢ", "j": "ⱼ",
            "k": "ₖ", "l": "ₗ", "m": "ₘ", "n": "ₙ", "o": "ₒ",
            "p": "ₚ", "r": "ᵣ", "s": "ₛ", "t": "ₜ", "u": "ᵤ",
            "v": "ᵥ", "x": "ₓ"
        ]

        var output = ""
        var i = input.startIndex
        while i < input.endIndex {
            let ch = input[i]
            if ch == "^" || ch == "_" {
                let isSup = ch == "^"
                let map = isSup ? supMap : subMap
                let next = input.index(after: i)
                if next < input.endIndex {
                    if input[next] == "{", let (group, rest) = readBraceGroup(input[next...]) {
                        if group.allSatisfy({ map[$0] != nil }) {
                            output.append(contentsOf: group.compactMap { map[$0] })
                        } else {
                            output += isSup ? "^(\(group))" : "_\(group)"
                        }
                        i = rest.startIndex
                        continue
                    } else {
                        let c = input[next]
                        if let mapped = map[c] {
                            output.append(mapped)
                        } else {
                            output.append(ch)
                            output.append(c)
                        }
                        i = input.index(after: next)
                        continue
                    }
                }
            }
            output.append(ch)
            i = input.index(after: i)
        }
        return output
    }
}

private enum LatexSymbols {
    static let map: [String: String] = [
        // Greek lowercase
        "alpha": "α", "beta": "β", "gamma": "γ", "delta": "δ", "epsilon": "ε",
        "varepsilon": "ε", "zeta": "ζ", "eta": "η", "theta": "θ", "vartheta": "ϑ",
        "iota": "ι", "kappa": "κ", "lambda": "λ", "mu": "μ", "nu": "ν",
        "xi": "ξ", "pi": "π", "rho": "ρ", "sigma": "σ", "tau": "τ",
        "upsilon": "υ", "phi": "φ", "varphi": "ϕ", "chi": "χ", "psi": "ψ", "omega": "ω",
        // Greek uppercase
        "Gamma": "Γ", "Delta": "Δ", "Theta": "Θ", "Lambda": "Λ", "Xi": "Ξ",
        "Pi": "Π", "Sigma": "Σ", "Phi": "Φ", "Psi": "Ψ", "Omega": "Ω",
        // Operators & relations
        "times": "×", "div": "÷", "cdot": "·", "pm": "±", "mp": "∓",
        "leq": "≤", "le": "≤", "geq": "≥", "ge": "≥", "neq": "≠", "ne": "≠",
        "approx": "≈", "equiv": "≡", "sim": "∼", "simeq": "≃", "cong": "≅",
        "propto": "∝", "ll": "≪", "gg": "≫",
        "in": "∈", "notin": "∉", "subset": "⊂", "subseteq": "⊆", "supset": "⊃", "supseteq": "⊇",
        "cup": "∪", "cap": "∩", "setminus": "∖", "emptyset": "∅", "varnothing": "∅",
        "forall": "∀", "exists": "∃", "neg": "¬", "land": "∧", "lor": "∨",
        "to": "→", "rightarrow": "→", "leftarrow": "←", "leftrightarrow": "↔",
        "Rightarrow": "⇒", "Leftarrow": "⇐", "Leftrightarrow": "⇔", "iff": "⇔", "mapsto": "↦",
        "partial": "∂", "nabla": "∇", "infty": "∞", "dots": "…", "cdots": "⋯", "ldots": "…",
        "sum": "∑", "prod": "∏", "int": "∫", "iint": "∬", "oint": "∮",
        "bigcup": "⋃", "bigcap": "⋂",
        "argmax": "arg max", "argmin": "arg min", "lim": "lim", "sup": "sup",
        "inf": "inf", "max": "max", "min": "min", "log": "log", "ln": "ln", "exp": "exp",
        "sin": "sin", "cos": "cos", "tan": "tan", "softmax": "softmax", "relu": "ReLU",
        "langle": "⟨", "rangle": "⟩", "Vert": "‖", "norm": "‖", "quad": "  ", "qquad": "    ",
        "top": "⊤", "bot": "⊥", "perp": "⊥", "parallel": "∥", "ell": "ℓ"
    ]

    static let sortedByLengthDesc: [(String, String)] = map
        .sorted { $0.key.count > $1.key.count }

    static func blackboard(_ s: String) -> String {
        switch s {
        case "R": return "ℝ"
        case "N": return "ℕ"
        case "Z": return "ℤ"
        case "Q": return "ℚ"
        case "C": return "ℂ"
        case "E": return "𝔼"
        case "P": return "ℙ"
        default: return s
        }
    }
}
