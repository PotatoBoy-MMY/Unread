//
//  MathFormulaRenderer.swift
//  PaperReaderCore
//
//  作用：提供完全离线的纯 Swift LaTeX 数学公式解析器与渲染器，包含完整 AST 解析、块级 SwiftUI 矢量公式排版、行内富文本 AttributedString 渲染以及纯文本可读降级转换。
//  运行：由 ChatPanelView 与 ChatInlineMarkdownRenderer 调用，用于渲染模型回复中的 $$...$$ / \[...\] / $...$ / \(...\) 及环境公式。
//  输入：原始 LaTeX 公式字符串或包含行内数学片段的 Markdown 文本、字体字号与主题配色令牌。
//  输出：MarkdownMathBlockView（多行、align 对齐、自适应括号/根号、分式、上下标、大型算符限、矩阵、大括号注释）、行内富文本 AttributedString 以及可读纯文本。
//  注意事项：优先使用 macOS 系统内置 STIX Two Text 字体族（与正文行高一致），缺失时自动回退至系统衬线字体；不依赖外部 JS 引擎或网络资源。
//

import AppKit
import SwiftUI

// MARK: - Math Typography

enum MathTypography {
    private static let hasSTIXRegular = NSFont(name: "STIXTwoText", size: 13) != nil
    private static let hasSTIXItalic = NSFont(name: "STIXTwoText-Italic", size: 13) != nil
    private static let hasSTIXBold = NSFont(name: "STIXTwoText-Bold", size: 13) != nil
    private static let hasSTIXBoldItalic = NSFont(name: "STIXTwoText-BoldItalic", size: 13) != nil

    static func font(size: CGFloat, style: LatexTextStyle) -> Font {
        let opticalSize = size * 1.04
        switch style {
        case .roman:
            if hasSTIXRegular {
                return .custom("STIXTwoText", size: opticalSize)
            }
            return .system(size: size, design: .serif)
        case .mathItalic:
            if hasSTIXItalic {
                return .custom("STIXTwoText-Italic", size: opticalSize)
            }
            return .system(size: size, design: .serif).italic()
        case .bold:
            if hasSTIXBold {
                return .custom("STIXTwoText-Bold", size: opticalSize)
            }
            return .system(size: size, weight: .semibold, design: .serif)
        case .boldItalic:
            if hasSTIXBoldItalic {
                return .custom("STIXTwoText-BoldItalic", size: opticalSize)
            }
            return .system(size: size, weight: .semibold, design: .serif).italic()
        case .sans:
            return .system(size: size, design: .default)
        case .mono:
            return .system(size: max(9, size * 0.92), design: .monospaced)
        }
    }
}

// MARK: - LaTeX AST

public enum LatexTextStyle: Equatable, Sendable {
    case mathItalic
    case roman
    case bold
    case boldItalic
    case sans
    case mono
}

public enum LatexAccentKind: Equatable, Sendable {
    case hat
    case bar
    case underline
    case vec
    case leftVec
    case tilde
    case dot
    case ddot
    case check
    case breve
}

public enum LatexMatrixStyle: Equatable, Sendable {
    case plain(left: String, right: String)
    case cases
    case aligned
    case gathered
}

public indirect enum LatexNode: Equatable, Sendable {
    case text(String, style: LatexTextStyle)
    case symbol(String)
    case space(CGFloat)
    case fraction(numerator: [LatexNode], denominator: [LatexNode])
    case binom(top: [LatexNode], bottom: [LatexNode])
    case sqrt(index: [LatexNode]?, radicand: [LatexNode])
    case scripted(base: [LatexNode], sup: [LatexNode]?, sub: [LatexNode]?)
    case largeOp(symbol: String, sup: [LatexNode]?, sub: [LatexNode]?, limitsBelowAbove: Bool)
    case accent(base: [LatexNode], kind: LatexAccentKind)
    case overUnder(base: [LatexNode], over: [LatexNode]?, under: [LatexNode]?, isBrace: Bool)
    case delimited(left: String, right: String, content: [LatexNode])
    case boxed([LatexNode])
    case matrix(style: LatexMatrixStyle, rows: [[[LatexNode]]])
    case multiline([[LatexNode]])
    case tag(String)
    case group([LatexNode])
}

// MARK: - Block LaTeX View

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
                LatexRowView(nodes: nodes, fontSize: 15.5, textColor: tokens.textPrimary)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 12)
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

// MARK: - LaTeX Parser

public enum LatexParser {
    public static func parse(_ source: String) -> [LatexNode] {
        let trimmed = source.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        let topLevelRows = splitTopLevelRows(trimmed)
        if topLevelRows.count > 1 {
            let parsedRows = topLevelRows.map { row -> [LatexNode] in
                var scanner = LatexScanner(row)
                return parseSequence(&scanner, stopAt: nil, stopAtRight: false)
            }.filter { !$0.isEmpty }
            if parsedRows.count > 1 {
                return [.multiline(parsedRows)]
            }
            return parsedRows.first ?? []
        }
        var scanner = LatexScanner(trimmed)
        return parseSequence(&scanner, stopAt: nil, stopAtRight: false)
    }

    private static func parseSequence(
        _ scanner: inout LatexScanner,
        stopAt terminators: Set<Character>?,
        stopAtRight: Bool
    ) -> [LatexNode] {
        var result: [LatexNode] = []
        while let ch = scanner.peek() {
            if let terminators, terminators.contains(ch) {
                break
            }
            if stopAtRight, scanner.hasPrefix("\\right"), !scanner.isLetterAfter(offset: 6) {
                break
            }
            if ch.isWhitespace {
                scanner.advance()
                continue
            }

            // Prime characters: ', '', '''
            if ch == "'" {
                var primeCount = 0
                while scanner.peek() == "'" {
                    scanner.advance()
                    primeCount += 1
                }
                let primeSymbol: String
                switch primeCount {
                case 1: primeSymbol = "′"
                case 2: primeSymbol = "″"
                case 3: primeSymbol = "‴"
                default: primeSymbol = String(repeating: "′", count: primeCount)
                }
                let primeNode = LatexNode.symbol(primeSymbol)
                if let next = scanner.peek(), next == "_" || next == "^" {
                    let base: [LatexNode] = result.isEmpty ? [] : [result.removeLast()]
                    var sup: [LatexNode]? = [primeNode]
                    var sub: [LatexNode]?
                    while let scriptChar = scanner.peek(), scriptChar == "^" || scriptChar == "_" {
                        scanner.advance()
                        let arg = parseSingleArg(&scanner)
                        if scriptChar == "^" {
                            sup = (sup ?? []) + arg
                        } else {
                            sub = arg
                        }
                    }
                    result.append(.scripted(base: base, sup: sup, sub: sub))
                } else {
                    result.append(primeNode)
                }
                continue
            }

            if ch == "^" || ch == "_" {
                let baseNode = result.isEmpty ? nil : result.removeLast()
                var sup: [LatexNode]?
                var sub: [LatexNode]?
                parseScripts(&scanner, sup: &sup, sub: &sub)
                if let baseNode {
                    result.append(attachScripts(to: baseNode, sup: sup, sub: sub))
                } else {
                    result.append(.scripted(base: [], sup: sup, sub: sub))
                }
                continue
            }

            if ch == "{" {
                scanner.advance()
                let inner = parseSequence(&scanner, stopAt: ["}"], stopAtRight: false)
                if scanner.peek() == "}" {
                    scanner.advance()
                }
                var node: LatexNode = .group(inner)
                node = consumeTrailingScripts(&scanner, for: node)
                result.append(node)
                continue
            }

            if ch == "~" {
                scanner.advance()
                result.append(.space(0.28))
                continue
            }

            if ch == "\\" {
                if let node = parseCommand(&scanner) {
                    let finalNode = consumeTrailingScripts(&scanner, for: node)
                    result.append(finalNode)
                }
                continue
            }

            scanner.advance()
            if ch.isLetter {
                result.append(.text(String(ch), style: .mathItalic))
            } else if ch == "-" {
                result.append(.symbol("−"))
            } else if ch == "*" {
                result.append(.symbol("*"))
            } else if LatexSymbols.operatorChars.contains(ch) {
                result.append(.symbol(String(ch)))
            } else {
                result.append(.text(String(ch), style: .roman))
            }
        }
        return result
    }

    private static func consumeTrailingScripts(_ scanner: inout LatexScanner, for initialNode: LatexNode) -> LatexNode {
        var node = initialNode
        // Consume optional \limits or \nolimits before scripts
        while true {
            let saved = scanner.save()
            scanner.skipWhitespace()
            if scanner.hasPrefix("\\limits"), !scanner.isLetterAfter(offset: 7) {
                scanner.advance(by: 7)
                node = applyingLimitsMode(to: node, limitsBelowAbove: true)
            } else if scanner.hasPrefix("\\nolimits"), !scanner.isLetterAfter(offset: 9) {
                scanner.advance(by: 9)
                node = applyingLimitsMode(to: node, limitsBelowAbove: false)
            } else {
                scanner.restore(saved)
                break
            }
        }

        // Check for trailing primes followed by scripts, or direct scripts
        let savedBeforeScripts = scanner.save()
        scanner.skipWhitespace()
        if let next = scanner.peek(), next == "^" || next == "_" {
            var sup: [LatexNode]?
            var sub: [LatexNode]?
            parseScripts(&scanner, sup: &sup, sub: &sub)
            return attachScripts(to: node, sup: sup, sub: sub)
        }
        scanner.restore(savedBeforeScripts)
        return node
    }

    private static func parseScripts(
        _ scanner: inout LatexScanner,
        sup: inout [LatexNode]?,
        sub: inout [LatexNode]?
    ) {
        while true {
            let saved = scanner.save()
            scanner.skipWhitespace()
            guard let scriptChar = scanner.peek(), scriptChar == "^" || scriptChar == "_" else {
                scanner.restore(saved)
                break
            }
            scanner.advance()
            let arg = parseSingleArg(&scanner)
            if scriptChar == "^" {
                sup = arg
            } else {
                sub = arg
            }
        }
    }

    private static func applyingLimitsMode(to node: LatexNode, limitsBelowAbove: Bool) -> LatexNode {
        switch node {
        case let .largeOp(sym, sup, sub, _):
            return .largeOp(symbol: sym, sup: sup, sub: sub, limitsBelowAbove: limitsBelowAbove)
        case let .symbol(sym) where isLargeOperator(sym):
            return .largeOp(symbol: sym, sup: nil, sub: nil, limitsBelowAbove: limitsBelowAbove)
        case let .text(sym, .roman) where isLargeOperator(sym):
            return .largeOp(symbol: sym, sup: nil, sub: nil, limitsBelowAbove: limitsBelowAbove)
        default:
            return node
        }
    }

    private static func attachScripts(to node: LatexNode, sup: [LatexNode]?, sub: [LatexNode]?) -> LatexNode {
        switch node {
        case let .largeOp(sym, existingSup, existingSub, limitsBelowAbove):
            return .largeOp(
                symbol: sym,
                sup: sup ?? existingSup,
                sub: sub ?? existingSub,
                limitsBelowAbove: limitsBelowAbove
            )
        case let .symbol(sym) where isLargeOperator(sym):
            return .largeOp(
                symbol: sym,
                sup: sup,
                sub: sub,
                limitsBelowAbove: isLimitsByDefault(sym)
            )
        case let .text(sym, .roman) where isLargeOperator(sym):
            return .largeOp(
                symbol: sym,
                sup: sup,
                sub: sub,
                limitsBelowAbove: isLimitsByDefault(sym)
            )
        case let .overUnder(base, existingOver, existingUnder, isBrace) where isBrace:
            return .overUnder(
                base: base,
                over: sup ?? existingOver,
                under: sub ?? existingUnder,
                isBrace: true
            )
        case let .scripted(base, existingSup, existingSub):
            return .scripted(
                base: base,
                sup: sup ?? existingSup,
                sub: sub ?? existingSub
            )
        default:
            return .scripted(base: [node], sup: sup, sub: sub)
        }
    }

    private static func parseSingleArg(_ scanner: inout LatexScanner) -> [LatexNode] {
        scanner.skipWhitespace()
        guard let ch = scanner.peek() else { return [] }
        if ch == "{" {
            scanner.advance()
            let nodes = parseSequence(&scanner, stopAt: ["}"], stopAtRight: false)
            if scanner.peek() == "}" { scanner.advance() }
            return nodes
        }
        if ch == "\\" {
            if let cmdNode = parseCommand(&scanner) {
                return [cmdNode]
            }
            return []
        }
        scanner.advance()
        if ch.isLetter {
            return [.text(String(ch), style: .mathItalic)]
        }
        if ch == "-" {
            return [.symbol("−")]
        }
        if LatexSymbols.operatorChars.contains(ch) {
            return [.symbol(String(ch))]
        }
        return [.text(String(ch), style: .roman)]
    }

    private static func parseCommand(_ scanner: inout LatexScanner) -> LatexNode? {
        scanner.advance() // skip '\\'
        guard let first = scanner.peek() else {
            return .symbol("\\")
        }
        if !first.isLetter {
            scanner.advance()
            switch first {
            case "\\":
                // Skip optional spacing argument like \\[4pt]
                let saved = scanner.save()
                scanner.skipWhitespace()
                if scanner.peek() == "[" {
                    scanner.advance()
                    _ = scanner.readUntil(closing: "]")
                } else {
                    scanner.restore(saved)
                }
                return .space(0.4)
            case ",": return .space(0.16)
            case ":": return .space(0.22)
            case ";": return .space(0.28)
            case "!": return nil
            case " ": return .space(0.28)
            case "|": return .symbol("‖")
            case "{", "}", "$", "%", "&", "#", "_":
                return .text(String(first), style: .roman)
            default:
                return .symbol(String(first))
            }
        }

        let cmd = scanner.readLetters()
        switch cmd {
        // Style hints & no-op directives
        case "displaystyle", "textstyle", "scriptstyle", "scriptscriptstyle",
             "nonumber", "notag", "allowbreak", "linebreak", "newline", "limits", "nolimits":
            return nil

        // Metadata commands with one argument to discard
        case "label", "color", "phantom", "hphantom", "vphantom":
            scanner.skipWhitespace()
            if scanner.peek() == "{" {
                scanner.advance()
                _ = scanner.readUntilClosingBrace()
            }
            return (cmd == "phantom" || cmd == "hphantom") ? .space(0.35) : nil

        case "textcolor":
            scanner.skipWhitespace()
            if scanner.peek() == "{" {
                scanner.advance()
                _ = scanner.readUntilClosingBrace()
            }
            return .group(parseSingleArg(&scanner))

        case "hspace", "vspace":
            if scanner.peek() == "*" { scanner.advance() }
            scanner.skipWhitespace()
            if scanner.peek() == "{" {
                scanner.advance()
                _ = scanner.readUntilClosingBrace()
            }
            return cmd == "hspace" ? .space(0.5) : nil

        case "quad":
            return .space(1.0)
        case "qquad":
            return .space(2.0)

        case "tag":
            var starred = false
            if scanner.peek() == "*" {
                scanner.advance()
                starred = true
            }
            scanner.skipWhitespace()
            if scanner.peek() == "{" {
                scanner.advance()
                let label = scanner.readUntilClosingBrace().trimmingCharacters(in: .whitespaces)
                return .tag(starred ? label : "(\(label))")
            }
            return nil

        case "frac", "dfrac", "tfrac", "cfrac":
            let num = parseSingleArg(&scanner)
            let den = parseSingleArg(&scanner)
            return .fraction(numerator: num, denominator: den)

        case "binom", "dbinom", "tbinom":
            let top = parseSingleArg(&scanner)
            let bottom = parseSingleArg(&scanner)
            return .binom(top: top, bottom: bottom)

        case "sqrt":
            scanner.skipWhitespace()
            var indexNodes: [LatexNode]?
            if scanner.peek() == "[" {
                scanner.advance()
                indexNodes = parseSequence(&scanner, stopAt: ["]"], stopAtRight: false)
                if scanner.peek() == "]" { scanner.advance() }
            }
            let rad = parseSingleArg(&scanner)
            return .sqrt(index: indexNodes, radicand: rad)

        case "overset", "stackrel":
            let top = parseSingleArg(&scanner)
            let base = parseSingleArg(&scanner)
            return .overUnder(base: base, over: top, under: nil, isBrace: false)

        case "underset":
            let bot = parseSingleArg(&scanner)
            let base = parseSingleArg(&scanner)
            return .overUnder(base: base, over: nil, under: bot, isBrace: false)

        case "overbrace":
            let base = parseSingleArg(&scanner)
            return .overUnder(base: base, over: nil, under: nil, isBrace: true)

        case "underbrace":
            let base = parseSingleArg(&scanner)
            return .overUnder(base: base, over: nil, under: nil, isBrace: true)

        case "boxed":
            return .boxed(parseSingleArg(&scanner))

        case "operatorname":
            var hasStar = false
            if scanner.peek() == "*" {
                scanner.advance()
                hasStar = true
            }
            scanner.skipWhitespace()
            if scanner.peek() == "{" {
                scanner.advance()
                let rawName = unescapePlainLatexText(scanner.readUntilClosingBrace())
                let normalized = rawName.trimmingCharacters(in: .whitespaces)
                if hasStar || isLargeOperator(normalized) {
                    return .largeOp(symbol: normalized, sup: nil, sub: nil, limitsBelowAbove: true)
                }
                return .text(normalized, style: .roman)
            }
            return nil

        case "arg":
            // Merge \arg\max and \arg\min into a single large operator
            let saved = scanner.save()
            scanner.skipWhitespace()
            if scanner.hasPrefix("\\,") { scanner.advance(by: 2); scanner.skipWhitespace() }
            if scanner.hasPrefix("\\max"), !scanner.isLetterAfter(offset: 4) {
                scanner.advance(by: 4)
                return .largeOp(symbol: "arg max", sup: nil, sub: nil, limitsBelowAbove: true)
            }
            if scanner.hasPrefix("\\min"), !scanner.isLetterAfter(offset: 4) {
                scanner.advance(by: 4)
                return .largeOp(symbol: "arg min", sup: nil, sub: nil, limitsBelowAbove: true)
            }
            scanner.restore(saved)
            return .text("arg", style: .roman)

        case "text", "textrm", "mbox", "hbox":
            scanner.skipWhitespace()
            if scanner.peek() == "{" {
                scanner.advance()
                let raw = unescapePlainLatexText(scanner.readUntilClosingBrace())
                return .text(raw, style: .roman)
            }
            return nil

        case "mathrm", "rm":
            return .group(restyleNodes(parseSingleArg(&scanner), to: .roman))

        case "mathbf", "textbf", "bf":
            return .group(restyleNodes(parseSingleArg(&scanner), to: .bold))

        case "boldsymbol", "bm":
            return .group(restyleNodes(parseSingleArg(&scanner), to: .boldItalic))

        case "mathit", "textit", "it", "emph":
            return .group(restyleNodes(parseSingleArg(&scanner), to: .mathItalic))

        case "mathsf", "textsf":
            return .group(restyleNodes(parseSingleArg(&scanner), to: .sans))

        case "mathtt", "texttt":
            return .group(restyleNodes(parseSingleArg(&scanner), to: .mono))

        case "mathbb":
            let arg = parseSingleArg(&scanner)
            return .group(mapTextNodes(arg, transform: LatexSymbols.blackboard))

        case "mathcal", "mathscr":
            let arg = parseSingleArg(&scanner)
            return .group(mapTextNodes(arg, transform: LatexSymbols.calligraphic))

        case "mathfrak":
            let arg = parseSingleArg(&scanner)
            return .group(mapTextNodes(arg, transform: LatexSymbols.fraktur))

        case "hat", "widehat":
            return .accent(base: parseSingleArg(&scanner), kind: .hat)
        case "bar", "overline":
            return .accent(base: parseSingleArg(&scanner), kind: .bar)
        case "underline":
            return .accent(base: parseSingleArg(&scanner), kind: .underline)
        case "vec", "overrightarrow":
            return .accent(base: parseSingleArg(&scanner), kind: .vec)
        case "overleftarrow":
            return .accent(base: parseSingleArg(&scanner), kind: .leftVec)
        case "tilde", "widetilde":
            return .accent(base: parseSingleArg(&scanner), kind: .tilde)
        case "dot":
            return .accent(base: parseSingleArg(&scanner), kind: .dot)
        case "ddot":
            return .accent(base: parseSingleArg(&scanner), kind: .ddot)
        case "check":
            return .accent(base: parseSingleArg(&scanner), kind: .check)
        case "breve":
            return .accent(base: parseSingleArg(&scanner), kind: .breve)

        case "not":
            scanner.skipWhitespace()
            if scanner.peek() == "=" { scanner.advance(); return .symbol("≠") }
            if scanner.peek() == "<" { scanner.advance(); return .symbol("≮") }
            if scanner.peek() == ">" { scanner.advance(); return .symbol("≯") }
            if scanner.peek() == "\\" {
                let saved = scanner.save()
                scanner.advance()
                let nextCmd = scanner.readLetters()
                if let negated = LatexSymbols.negatedMap[nextCmd] {
                    return .symbol(negated)
                }
                scanner.restore(saved)
            }
            return .symbol("¬")

        case "left":
            scanner.skipWhitespace()
            let leftDelim = readDelimiter(&scanner)
            let inner = parseSequence(&scanner, stopAt: nil, stopAtRight: true)
            var rightDelim = ""
            if scanner.hasPrefix("\\right"), !scanner.isLetterAfter(offset: 6) {
                scanner.advance(by: 6)
                scanner.skipWhitespace()
                rightDelim = readDelimiter(&scanner)
            }
            return .delimited(left: leftDelim, right: rightDelim, content: inner)

        case "right":
            scanner.skipWhitespace()
            let delim = readDelimiter(&scanner)
            return delim.isEmpty ? nil : .symbol(delim)

        case "big", "Big", "bigg", "Bigg",
             "bigl", "bigr", "Bigl", "Bigr", "biggl", "biggr", "Biggl", "Biggr",
             "bigm", "Bigm", "biggm", "Biggm":
            scanner.skipWhitespace()
            let delim = readDelimiter(&scanner)
            return delim.isEmpty ? nil : .symbol(delim)

        case "begin":
            return parseEnvironment(&scanner)

        case "end":
            scanner.skipWhitespace()
            if scanner.peek() == "{" {
                scanner.advance()
                _ = scanner.readUntilClosingBrace()
            }
            return nil

        default:
            if let sym = LatexSymbols.map[cmd] {
                if isLargeOperator(sym) {
                    return .largeOp(symbol: sym, sup: nil, sub: nil, limitsBelowAbove: isLimitsByDefault(sym))
                }
                if LatexSymbols.romanFunctions.contains(cmd) {
                    return .text(sym, style: .roman)
                }
                return .symbol(sym)
            }
            return .text(cmd, style: .roman)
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
            if scanner.peek() == "|" { scanner.advance(); return "‖" }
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
        let env = scanner.readUntilClosingBrace().trimmingCharacters(in: .whitespaces)

        // Consume array/alignedat column specification
        if env == "array" || env == "alignedat" {
            scanner.skipWhitespace()
            if scanner.peek() == "[" {
                scanner.advance()
                _ = scanner.readUntil(closing: "]")
                scanner.skipWhitespace()
            }
            if scanner.peek() == "{" {
                scanner.advance()
                _ = scanner.readUntilClosingBrace()
            }
        }

        let rawBody = scanner.readUntilEndEnvironment(env)
        let style: LatexMatrixStyle
        switch env {
        case "pmatrix":
            style = .plain(left: "(", right: ")")
        case "bmatrix":
            style = .plain(left: "[", right: "]")
        case "Bmatrix":
            style = .plain(left: "{", right: "}")
        case "vmatrix":
            style = .plain(left: "|", right: "|")
        case "Vmatrix":
            style = .plain(left: "‖", right: "‖")
        case "cases", "dcases", "rcases":
            style = .cases
        case "align", "align*", "aligned", "alignedat", "flalign", "flalign*", "eqnarray", "eqnarray*", "split":
            style = .aligned
        case "gather", "gather*", "gathered", "multline", "multline*", "equation", "equation*":
            style = .gathered
        default:
            style = .plain(left: "", right: "")
        }

        let rowStrings = splitTopLevelRows(rawBody)
            .filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

        let parsedRows: [[[LatexNode]]] = rowStrings.map { rowStr in
            let cellStrings = splitTopLevelCells(rowStr)
            return cellStrings.map { cell in
                var cellScanner = LatexScanner(cell.trimmingCharacters(in: .whitespacesAndNewlines))
                return parseSequence(&cellScanner, stopAt: nil, stopAtRight: false)
            }
        }
        return .matrix(style: style, rows: parsedRows)
    }

    private static func splitTopLevelRows(_ source: String) -> [String] {
        let chars = Array(source)
        var rows: [String] = []
        var current = ""
        var i = 0
        var envDepth = 0
        var braceDepth = 0

        while i < chars.count {
            if chars[i] == "{" && (i == 0 || chars[i - 1] != "\\") {
                braceDepth += 1
                current.append(chars[i])
                i += 1
                continue
            }
            if chars[i] == "}" && (i == 0 || chars[i - 1] != "\\") {
                braceDepth = max(0, braceDepth - 1)
                current.append(chars[i])
                i += 1
                continue
            }
            if chars[i] == "\\" {
                if matchWord(chars, at: i, word: "\\begin{") {
                    envDepth += 1
                    current.append(contentsOf: chars[i..<(i + 7)])
                    i += 7
                    continue
                }
                if matchWord(chars, at: i, word: "\\end{") {
                    envDepth = max(0, envDepth - 1)
                    current.append(contentsOf: chars[i..<(i + 5)])
                    i += 5
                    continue
                }
                if i + 1 < chars.count, chars[i + 1] == "\\", envDepth == 0, braceDepth == 0 {
                    rows.append(current)
                    current = ""
                    i += 2
                    // Skip optional [4pt] spacing right after \\
                    var j = i
                    while j < chars.count, chars[j] == " " || chars[j] == "\t" { j += 1 }
                    if j < chars.count, chars[j] == "[" {
                        var k = j + 1
                        while k < chars.count, chars[k] != "]" { k += 1 }
                        if k < chars.count, chars[k] == "]" {
                            i = k + 1
                        }
                    }
                    continue
                }
            }
            current.append(chars[i])
            i += 1
        }
        rows.append(current)
        return rows
    }

    private static func splitTopLevelCells(_ row: String) -> [String] {
        let chars = Array(row)
        var cells: [String] = []
        var current = ""
        var i = 0
        var envDepth = 0
        var braceDepth = 0

        while i < chars.count {
            if chars[i] == "\\" {
                if matchWord(chars, at: i, word: "\\begin{") {
                    envDepth += 1
                    current.append(contentsOf: chars[i..<(i + 7)])
                    i += 7
                    continue
                }
                if matchWord(chars, at: i, word: "\\end{") {
                    envDepth = max(0, envDepth - 1)
                    current.append(contentsOf: chars[i..<(i + 5)])
                    i += 5
                    continue
                }
                if i + 1 < chars.count {
                    current.append(chars[i])
                    current.append(chars[i + 1])
                    i += 2
                    continue
                }
            }
            if chars[i] == "{" {
                braceDepth += 1
            } else if chars[i] == "}" {
                braceDepth = max(0, braceDepth - 1)
            } else if chars[i] == "&", envDepth == 0, braceDepth == 0 {
                cells.append(current)
                current = ""
                i += 1
                continue
            }
            current.append(chars[i])
            i += 1
        }
        cells.append(current)
        return cells
    }

    private static func matchWord(_ chars: [Character], at index: Int, word: String) -> Bool {
        let target = Array(word)
        guard index + target.count <= chars.count else { return false }
        for offset in 0..<target.count where chars[index + offset] != target[offset] {
            return false
        }
        return true
    }

    private static func unescapePlainLatexText(_ raw: String) -> String {
        var output = ""
        let chars = Array(raw)
        var i = 0
        while i < chars.count {
            if chars[i] == "\\", i + 1 < chars.count {
                let next = chars[i + 1]
                if ["%", "_", "&", "#", "$", "{", "}", " "].contains(next) {
                    output.append(next)
                    i += 2
                    continue
                }
                if next == "," || next == ";" || next == ":" {
                    output.append(" ")
                    i += 2
                    continue
                }
            }
            output.append(chars[i])
            i += 1
        }
        return output
    }

    private static func restyleNodes(_ nodes: [LatexNode], to style: LatexTextStyle) -> [LatexNode] {
        nodes.map { node in
            switch node {
            case .text(let s, _):
                return .text(s, style: style)
            case .group(let inner):
                return .group(restyleNodes(inner, to: style))
            default:
                return node
            }
        }
    }

    private static func mapTextNodes(_ nodes: [LatexNode], transform: (String) -> String) -> [LatexNode] {
        nodes.map { node in
            switch node {
            case .text(let s, _):
                return .symbol(transform(s))
            case .group(let inner):
                return .group(mapTextNodes(inner, transform: transform))
            default:
                return node
            }
        }
    }

    private static func isLargeOperator(_ sym: String) -> Bool {
        [
            "∑", "∏", "∐", "∫", "∬", "∭", "∮", "⋃", "⋂", "⋁", "⋀", "⨁", "⨂", "⨀", "⨆",
            "lim", "lim sup", "lim inf", "sup", "inf", "max", "min", "arg max", "arg min",
            "argmax", "argmin", "Pr", "det"
        ].contains(sym)
    }

    private static func isLimitsByDefault(_ sym: String) -> Bool {
        !["∫", "∬", "∭", "∮"].contains(sym)
    }
}

private struct LatexScanner {
    private let chars: [Character]
    private var index = 0

    init(_ string: String) {
        self.chars = Array(string)
    }

    func save() -> Int { index }

    mutating func restore(_ saved: Int) { index = saved }

    func peek(offset: Int = 0) -> Character? {
        let target = index + offset
        return target < chars.count ? chars[target] : nil
    }

    mutating func advance(by count: Int = 1) {
        index = min(chars.count, index + count)
    }

    func hasPrefix(_ prefix: String) -> Bool {
        let target = Array(prefix)
        guard index + target.count <= chars.count else { return false }
        for i in 0..<target.count where chars[index + i] != target[i] {
            return false
        }
        return true
    }

    func isLetterAfter(offset: Int) -> Bool {
        guard let ch = peek(offset: offset) else { return false }
        return ch.isLetter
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

    mutating func readUntil(closing: Character) -> String {
        var result = ""
        while let ch = peek() {
            advance()
            if ch == closing { break }
            result.append(ch)
        }
        return result
    }

    mutating func readUntilClosingBrace() -> String {
        var depth = 1
        var result = ""
        while let ch = peek() {
            advance()
            if ch == "\\", let next = peek() {
                result.append(ch)
                result.append(next)
                advance()
                continue
            }
            if ch == "{" {
                depth += 1
            } else if ch == "}" {
                depth -= 1
                if depth == 0 { break }
            }
            result.append(ch)
        }
        return result
    }

    mutating func readUntilEndEnvironment(_ env: String) -> String {
        let beginMarker = "\\begin{\(env)}"
        let endMarker = "\\end{\(env)}"
        var depth = 1
        var result = ""
        while index < chars.count {
            if hasPrefix(beginMarker) {
                depth += 1
                result += beginMarker
                advance(by: beginMarker.count)
                continue
            }
            if hasPrefix(endMarker) {
                depth -= 1
                advance(by: endMarker.count)
                if depth == 0 {
                    return result
                }
                result += endMarker
                continue
            }
            result.append(chars[index])
            index += 1
        }
        return result
    }
}

// MARK: - Block SwiftUI Vector Shapes

private struct MathDelimiterShape: Shape {
    let delimiter: String

    func path(in rect: CGRect) -> Path {
        var path = Path()
        let w = rect.width
        let h = rect.height
        let insetY: CGFloat = 1
        let top = rect.minY + insetY
        let bottom = rect.maxY - insetY
        let midY = rect.midY

        switch delimiter {
        case "(":
            path.move(to: CGPoint(x: rect.maxX - 1, y: top))
            path.addQuadCurve(
                to: CGPoint(x: rect.maxX - 1, y: bottom),
                control: CGPoint(x: rect.minX - w * 0.15, y: midY)
            )
        case ")":
            path.move(to: CGPoint(x: rect.minX + 1, y: top))
            path.addQuadCurve(
                to: CGPoint(x: rect.minX + 1, y: bottom),
                control: CGPoint(x: rect.maxX + w * 0.15, y: midY)
            )
        case "[":
            path.move(to: CGPoint(x: rect.maxX - 1, y: top))
            path.addLine(to: CGPoint(x: rect.minX + 2, y: top))
            path.addLine(to: CGPoint(x: rect.minX + 2, y: bottom))
            path.addLine(to: CGPoint(x: rect.maxX - 1, y: bottom))
        case "]":
            path.move(to: CGPoint(x: rect.minX + 1, y: top))
            path.addLine(to: CGPoint(x: rect.maxX - 2, y: top))
            path.addLine(to: CGPoint(x: rect.maxX - 2, y: bottom))
            path.addLine(to: CGPoint(x: rect.minX + 1, y: bottom))
        case "{":
            let midX = rect.midX
            let tipX = rect.minX + 1
            let endX = rect.maxX - 1
            let r = min(w * 0.45, h * 0.16)
            path.move(to: CGPoint(x: endX, y: top))
            path.addQuadCurve(to: CGPoint(x: midX, y: top + r), control: CGPoint(x: midX, y: top))
            path.addLine(to: CGPoint(x: midX, y: midY - r))
            path.addQuadCurve(to: CGPoint(x: tipX, y: midY), control: CGPoint(x: midX, y: midY))
            path.addQuadCurve(to: CGPoint(x: midX, y: midY + r), control: CGPoint(x: midX, y: midY))
            path.addLine(to: CGPoint(x: midX, y: bottom - r))
            path.addQuadCurve(to: CGPoint(x: endX, y: bottom), control: CGPoint(x: midX, y: bottom))
        case "}":
            let midX = rect.midX
            let tipX = rect.maxX - 1
            let endX = rect.minX + 1
            let r = min(w * 0.45, h * 0.16)
            path.move(to: CGPoint(x: endX, y: top))
            path.addQuadCurve(to: CGPoint(x: midX, y: top + r), control: CGPoint(x: midX, y: top))
            path.addLine(to: CGPoint(x: midX, y: midY - r))
            path.addQuadCurve(to: CGPoint(x: tipX, y: midY), control: CGPoint(x: midX, y: midY))
            path.addQuadCurve(to: CGPoint(x: midX, y: midY + r), control: CGPoint(x: midX, y: midY))
            path.addLine(to: CGPoint(x: midX, y: bottom - r))
            path.addQuadCurve(to: CGPoint(x: endX, y: bottom), control: CGPoint(x: midX, y: bottom))
        case "|":
            path.move(to: CGPoint(x: rect.midX, y: top))
            path.addLine(to: CGPoint(x: rect.midX, y: bottom))
        case "‖":
            let gap = max(2.2, w * 0.28)
            path.move(to: CGPoint(x: rect.midX - gap / 2, y: top))
            path.addLine(to: CGPoint(x: rect.midX - gap / 2, y: bottom))
            path.move(to: CGPoint(x: rect.midX + gap / 2, y: top))
            path.addLine(to: CGPoint(x: rect.midX + gap / 2, y: bottom))
        case "⟨":
            path.move(to: CGPoint(x: rect.maxX - 1, y: top))
            path.addLine(to: CGPoint(x: rect.minX + 1.5, y: midY))
            path.addLine(to: CGPoint(x: rect.maxX - 1, y: bottom))
        case "⟩":
            path.move(to: CGPoint(x: rect.minX + 1, y: top))
            path.addLine(to: CGPoint(x: rect.maxX - 1.5, y: midY))
            path.addLine(to: CGPoint(x: rect.minX + 1, y: bottom))
        case "⌊":
            path.move(to: CGPoint(x: rect.minX + 2, y: top))
            path.addLine(to: CGPoint(x: rect.minX + 2, y: bottom))
            path.addLine(to: CGPoint(x: rect.maxX - 1, y: bottom))
        case "⌋":
            path.move(to: CGPoint(x: rect.maxX - 2, y: top))
            path.addLine(to: CGPoint(x: rect.maxX - 2, y: bottom))
            path.addLine(to: CGPoint(x: rect.minX + 1, y: bottom))
        case "⌈":
            path.move(to: CGPoint(x: rect.maxX - 1, y: top))
            path.addLine(to: CGPoint(x: rect.minX + 2, y: top))
            path.addLine(to: CGPoint(x: rect.minX + 2, y: bottom))
        case "⌉":
            path.move(to: CGPoint(x: rect.minX + 1, y: top))
            path.addLine(to: CGPoint(x: rect.maxX - 2, y: top))
            path.addLine(to: CGPoint(x: rect.maxX - 2, y: bottom))
        default:
            break
        }
        return path
    }
}

private struct MathRadicalShape: Shape {
    let hookWidth: CGFloat

    func path(in rect: CGRect) -> Path {
        var path = Path()
        let topY = rect.minY + 1
        let bottomY = rect.maxY - 1
        let notchY = topY + (bottomY - topY) * 0.58
        path.move(to: CGPoint(x: rect.minX + 1, y: notchY + 1))
        path.addLine(to: CGPoint(x: rect.minX + hookWidth * 0.28, y: notchY - 1))
        path.addLine(to: CGPoint(x: rect.minX + hookWidth * 0.56, y: bottomY))
        path.addLine(to: CGPoint(x: rect.minX + hookWidth, y: topY))
        path.addLine(to: CGPoint(x: rect.maxX - 1, y: topY))
        return path
    }
}

private struct MathHorizontalBraceShape: Shape {
    let isOver: Bool

    func path(in rect: CGRect) -> Path {
        var path = Path()
        let midX = rect.midX
        let edgeY = isOver ? rect.maxY - 1 : rect.minY + 1
        let tipY = isOver ? rect.minY + 1 : rect.maxY - 1
        let midY = rect.midY
        let r = min(rect.width * 0.12, 6)

        path.move(to: CGPoint(x: rect.minX + 1, y: edgeY))
        path.addQuadCurve(to: CGPoint(x: rect.minX + 1 + r, y: midY), control: CGPoint(x: rect.minX + 1, y: midY))
        path.addLine(to: CGPoint(x: midX - r, y: midY))
        path.addQuadCurve(to: CGPoint(x: midX, y: tipY), control: CGPoint(x: midX, y: midY))
        path.addQuadCurve(to: CGPoint(x: midX + r, y: midY), control: CGPoint(x: midX, y: midY))
        path.addLine(to: CGPoint(x: rect.maxX - 1 - r, y: midY))
        path.addQuadCurve(to: CGPoint(x: rect.maxX - 1, y: edgeY), control: CGPoint(x: rect.maxX - 1, y: midY))
        return path
    }
}

// MARK: - Block SwiftUI Render Views

private struct MathStretchyDelimiterView: View {
    let delimiter: String
    let fontSize: CGFloat
    let textColor: Color

    private static let vectorDelimiters: Set<String> = [
        "(", ")", "[", "]", "{", "}", "|", "‖", "⟨", "⟩", "⌊", "⌋", "⌈", "⌉"
    ]

    var body: some View {
        if Self.vectorDelimiters.contains(delimiter) {
            let width: CGFloat = (delimiter == "{" || delimiter == "}" || delimiter == "‖") ? 9 : 7
            MathDelimiterShape(delimiter: delimiter)
                .stroke(textColor.opacity(0.92), style: StrokeStyle(lineWidth: 1.25, lineCap: .round, lineJoin: .round))
                .frame(width: width)
        } else if !delimiter.isEmpty {
            Text(delimiter)
                .font(MathTypography.font(size: fontSize, style: .roman))
                .foregroundStyle(textColor)
        }
    }
}

private struct LatexRowView: View {
    let nodes: [LatexNode]
    let fontSize: CGFloat
    let textColor: Color

    var body: some View {
        HStack(alignment: .center, spacing: 0.5) {
            ForEach(Array(nodes.enumerated()), id: \.offset) { idx, node in
                let needsBinSpace = shouldPadBinaryOperator(at: idx)
                let needsTrailingPunctSpace = shouldPadTrailingPunctuation(at: idx)
                let needsTrailingFuncSpace = shouldPadAfterRomanFunction(at: idx)
                LatexNodeView(node: node, fontSize: fontSize, textColor: textColor)
                    .padding(.horizontal, needsBinSpace ? fontSize * 0.22 : 0)
                    .padding(.trailing, needsTrailingPunctSpace ? fontSize * 0.22 : (needsTrailingFuncSpace ? fontSize * 0.16 : 0))
            }
        }
    }

    private func shouldPadTrailingPunctuation(at index: Int) -> Bool {
        guard index + 1 < nodes.count,
              case .symbol(let sym) = nodes[index],
              sym == "," || sym == ";" else {
            return false
        }
        if case .text(let next, _) = nodes[index + 1], [")", "]", "}"].contains(next) {
            return false
        }
        return true
    }

    private func shouldPadAfterRomanFunction(at index: Int) -> Bool {
        guard index + 1 < nodes.count else { return false }
        let isFunc: Bool
        switch nodes[index] {
        case .text(let s, .roman):
            isFunc = s.count >= 2 && s.allSatisfy(\.isLetter)
        default:
            isFunc = false
        }
        guard isFunc else { return false }
        switch nodes[index + 1] {
        case .text(let s, _):
            return !["(", "[", "{", ")", "]", "}", ",", ";", ".", ":"].contains(s)
        case .symbol(let s):
            return !["(", "[", "{", ")", "]", "}", ",", ";", "′", "″"].contains(s) && !LatexSymbols.spacedOperators.contains(s)
        case .delimited, .space:
            return false
        default:
            return true
        }
    }

    private func shouldPadBinaryOperator(at index: Int) -> Bool {
        guard case .symbol(let sym) = nodes[index],
              LatexSymbols.spacedOperators.contains(sym) else {
            return false
        }
        if index == 0 {
            return LatexSymbols.alwaysSpacedRelations.contains(sym)
        }
        if case .symbol(let prev) = nodes[index - 1],
           LatexSymbols.openingOrOperatorSymbols.contains(prev) {
            return false
        }
        return true
    }
}

private struct LatexNodeView: View {
    let node: LatexNode
    let fontSize: CGFloat
    let textColor: Color

    var body: some View {
        switch node {
        case let .text(s, style):
            Text(s)
                .font(MathTypography.font(size: fontSize, style: style))
                .foregroundStyle(textColor)

        case let .symbol(sym):
            Text(sym)
                .font(MathTypography.font(size: fontSize, style: .roman))
                .foregroundStyle(textColor)

        case let .space(em):
            Color.clear
                .frame(width: max(1, fontSize * em), height: 1)

        case let .group(inner):
            LatexRowView(nodes: inner, fontSize: fontSize, textColor: textColor)

        case let .fraction(num, den):
            VStack(spacing: 2.5) {
                LatexRowView(nodes: num, fontSize: max(10, fontSize * 0.84), textColor: textColor)
                    .padding(.horizontal, 4)
                Rectangle()
                    .fill(textColor.opacity(0.84))
                    .frame(height: 1)
                LatexRowView(nodes: den, fontSize: max(10, fontSize * 0.84), textColor: textColor)
                    .padding(.horizontal, 4)
            }
            .fixedSize()
            .padding(.horizontal, 2)

        case let .binom(top, bottom):
            HStack(alignment: .center, spacing: 2) {
                MathStretchyDelimiterView(delimiter: "(", fontSize: fontSize, textColor: textColor)
                VStack(spacing: 2) {
                    LatexRowView(nodes: top, fontSize: max(10, fontSize * 0.84), textColor: textColor)
                    LatexRowView(nodes: bottom, fontSize: max(10, fontSize * 0.84), textColor: textColor)
                }
                .padding(.vertical, 2)
                MathStretchyDelimiterView(delimiter: ")", fontSize: fontSize, textColor: textColor)
            }
            .fixedSize(horizontal: true, vertical: true)

        case let .sqrt(indexNodes, radicand):
            let hookWidth: CGFloat = max(10, fontSize * 0.72)
            HStack(alignment: .center, spacing: 0) {
                if let indexNodes, !indexNodes.isEmpty {
                    LatexRowView(nodes: indexNodes, fontSize: max(8.5, fontSize * 0.62), textColor: textColor)
                        .offset(x: 3, y: -fontSize * 0.25)
                }
                LatexRowView(nodes: radicand, fontSize: fontSize, textColor: textColor)
                    .padding(.leading, hookWidth + 3)
                    .padding(.trailing, 3)
                    .padding(.top, 4)
                    .padding(.bottom, 1)
                    .background {
                        MathRadicalShape(hookWidth: hookWidth)
                            .stroke(textColor.opacity(0.88), style: StrokeStyle(lineWidth: 1.2, lineCap: .round, lineJoin: .round))
                    }
            }
            .padding(.horizontal, 1)

        case let .scripted(base, sup, sub):
            HStack(alignment: .center, spacing: 0.5) {
                LatexRowView(nodes: base, fontSize: fontSize, textColor: textColor)
                if sup != nil || sub != nil {
                    VStack(alignment: .leading, spacing: 0) {
                        if let sup {
                            LatexRowView(nodes: sup, fontSize: max(9, fontSize * 0.68), textColor: textColor)
                        } else {
                            Color.clear.frame(width: 1, height: max(5, fontSize * 0.42))
                        }
                        if let sub {
                            LatexRowView(nodes: sub, fontSize: max(9, fontSize * 0.68), textColor: textColor)
                        } else {
                            Color.clear.frame(width: 1, height: max(5, fontSize * 0.42))
                        }
                    }
                }
            }

        case let .largeOp(sym, sup, sub, limitsBelowAbove):
            if limitsBelowAbove {
                VStack(spacing: 1) {
                    if let sup {
                        LatexRowView(nodes: sup, fontSize: max(9, fontSize * 0.66), textColor: textColor)
                    }
                    Text(sym)
                        .font(MathTypography.font(size: sym.count == 1 ? fontSize * 1.38 : fontSize, style: .roman))
                        .foregroundStyle(textColor)
                    if let sub {
                        LatexRowView(nodes: sub, fontSize: max(9, fontSize * 0.66), textColor: textColor)
                    }
                }
                .padding(.horizontal, 3)
            } else {
                HStack(alignment: .center, spacing: 1) {
                    Text(sym)
                        .font(MathTypography.font(size: sym.count == 1 ? fontSize * 1.38 : fontSize, style: .roman))
                        .foregroundStyle(textColor)
                    if sup != nil || sub != nil {
                        VStack(alignment: .leading, spacing: 2) {
                            if let sup {
                                LatexRowView(nodes: sup, fontSize: max(9, fontSize * 0.66), textColor: textColor)
                            } else {
                                Color.clear.frame(width: 1, height: max(5, fontSize * 0.45))
                            }
                            if let sub {
                                LatexRowView(nodes: sub, fontSize: max(9, fontSize * 0.66), textColor: textColor)
                            } else {
                                Color.clear.frame(width: 1, height: max(5, fontSize * 0.45))
                            }
                        }
                    }
                }
                .padding(.horizontal, 2)
            }

        case let .accent(base, kind):
            accentView(base: base, kind: kind)

        case let .overUnder(base, over, under, isBrace):
            VStack(spacing: 1.5) {
                if let over {
                    LatexRowView(nodes: over, fontSize: max(9, fontSize * 0.68), textColor: textColor)
                }
                if isBrace && over != nil {
                    MathHorizontalBraceShape(isOver: true)
                        .stroke(textColor.opacity(0.84), lineWidth: 1.1)
                        .frame(height: 6)
                }
                LatexRowView(nodes: base, fontSize: fontSize, textColor: textColor)
                if isBrace && under != nil {
                    MathHorizontalBraceShape(isOver: false)
                        .stroke(textColor.opacity(0.84), lineWidth: 1.1)
                        .frame(height: 6)
                }
                if let under {
                    LatexRowView(nodes: under, fontSize: max(9, fontSize * 0.68), textColor: textColor)
                }
            }
            .fixedSize()
            .padding(.horizontal, 2)

        case let .delimited(left, right, content):
            HStack(alignment: .center, spacing: 2) {
                if !left.isEmpty {
                    MathStretchyDelimiterView(delimiter: left, fontSize: fontSize, textColor: textColor)
                }
                LatexRowView(nodes: content, fontSize: fontSize, textColor: textColor)
                    .padding(.vertical, 1)
                if !right.isEmpty {
                    MathStretchyDelimiterView(delimiter: right, fontSize: fontSize, textColor: textColor)
                }
            }
            .fixedSize(horizontal: true, vertical: true)

        case let .boxed(inner):
            LatexRowView(nodes: inner, fontSize: fontSize, textColor: textColor)
                .padding(.horizontal, 6)
                .padding(.vertical, 4)
                .overlay {
                    RoundedRectangle(cornerRadius: 3, style: .continuous)
                        .strokeBorder(textColor.opacity(0.75), lineWidth: 1)
                }

        case let .matrix(style, rows):
            matrixView(style: style, rows: rows)

        case let .multiline(rows):
            VStack(alignment: .leading, spacing: 8) {
                ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                    LatexRowView(nodes: row, fontSize: fontSize, textColor: textColor)
                }
            }

        case let .tag(label):
            Text(label)
                .font(MathTypography.font(size: max(11, fontSize * 0.88), style: .roman))
                .foregroundStyle(textColor.opacity(0.72))
                .padding(.leading, 14)
        }
    }

    @ViewBuilder
    private func accentView(base: [LatexNode], kind: LatexAccentKind) -> some View {
        switch kind {
        case .bar:
            VStack(spacing: 1) {
                Rectangle()
                    .fill(textColor.opacity(0.85))
                    .frame(height: 1)
                LatexRowView(nodes: base, fontSize: fontSize, textColor: textColor)
            }
            .fixedSize()
        case .underline:
            VStack(spacing: 1) {
                LatexRowView(nodes: base, fontSize: fontSize, textColor: textColor)
                Rectangle()
                    .fill(textColor.opacity(0.85))
                    .frame(height: 1)
            }
            .fixedSize()
        case .hat, .vec, .leftVec, .tilde, .dot, .ddot, .check, .breve:
            let mark: String = {
                switch kind {
                case .hat: return "^"
                case .vec: return "→"
                case .leftVec: return "←"
                case .tilde: return "~"
                case .dot: return "˙"
                case .ddot: return "¨"
                case .check: return "ˇ"
                case .breve: return "˘"
                case .bar, .underline: return ""
                }
            }()
            VStack(spacing: -fontSize * 0.36) {
                Text(mark)
                    .font(MathTypography.font(size: max(9, fontSize * 0.72), style: .roman))
                    .foregroundStyle(textColor)
                LatexRowView(nodes: base, fontSize: fontSize, textColor: textColor)
            }
        }
    }

    @ViewBuilder
    private func matrixView(style: LatexMatrixStyle, rows: [[[LatexNode]]]) -> some View {
        switch style {
        case .aligned:
            let maxCols = rows.map(\.count).max() ?? 0
            Grid(horizontalSpacing: 2, verticalSpacing: 7) {
                ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                    GridRow {
                        ForEach(0..<maxCols, id: \.self) { col in
                            let cell = col < row.count ? row[col] : []
                            LatexRowView(nodes: cell, fontSize: fontSize, textColor: textColor)
                                .padding(.leading, col > 0 && col.isMultiple(of: 2) ? 14 : 0)
                                .gridColumnAlignment(col.isMultiple(of: 2) ? .trailing : .leading)
                        }
                    }
                }
            }

        case .gathered:
            VStack(alignment: .center, spacing: 7) {
                ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                    HStack(spacing: 8) {
                        ForEach(Array(row.enumerated()), id: \.offset) { _, cell in
                            LatexRowView(nodes: cell, fontSize: fontSize, textColor: textColor)
                        }
                    }
                }
            }

        case .cases:
            HStack(alignment: .center, spacing: 4) {
                MathStretchyDelimiterView(delimiter: "{", fontSize: fontSize, textColor: textColor)
                Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 6) {
                    ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                        GridRow {
                            ForEach(Array(row.enumerated()), id: \.offset) { _, cell in
                                LatexRowView(nodes: cell, fontSize: fontSize * 0.94, textColor: textColor)
                            }
                        }
                    }
                }
                .padding(.vertical, 2)
            }
            .fixedSize(horizontal: true, vertical: true)

        case let .plain(leftDelim, rightDelim):
            let maxCols = rows.map(\.count).max() ?? 0
            HStack(alignment: .center, spacing: 4) {
                if !leftDelim.isEmpty {
                    MathStretchyDelimiterView(delimiter: leftDelim, fontSize: fontSize, textColor: textColor)
                }
                Grid(alignment: .center, horizontalSpacing: 12, verticalSpacing: 6) {
                    ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                        GridRow {
                            ForEach(0..<maxCols, id: \.self) { col in
                                let cell = col < row.count ? row[col] : []
                                LatexRowView(nodes: cell, fontSize: fontSize * 0.92, textColor: textColor)
                            }
                        }
                    }
                }
                .padding(.vertical, 2)
                if !rightDelim.isEmpty {
                    MathStretchyDelimiterView(delimiter: rightDelim, fontSize: fontSize, textColor: textColor)
                }
            }
            .fixedSize(horizontal: true, vertical: true)
        }
    }
}

// MARK: - Inline Rich AttributedString Math Renderer

public enum LatexInlineAttributedRenderer {
    public static func render(
        _ latex: String,
        fontSize: CGFloat = 13,
        textColor: Color? = nil
    ) -> AttributedString {
        let nodes = LatexParser.parse(latex)
        guard !nodes.isEmpty else {
            return AttributedString(latex)
        }
        var output = AttributedString()
        appendNodes(nodes, to: &output, fontSize: fontSize, baselineOffset: 0, depth: 0, textColor: textColor)
        return output
    }

    private static func appendNodes(
        _ nodes: [LatexNode],
        to output: inout AttributedString,
        fontSize: CGFloat,
        baselineOffset: CGFloat,
        depth: Int,
        textColor: Color?
    ) {
        for (idx, node) in nodes.enumerated() {
            let padOperator = shouldPadBinaryOperator(nodes: nodes, at: idx, depth: depth)
            if padOperator {
                appendStyled(depth == 0 ? " " : "\u{2009}", style: .roman, fontSize: fontSize, baselineOffset: baselineOffset, textColor: textColor, to: &output)
            }
            appendNode(node, to: &output, fontSize: fontSize, baselineOffset: baselineOffset, depth: depth, textColor: textColor)
            if padOperator {
                appendStyled(depth == 0 ? " " : "\u{2009}", style: .roman, fontSize: fontSize, baselineOffset: baselineOffset, textColor: textColor, to: &output)
            }
            if shouldPadTrailingPunctuation(nodes: nodes, at: idx) {
                appendStyled(depth == 0 ? " " : "\u{2009}", style: .roman, fontSize: fontSize, baselineOffset: baselineOffset, textColor: textColor, to: &output)
            } else if shouldPadAfterRomanFunction(nodes: nodes, at: idx) {
                appendStyled("\u{2009}", style: .roman, fontSize: fontSize, baselineOffset: baselineOffset, textColor: textColor, to: &output)
            }
        }
    }

    private static func shouldPadTrailingPunctuation(nodes: [LatexNode], at index: Int) -> Bool {
        guard index + 1 < nodes.count,
              case .symbol(let sym) = nodes[index],
              sym == "," || sym == ";" else {
            return false
        }
        if case .text(let next, _) = nodes[index + 1], [")", "]", "}"].contains(next) {
            return false
        }
        return true
    }

    private static func shouldPadAfterRomanFunction(nodes: [LatexNode], at index: Int) -> Bool {
        guard index + 1 < nodes.count else { return false }
        guard case .text(let s, .roman) = nodes[index],
              s.count >= 2,
              s.allSatisfy(\.isLetter) else {
            return false
        }
        switch nodes[index + 1] {
        case .text(let next, _):
            return !["(", "[", "{", ")", "]", "}", ",", ";", ".", ":"].contains(next)
        case .symbol(let next):
            return !["(", "[", "{", ")", "]", "}", ",", ";", "′", "″"].contains(next) && !LatexSymbols.spacedOperators.contains(next)
        case .delimited, .space:
            return false
        default:
            return true
        }
    }

    private static func appendNode(
        _ node: LatexNode,
        to output: inout AttributedString,
        fontSize: CGFloat,
        baselineOffset: CGFloat,
        depth: Int,
        textColor: Color?
    ) {
        switch node {
        case let .text(s, style):
            appendStyled(s, style: style, fontSize: fontSize, baselineOffset: baselineOffset, textColor: textColor, to: &output)

        case let .symbol(sym):
            appendStyled(sym, style: .roman, fontSize: fontSize, baselineOffset: baselineOffset, textColor: textColor, to: &output)

        case let .space(em):
            let str: String
            if em >= 1.5 { str = "   " }
            else if em >= 0.8 { str = "  " }
            else if em >= 0.2 { str = " " }
            else { str = "\u{2009}" }
            appendStyled(str, style: .roman, fontSize: fontSize, baselineOffset: baselineOffset, textColor: textColor, to: &output)

        case let .group(inner):
            appendNodes(inner, to: &output, fontSize: fontSize, baselineOffset: baselineOffset, depth: depth, textColor: textColor)

        case let .scripted(base, sup, sub):
            appendNodes(base, to: &output, fontSize: fontSize, baselineOffset: baselineOffset, depth: depth, textColor: textColor)
            let nextSize = max(8.5, fontSize * (depth == 0 ? 0.72 : 0.80))
            let nextDepth = min(depth + 1, 2)
            if let sub, !sub.isEmpty {
                let subOffset = baselineOffset - fontSize * (depth == 0 ? 0.24 : 0.16)
                appendNodes(sub, to: &output, fontSize: nextSize, baselineOffset: subOffset, depth: nextDepth, textColor: textColor)
            }
            if let sup, !sup.isEmpty {
                let isOnlyPrime = sup.allSatisfy {
                    if case .symbol(let s) = $0 { return s == "′" || s == "″" || s == "‴" }
                    return false
                }
                if isOnlyPrime {
                    appendNodes(sup, to: &output, fontSize: fontSize, baselineOffset: baselineOffset, depth: depth, textColor: textColor)
                } else {
                    let supOffset = baselineOffset + fontSize * (depth == 0 ? 0.34 : 0.22)
                    appendNodes(sup, to: &output, fontSize: nextSize, baselineOffset: supOffset, depth: nextDepth, textColor: textColor)
                }
            }

        case let .largeOp(sym, sup, sub, _):
            let opSize = sym.count == 1 ? fontSize * 1.12 : fontSize
            appendStyled(sym, style: .roman, fontSize: opSize, baselineOffset: baselineOffset, textColor: textColor, to: &output)
            let nextSize = max(8.5, fontSize * 0.72)
            let nextDepth = min(depth + 1, 2)
            if let sub, !sub.isEmpty {
                appendNodes(sub, to: &output, fontSize: nextSize, baselineOffset: baselineOffset - fontSize * 0.24, depth: nextDepth, textColor: textColor)
            }
            if let sup, !sup.isEmpty {
                appendNodes(sup, to: &output, fontSize: nextSize, baselineOffset: baselineOffset + fontSize * 0.34, depth: nextDepth, textColor: textColor)
            }
            if sym.count > 1 {
                appendStyled("\u{2009}", style: .roman, fontSize: fontSize, baselineOffset: baselineOffset, textColor: textColor, to: &output)
            }

        case let .fraction(num, den):
            if isSimpleFractionAtom(num) && isSimpleFractionAtom(den) && depth == 0 {
                let smallSize = max(9, fontSize * 0.76)
                appendNodes(num, to: &output, fontSize: smallSize, baselineOffset: baselineOffset + fontSize * 0.26, depth: 1, textColor: textColor)
                appendStyled("⁄", style: .roman, fontSize: fontSize, baselineOffset: baselineOffset, textColor: textColor, to: &output)
                appendNodes(den, to: &output, fontSize: smallSize, baselineOffset: baselineOffset - fontSize * 0.16, depth: 1, textColor: textColor)
            } else {
                let wrapNum = needsParensInInlineFraction(num)
                let wrapDen = needsParensInInlineFraction(den)
                if wrapNum { appendStyled("(", style: .roman, fontSize: fontSize, baselineOffset: baselineOffset, textColor: textColor, to: &output) }
                appendNodes(num, to: &output, fontSize: fontSize, baselineOffset: baselineOffset, depth: depth, textColor: textColor)
                if wrapNum { appendStyled(")", style: .roman, fontSize: fontSize, baselineOffset: baselineOffset, textColor: textColor, to: &output) }
                appendStyled(" / ", style: .roman, fontSize: fontSize, baselineOffset: baselineOffset, textColor: textColor, to: &output)
                if wrapDen { appendStyled("(", style: .roman, fontSize: fontSize, baselineOffset: baselineOffset, textColor: textColor, to: &output) }
                appendNodes(den, to: &output, fontSize: fontSize, baselineOffset: baselineOffset, depth: depth, textColor: textColor)
                if wrapDen { appendStyled(")", style: .roman, fontSize: fontSize, baselineOffset: baselineOffset, textColor: textColor, to: &output) }
            }

        case let .binom(top, bottom):
            appendStyled("binom(", style: .roman, fontSize: fontSize, baselineOffset: baselineOffset, textColor: textColor, to: &output)
            appendNodes(top, to: &output, fontSize: fontSize, baselineOffset: baselineOffset, depth: depth, textColor: textColor)
            appendStyled(", ", style: .roman, fontSize: fontSize, baselineOffset: baselineOffset, textColor: textColor, to: &output)
            appendNodes(bottom, to: &output, fontSize: fontSize, baselineOffset: baselineOffset, depth: depth, textColor: textColor)
            appendStyled(")", style: .roman, fontSize: fontSize, baselineOffset: baselineOffset, textColor: textColor, to: &output)

        case let .sqrt(indexNodes, radicand):
            if let indexNodes, !indexNodes.isEmpty {
                let idxSize = max(8.5, fontSize * 0.68)
                appendNodes(indexNodes, to: &output, fontSize: idxSize, baselineOffset: baselineOffset + fontSize * 0.30, depth: min(depth + 1, 2), textColor: textColor)
            }
            appendStyled("√", style: .roman, fontSize: fontSize, baselineOffset: baselineOffset, textColor: textColor, to: &output)
            let wrap = !isSimpleRadicand(radicand)
            if wrap { appendStyled("(", style: .roman, fontSize: fontSize, baselineOffset: baselineOffset, textColor: textColor, to: &output) }
            appendNodes(radicand, to: &output, fontSize: fontSize, baselineOffset: baselineOffset, depth: depth, textColor: textColor)
            if wrap { appendStyled(")", style: .roman, fontSize: fontSize, baselineOffset: baselineOffset, textColor: textColor, to: &output) }

        case let .accent(base, kind):
            if kind == .underline {
                var sub = AttributedString()
                appendNodes(base, to: &sub, fontSize: fontSize, baselineOffset: baselineOffset, depth: depth, textColor: textColor)
                sub.underlineStyle = .single
                output += sub
            } else if let mark = combiningMark(for: kind) {
                var sub = AttributedString()
                appendNodes(base, to: &sub, fontSize: fontSize, baselineOffset: baselineOffset, depth: depth, textColor: textColor)
                let plain = String(sub.characters)
                if plain.count == 1 {
                    var accented = AttributedString(plain + mark)
                    if let firstRun = sub.runs.first {
                        accented.font = firstRun.font
                        accented.baselineOffset = firstRun.baselineOffset
                        accented.foregroundColor = firstRun.foregroundColor
                    }
                    output += accented
                } else {
                    output += sub
                    appendStyled(mark, style: .roman, fontSize: fontSize, baselineOffset: baselineOffset, textColor: textColor, to: &output)
                }
            } else {
                appendNodes(base, to: &output, fontSize: fontSize, baselineOffset: baselineOffset, depth: depth, textColor: textColor)
            }

        case let .overUnder(base, over, under, _):
            appendNodes(base, to: &output, fontSize: fontSize, baselineOffset: baselineOffset, depth: depth, textColor: textColor)
            let nextSize = max(8.5, fontSize * 0.72)
            if let under, !under.isEmpty {
                appendNodes(under, to: &output, fontSize: nextSize, baselineOffset: baselineOffset - fontSize * 0.24, depth: min(depth + 1, 2), textColor: textColor)
            }
            if let over, !over.isEmpty {
                appendNodes(over, to: &output, fontSize: nextSize, baselineOffset: baselineOffset + fontSize * 0.34, depth: min(depth + 1, 2), textColor: textColor)
            }

        case let .delimited(left, right, content):
            if !left.isEmpty {
                appendStyled(left, style: .roman, fontSize: fontSize, baselineOffset: baselineOffset, textColor: textColor, to: &output)
            }
            appendNodes(content, to: &output, fontSize: fontSize, baselineOffset: baselineOffset, depth: depth, textColor: textColor)
            if !right.isEmpty {
                appendStyled(right, style: .roman, fontSize: fontSize, baselineOffset: baselineOffset, textColor: textColor, to: &output)
            }

        case let .boxed(inner):
            appendStyled("[", style: .roman, fontSize: fontSize, baselineOffset: baselineOffset, textColor: textColor, to: &output)
            appendNodes(inner, to: &output, fontSize: fontSize, baselineOffset: baselineOffset, depth: depth, textColor: textColor)
            appendStyled("]", style: .roman, fontSize: fontSize, baselineOffset: baselineOffset, textColor: textColor, to: &output)

        case let .matrix(style, rows):
            let (left, right): (String, String) = {
                switch style {
                case let .plain(l, r): return (l.isEmpty ? "[" : l, r.isEmpty ? "]" : r)
                case .cases: return ("{ ", " }")
                case .aligned, .gathered: return ("", "")
                }
            }()
            if !left.isEmpty {
                appendStyled(left, style: .roman, fontSize: fontSize, baselineOffset: baselineOffset, textColor: textColor, to: &output)
            }
            for (rowIdx, row) in rows.enumerated() {
                if rowIdx > 0 {
                    appendStyled("; ", style: .roman, fontSize: fontSize, baselineOffset: baselineOffset, textColor: textColor, to: &output)
                }
                for (colIdx, cell) in row.enumerated() {
                    if colIdx > 0 {
                        let sep = (style == .aligned) ? " " : ", "
                        appendStyled(sep, style: .roman, fontSize: fontSize, baselineOffset: baselineOffset, textColor: textColor, to: &output)
                    }
                    appendNodes(cell, to: &output, fontSize: fontSize, baselineOffset: baselineOffset, depth: depth, textColor: textColor)
                }
            }
            if !right.isEmpty {
                appendStyled(right, style: .roman, fontSize: fontSize, baselineOffset: baselineOffset, textColor: textColor, to: &output)
            }

        case let .multiline(rows):
            for (rowIdx, row) in rows.enumerated() {
                if rowIdx > 0 {
                    appendStyled("; ", style: .roman, fontSize: fontSize, baselineOffset: baselineOffset, textColor: textColor, to: &output)
                }
                appendNodes(row, to: &output, fontSize: fontSize, baselineOffset: baselineOffset, depth: depth, textColor: textColor)
            }

        case let .tag(label):
            appendStyled(" \(label)", style: .roman, fontSize: max(10, fontSize * 0.88), baselineOffset: baselineOffset, textColor: textColor, to: &output)
        }
    }

    private static func appendStyled(
        _ string: String,
        style: LatexTextStyle,
        fontSize: CGFloat,
        baselineOffset: CGFloat,
        textColor: Color?,
        to output: inout AttributedString
    ) {
        guard !string.isEmpty else { return }
        var piece = AttributedString(string)
        piece.font = MathTypography.font(size: fontSize, style: style)
        if baselineOffset != 0 {
            piece.baselineOffset = baselineOffset
        }
        if let textColor {
            piece.foregroundColor = textColor
        }
        output += piece
    }

    private static func shouldPadBinaryOperator(nodes: [LatexNode], at index: Int, depth: Int) -> Bool {
        guard case .symbol(let sym) = nodes[index],
              LatexSymbols.spacedOperators.contains(sym) else {
            return false
        }
        if index == 0 {
            return LatexSymbols.alwaysSpacedRelations.contains(sym)
        }
        if case .symbol(let prev) = nodes[index - 1],
           LatexSymbols.openingOrOperatorSymbols.contains(prev) {
            return false
        }
        return true
    }

    private static func combiningMark(for kind: LatexAccentKind) -> String? {
        switch kind {
        case .hat: return "\u{0302}"
        case .bar: return "\u{0304}"
        case .vec: return "\u{20D7}"
        case .leftVec: return "\u{20D6}"
        case .tilde: return "\u{0303}"
        case .dot: return "\u{0307}"
        case .ddot: return "\u{0308}"
        case .check: return "\u{030C}"
        case .breve: return "\u{0306}"
        case .underline: return nil
        }
    }

    private static func isSimpleFractionAtom(_ nodes: [LatexNode]) -> Bool {
        guard !nodes.isEmpty, nodes.count <= 2 else { return false }
        return nodes.allSatisfy { node in
            switch node {
            case .text(let s, _): return s.count <= 2
            case .symbol(let s): return s.count == 1 && !LatexSymbols.spacedOperators.contains(s)
            case .group(let inner): return isSimpleFractionAtom(inner)
            default: return false
            }
        }
    }

    private static func needsParensInInlineFraction(_ nodes: [LatexNode]) -> Bool {
        guard nodes.count > 1 else {
            if case .group(let inner)? = nodes.first {
                return needsParensInInlineFraction(inner)
            }
            return false
        }
        for node in nodes {
            if case .symbol(let sym) = node,
               ["+", "−", "-", "=", "±", "∓"].contains(sym) {
                return true
            }
        }
        return false
    }

    private static func isSimpleRadicand(_ nodes: [LatexNode]) -> Bool {
        guard nodes.count == 1 else { return false }
        switch nodes[0] {
        case .text, .symbol, .scripted, .accent:
            return true
        case .group(let inner):
            return isSimpleRadicand(inner)
        default:
            return false
        }
    }
}

// MARK: - Inline LaTeX -> Readable Mathematical Unicode (Plain-Text Compatibility)

public enum LatexInlineConverter {
    private static let symbolCommandRegex = try? NSRegularExpression(pattern: "\\\\([A-Za-z]+)")

    public static func formatMarkdownPreservingLinksAndCode(_ raw: String) -> String {
        guard raw.contains("$") || raw.contains("\\(") || raw.contains("\\[") else {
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
                // \[ ... \]
                if ch == "\\", i + 1 < chars.count, chars[i + 1] == "[" {
                    if let endRange = findClosing(chars: chars, from: i + 2, pattern: ["\\", "]"]) {
                        let expr = String(chars[(i + 2)..<endRange])
                        output += escapeMarkdownEmphasis(convertExpression(expr))
                        i = endRange + 2
                        continue
                    }
                }
                // $...$ and $$...$$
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
        // Strip display directives
        for directive in ["\\displaystyle", "\\textstyle", "\\scriptstyle", "\\limits", "\\nolimits", "\\nonumber", "\\notag"] {
            s = s.replacingOccurrences(of: directive, with: "")
        }
        // Simple structural rewrites for readable inline flow
        s = replaceFrac(in: s)
        s = replaceSqrt(in: s)
        s = replaceSimpleCommand(in: s, command: "mathbb", replacement: LatexSymbols.blackboard)
        s = replaceSimpleCommand(in: s, command: "mathcal", replacement: LatexSymbols.calligraphic)
        s = replaceSimpleCommand(in: s, command: "mathscr", replacement: LatexSymbols.calligraphic)
        s = replaceSimpleCommand(in: s, command: "mathfrak", replacement: LatexSymbols.fraktur)
        s = replaceSimpleCommand(in: s, command: "operatorname*", replacement: { $0 })
        s = replaceSimpleCommand(in: s, command: "operatorname", replacement: { $0 })
        for plainCmd in ["text", "textbf", "textit", "textrm", "mathrm", "mathbf", "boldsymbol", "bm", "mathsf", "mathtt", "boxed"] {
            s = replaceSimpleCommand(in: s, command: plainCmd, replacement: { $0 })
        }
        s = replaceSimpleCommand(in: s, command: "hat", replacement: { "\($0)\u{0302}" })
        s = replaceSimpleCommand(in: s, command: "widehat", replacement: { "\($0)\u{0302}" })
        s = replaceSimpleCommand(in: s, command: "bar", replacement: { "\($0)\u{0304}" })
        s = replaceSimpleCommand(in: s, command: "overline", replacement: { "\($0)\u{0304}" })
        s = replaceSimpleCommand(in: s, command: "vec", replacement: { "\($0)\u{20D7}" })
        s = replaceSimpleCommand(in: s, command: "overrightarrow", replacement: { "\($0)\u{20D7}" })
        s = replaceSimpleCommand(in: s, command: "tilde", replacement: { "\($0)\u{0303}" })
        s = replaceSimpleCommand(in: s, command: "widetilde", replacement: { "\($0)\u{0303}" })
        s = replaceSimpleCommand(in: s, command: "dot", replacement: { "\($0)\u{0307}" })
        s = replaceSimpleCommand(in: s, command: "ddot", replacement: { "\($0)\u{0308}" })

        // Protect escaped braces and bars before brace stripping
        s = s.replacingOccurrences(of: "\\{", with: "\u{E001}")
            .replacingOccurrences(of: "\\}", with: "\u{E002}")
            .replacingOccurrences(of: "\\|", with: "‖")
            .replacingOccurrences(of: "\\_", with: "\u{E003}")
            .replacingOccurrences(of: "\\%", with: "%")
            .replacingOccurrences(of: "\\&", with: "&")
            .replacingOccurrences(of: "\\#", with: "#")
            .replacingOccurrences(of: "\\$", with: "$")

        s = s.replacingOccurrences(of: "\\arg\\max", with: "arg max")
            .replacingOccurrences(of: "\\arg\\min", with: "arg min")
        s = replaceSymbolCommands(in: s)
        s = s.replacingOccurrences(of: "\\left", with: "")
            .replacingOccurrences(of: "\\right", with: "")
            .replacingOccurrences(of: "\\bigl", with: "")
            .replacingOccurrences(of: "\\bigr", with: "")
            .replacingOccurrences(of: "\\Bigl", with: "")
            .replacingOccurrences(of: "\\Bigr", with: "")
            .replacingOccurrences(of: "\\big", with: "")
            .replacingOccurrences(of: "\\Big", with: "")
            .replacingOccurrences(of: "\\,", with: " ")
            .replacingOccurrences(of: "\\;", with: " ")
            .replacingOccurrences(of: "\\:", with: " ")
            .replacingOccurrences(of: "\\!", with: "")
            .replacingOccurrences(of: "\\ ", with: " ")

        s = convertScripts(in: s)
        s = s.replacingOccurrences(of: "{", with: "")
            .replacingOccurrences(of: "}", with: "")
            .replacingOccurrences(of: "\u{E001}", with: "{")
            .replacingOccurrences(of: "\u{E002}", with: "}")
            .replacingOccurrences(of: "\u{E003}", with: "_")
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

    static func findClosingSingleDollar(chars: [Character], from start: Int) -> Int? {
        guard start < chars.count else { return nil }
        if chars[start].isWhitespace { return nil }
        let startsWithDigit = chars[start].isASCII && chars[start].isNumber
        var i = start
        while i < chars.count {
            if chars[i] == "\n" {
                if startsWithDigit || (i + 1 < chars.count && chars[i + 1] == "\n") {
                    return nil
                }
            }
            if chars[i] == "$", chars[i - 1] != "\\" {
                if i == start || chars[i - 1].isWhitespace {
                    return nil
                }
                if i + 1 < chars.count, chars[i + 1].isASCII && chars[i + 1].isNumber {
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
        for cmd in ["\\dfrac", "\\tfrac", "\\cfrac", "\\frac"] {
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

// MARK: - Symbol Tables

enum LatexSymbols {
    static let operatorChars: Set<Character> = [
        "=", "+", "<", ">", "|", "/", ":", ",", ";", "!", "?"
    ]

    static let spacedOperators: Set<String> = [
        "=", "+", "−", "<", ">", "≤", "≥", "≠", "≈", "≡", "∼", "≃", "≅", "∝", "≪", "≫",
        "∈", "∉", "⊂", "⊆", "⊃", "⊇", "⊄", "⊈", "⊄", "∪", "∩", "∖", "⊔", "⊓",
        "→", "←", "↔", "⇒", "⇐", "⇔", "↦", "⟶", "⟵", "⟷", "⟹", "⟸", "⟺", "↪", "↩",
        "×", "÷", "±", "∓", "⊕", "⊗", "⊙", "∧", "∨", "∣", "≜", "≔", "≺", "≻", "⪯", "⪰",
        "⊨", "⊢", "⊣", "⊥", "∥"
    ]

    static let alwaysSpacedRelations: Set<String> = [
        "=", "<", ">", "≤", "≥", "≠", "≈", "≡", "∼", "≃", "≅", "∝", "∈", "∉",
        "⊂", "⊆", "⊃", "⊇", "→", "←", "↔", "⇒", "⇐", "⇔", "↦", "≜", "≔"
    ]

    static let openingOrOperatorSymbols: Set<String> = [
        "(", "[", "{", "⟨", "=", "+", "−", "<", ">", "≤", "≥", "≠", "≈", ",", ";", ":", "→", "⇒", "↦", "∈"
    ]

    static let romanFunctions: Set<String> = [
        "arg", "lim", "limsup", "liminf", "sup", "inf", "max", "min",
        "log", "ln", "lg", "exp", "sin", "cos", "tan", "cot", "sec", "csc",
        "arcsin", "arccos", "arctan", "sinh", "cosh", "tanh",
        "det", "dim", "deg", "gcd", "hom", "ker", "Pr", "softmax", "relu", "sigmoid",
        "tr", "Tr", "rank", "diag", "sign", "sgn", "var", "Var", "cov", "Cov", "KL",
        "mod", "bmod", "pmod"
    ]

    static let negatedMap: [String: String] = [
        "in": "∉",
        "subset": "⊄",
        "subseteq": "⊈",
        "supset": "⊅",
        "supseteq": "⊉",
        "equiv": "≢",
        "approx": "≉",
        "sim": "≁",
        "simeq": "≄",
        "cong": "≇",
        "leq": "≰",
        "le": "≰",
        "geq": "≱",
        "ge": "≱",
        "parallel": "∦"
    ]

    static let map: [String: String] = [
        // Greek lowercase
        "alpha": "α", "beta": "β", "gamma": "γ", "delta": "δ", "epsilon": "ϵ",
        "varepsilon": "ε", "zeta": "ζ", "eta": "η", "theta": "θ", "vartheta": "ϑ",
        "iota": "ι", "kappa": "κ", "lambda": "λ", "mu": "μ", "nu": "ν",
        "xi": "ξ", "omicron": "ο", "pi": "π", "varpi": "ϖ", "rho": "ρ",
        "varrho": "ϱ", "sigma": "σ", "varsigma": "ς", "tau": "τ",
        "upsilon": "υ", "phi": "ϕ", "varphi": "φ", "chi": "χ", "psi": "ψ", "omega": "ω",
        // Greek uppercase
        "Gamma": "Γ", "Delta": "Δ", "Theta": "Θ", "Lambda": "Λ", "Xi": "Ξ",
        "Pi": "Π", "Sigma": "Σ", "Upsilon": "Υ", "Phi": "Φ", "Psi": "Ψ", "Omega": "Ω",
        // Operators & relations
        "times": "×", "div": "÷", "cdot": "·", "cdots": "⋯", "ldots": "…", "dots": "…",
        "vdots": "⋮", "ddots": "⋱", "pm": "±", "mp": "∓", "ast": "∗", "star": "⋆",
        "circ": "∘", "bullet": "•", "oplus": "⊕", "otimes": "⊗", "odot": "⊙",
        "dagger": "†", "ddagger": "‡", "setminus": "∖", "mid": "∣", "colon": ":",
        "leq": "≤", "le": "≤", "geq": "≥", "ge": "≥", "neq": "≠", "ne": "≠",
        "approx": "≈", "equiv": "≡", "sim": "∼", "simeq": "≃", "cong": "≅", "asymp": "≍",
        "propto": "∝", "ll": "≪", "gg": "≫", "triangleq": "≜", "coloneqq": "≔",
        "prec": "≺", "succ": "≻", "preceq": "⪯", "succeq": "⪰",
        "in": "∈", "notin": "∉", "ni": "∋",
        "subset": "⊂", "subseteq": "⊆", "subsetneq": "⊊",
        "supset": "⊃", "supseteq": "⊇", "supsetneq": "⊋",
        "sqsubset": "⊏", "sqsubseteq": "⊑", "sqsupset": "⊐", "sqsupseteq": "⊒",
        "cup": "∪", "cap": "∩", "sqcup": "⊔", "sqcap": "⊓",
        "emptyset": "∅", "varnothing": "∅",
        "forall": "∀", "exists": "∃", "nexists": "∄", "neg": "¬", "lnot": "¬",
        "land": "∧", "wedge": "∧", "lor": "∨", "vee": "∨",
        "models": "⊨", "vdash": "⊢", "dashv": "⊣",
        // Arrows
        "to": "→", "rightarrow": "→", "leftarrow": "←", "gets": "←", "leftrightarrow": "↔",
        "longrightarrow": "⟶", "longleftarrow": "⟵", "longleftrightarrow": "⟷",
        "Rightarrow": "⇒", "Leftarrow": "⇐", "Leftrightarrow": "⇔",
        "Longrightarrow": "⟹", "Longleftarrow": "⟸", "Longleftrightarrow": "⟺",
        "implies": "⟹", "impliedby": "⟸", "iff": "⟺",
        "mapsto": "↦", "longmapsto": "⟼",
        "hookrightarrow": "↪", "hookleftarrow": "↩",
        "uparrow": "↑", "downarrow": "↓", "updownarrow": "↕",
        "Uparrow": "⇑", "Downarrow": "⇓", "Updownarrow": "⇕",
        "nearrow": "↗", "searrow": "↘", "swarrow": "↙", "nwarrow": "↖",
        "rightharpoonup": "⇀", "rightharpoondown": "⇁",
        // Calculus & big operators
        "partial": "∂", "nabla": "∇", "infty": "∞",
        "sum": "∑", "prod": "∏", "coprod": "∐",
        "int": "∫", "iint": "∬", "iiint": "∭", "oint": "∮",
        "bigcup": "⋃", "bigcap": "⋂", "bigsqcup": "⨆",
        "bigvee": "⋁", "bigwedge": "⋀", "bigoplus": "⨁", "bigotimes": "⨂", "bigodot": "⨀",
        // Functions
        "arg": "arg", "argmax": "arg max", "argmin": "arg min",
        "lim": "lim", "limsup": "lim sup", "liminf": "lim inf",
        "sup": "sup", "inf": "inf", "max": "max", "min": "min",
        "log": "log", "ln": "ln", "lg": "lg", "exp": "exp",
        "sin": "sin", "cos": "cos", "tan": "tan", "cot": "cot", "sec": "sec", "csc": "csc",
        "arcsin": "arcsin", "arccos": "arccos", "arctan": "arctan",
        "sinh": "sinh", "cosh": "cosh", "tanh": "tanh",
        "det": "det", "dim": "dim", "deg": "deg", "gcd": "gcd", "hom": "hom", "ker": "ker", "Pr": "Pr",
        "softmax": "softmax", "relu": "ReLU", "sigmoid": "sigmoid",
        "tr": "tr", "Tr": "Tr", "rank": "rank", "diag": "diag",
        "sign": "sign", "sgn": "sgn", "var": "Var", "Var": "Var", "cov": "Cov", "Cov": "Cov",
        "KL": "KL", "mod": "mod", "bmod": "mod", "pmod": "mod",
        // Delimiters & misc symbols
        "langle": "⟨", "rangle": "⟩", "lfloor": "⌊", "rfloor": "⌋", "lceil": "⌈", "rceil": "⌉",
        "lvert": "|", "rvert": "|", "lVert": "‖", "rVert": "‖", "Vert": "‖", "vert": "|", "norm": "‖",
        "top": "⊤", "bot": "⊥", "perp": "⊥", "parallel": "∥", "angle": "∠", "triangle": "△",
        "ell": "ℓ", "hbar": "ℏ", "aleph": "ℵ", "wp": "℘", "Re": "ℜ", "Im": "ℑ",
        "prime": "′", "degree": "°", "checkmark": "✓", "backslash": "\\",
        "quad": "  ", "qquad": "    "
    ]

    static func blackboard(_ s: String) -> String {
        let table: [Character: Character] = [
            "A": "𝔸", "B": "𝔹", "C": "ℂ", "D": "𝔻", "E": "𝔼", "F": "𝔽", "G": "𝔾",
            "H": "ℍ", "I": "𝕀", "J": "𝕁", "K": "𝕂", "L": "𝕃", "M": "𝕄", "N": "ℕ",
            "O": "𝕆", "P": "ℙ", "Q": "ℚ", "R": "ℝ", "S": "𝕊", "T": "𝕋", "U": "𝕌",
            "V": "𝕍", "W": "𝕎", "X": "𝕏", "Y": "𝕐", "Z": "ℤ",
            "0": "𝟘", "1": "𝟙", "2": "𝟚", "3": "𝟛", "4": "𝟜",
            "5": "𝟝", "6": "𝟞", "7": "𝟟", "8": "𝟠", "9": "𝟡"
        ]
        return String(s.map { table[$0] ?? $0 })
    }

    static func calligraphic(_ s: String) -> String {
        let table: [Character: Character] = [
            "A": "𝒜", "B": "ℬ", "C": "𝒞", "D": "𝒟", "E": "ℰ", "F": "ℱ", "G": "𝒢",
            "H": "ℋ", "I": "ℐ", "J": "𝒥", "K": "𝒦", "L": "ℒ", "M": "ℳ", "N": "𝒩",
            "O": "𝒪", "P": "𝒫", "Q": "𝒬", "R": "ℛ", "S": "𝒮", "T": "𝒯", "U": "𝒰",
            "V": "𝒱", "W": "𝒲", "X": "𝒳", "Y": "𝒴", "Z": "𝒵"
        ]
        return String(s.map { table[$0] ?? $0 })
    }

    static func fraktur(_ s: String) -> String {
        let table: [Character: Character] = [
            "A": "𝔄", "B": "𝔅", "C": "ℭ", "D": "𝔇", "E": "𝔈", "F": "𝔉", "G": "𝔊",
            "H": "ℌ", "I": "ℑ", "J": "𝔍", "K": "𝔎", "L": "𝔏", "M": "𝔐", "N": "𝔑",
            "O": "𝔒", "P": "𝔓", "Q": "𝔔", "R": "ℜ", "S": "𝔖", "T": "𝔗", "U": "𝔘",
            "V": "𝔙", "W": "𝔚", "X": "𝔛", "Y": "𝔜", "Z": "ℨ"
        ]
        return String(s.map { table[$0] ?? $0 })
    }
}
