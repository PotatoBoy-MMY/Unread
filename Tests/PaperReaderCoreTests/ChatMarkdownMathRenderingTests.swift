//
//  ChatMarkdownMathRenderingTests.swift
//  PaperReaderCoreTests
//
//  作用：测试对话消息的 LaTeX AST 解析、块级公式切分、行内 Markdown/公式混合解析、中文标点加粗修复、反引号误包裹数学公式恢复及 AttributedString 上下标基线偏移渲染。
//  运行：安装完整 Xcode 后通过 `swift test --filter ChatMarkdownMathRenderingTests` 运行。
//  输入：包含复杂行内/块级 LaTeX、中文标点加粗、反引号数学符号、代码标识符、货币金额及多行对齐环境的 Markdown 字符串。
//  输出：断言解析结果、AST 结构、纯文本降级与 AttributedString 属性（baselineOffset、link、backgroundColor）均符合预期。
//  注意事项：缺失 XCTest 环境下通过 `#if canImport(XCTest)` 条件编译跳过，同名核心验证同步覆盖在 PaperReaderSmokeTests（`PAPERREADER_SMOKE_ONLY=chat-math`）。
//

import Foundation
import SwiftUI
@testable import PaperReaderCore

#if canImport(XCTest)
import XCTest

final class ChatMarkdownMathRenderingTests: XCTestCase {
    func testLatexParserHandlesArgMaxLimitsBlackboardAndCalligraphic() {
        let nodes = LatexParser.parse(#"p^* = \arg\max_{p \in \mathcal{P}} \ell_{\text{eval}}(p; D)"#)
        let hasLargeOp = nodes.contains { node in
            if case let .largeOp(symbol, _, sub, limitsBelowAbove) = node {
                return symbol == "arg max" && limitsBelowAbove && sub != nil
            }
            return false
        }
        XCTAssertTrue(hasLargeOp, "Should combine \\arg\\max_{...} into a single largeOp node")

        let attr = LatexInlineAttributedRenderer.render(#"p^* = \arg\max_{p \in \mathcal{P}} \ell_{\text{eval}}(p; D)"#, fontSize: 13)
        let renderedText = String(attr.characters)
        XCTAssertTrue(renderedText.contains("arg max"))
        XCTAssertTrue(renderedText.contains("𝒫"))
        XCTAssertTrue(renderedText.contains("ℓ"))
        XCTAssertTrue(renderedText.contains("eval"))
        XCTAssertFalse(renderedText.contains("\\arg"))
        XCTAssertFalse(renderedText.contains("_"))

        let hasSubscriptOffset = attr.runs.contains { ($0.baselineOffset ?? 0) < -1.0 }
        let hasSuperscriptOffset = attr.runs.contains { ($0.baselineOffset ?? 0) > 1.0 }
        XCTAssertTrue(hasSubscriptOffset, "Subscripts should render with negative baselineOffset")
        XCTAssertTrue(hasSuperscriptOffset, "Superscripts should render with positive baselineOffset")
    }

    func testLatexParserHandlesMultilineAlignCasesAndPairedDelimiters() {
        let multilineNodes = LatexParser.parse(#"a = b \\ c = d"#)
        if case let .multiline(rows)? = multilineNodes.first {
            XCTAssertEqual(rows.count, 2)
        } else {
            XCTFail("Expected multiline AST node for top-level \\\\")
        }

        let alignNodes = LatexParser.parse(#"\begin{align*} x &= 1 + 2 \\ y &= \left(\frac{a}{b}\right)^2 \end{align*}"#)
        if case let .matrix(style, rows)? = alignNodes.first {
            XCTAssertEqual(style, .aligned)
            XCTAssertEqual(rows.count, 2)
            XCTAssertEqual(rows[0].count, 2)
        } else {
            XCTFail("Expected aligned matrix node for align* environment")
        }

        let limitsNodes = LatexParser.parse(#"\sum\limits_{i=1}^{N} x_i"#)
        if case let .largeOp(sym, sup, sub, limits)? = limitsNodes.first {
            XCTAssertEqual(sym, "∑")
            XCTAssertTrue(limits)
            XCTAssertNotNil(sup)
            XCTAssertNotNil(sub)
        } else {
            XCTFail("Expected \\sum\\limits_{i=1}^{N} to attach limits to ∑ without emitting literal 'limits'")
        }
    }

    func testBacktickWrappedMathRecoveryPreservesRealCode() {
        let screenshotSentence = #"每个候选程序 `p` 在 `D_train` 上训练、用 `ℓ_eval` 评估，目标是 `p* = argmax_p ℓ_eval(p; D)`，`P` 为搜索过程中实际探索到的程序空间（可由 `p₀` 初始化）；指标统一取**"越大越好"**(loss 类取负)。"#
        let nodes = ChatInlineMarkdownParser.parse(screenshotSentence)

        let mathExprs: [String] = nodes.compactMap {
            if case .math(let expr) = $0 { return expr }
            return nil
        }
        XCTAssertGreaterThanOrEqual(mathExprs.count, 6, "All formula tokens in screenshot sentence should be recognized as math")

        let hasStrongQuote = nodes.contains { node in
            if case let .strong(children) = node {
                return ChatInlineMarkdownRenderer.plainText(from: children) == "\"越大越好\""
            }
            return false
        }
        XCTAssertTrue(hasStrongQuote, "Bold wrapping quotes next to CJK characters must parse as .strong")

        let rendered = ChatInlineMarkdownRenderer.attributedString(
            from: nodes,
            baseFontSize: 13,
            textColor: .primary,
            codeBackgroundColor: .gray.opacity(0.2),
            linkColor: .blue
        )
        let plain = String(rendered.characters)
        XCTAssertFalse(plain.contains("D_train"), "D_train should render with typographic subscript instead of literal underscore")
        XCTAssertFalse(plain.contains("ℓ_eval"), "ℓ_eval should render with typographic subscript instead of literal underscore")
        XCTAssertFalse(plain.contains("argmax_p"), "argmax_p should render as arg max with subscript p")
        XCTAssertFalse(plain.contains("**"), "CJK bold markers must not leak as literal asterisks")

        // Real programming identifiers & paths must remain .code, never .math
        let codeSentence = "调用 `read_paper_pages` 读取 `Sources/main.swift` 中的 `max_tokens` 并执行 `swift build`。"
        let codeNodes = ChatInlineMarkdownParser.parse(codeSentence)
        let codes: [String] = codeNodes.compactMap {
            if case .code(let c) = $0 { return c }
            return nil
        }
        XCTAssertEqual(codes, ["read_paper_pages", "Sources/main.swift", "max_tokens", "swift build"])
    }

    func testCurrencyAndSnakeCaseProtection() {
        let currencyNodes = ChatInlineMarkdownParser.parse("It costs $100 and saves $50, while $\\mathbb{R}^{n \\times d_k}$ is real math.")
        let mathCount = currencyNodes.filter { if case .math = $0 { return true }; return false }.count
        XCTAssertEqual(mathCount, 1)
        let plain = ChatInlineMarkdownRenderer.plainText(from: currencyNodes)
        XCTAssertTrue(plain.contains("$100"))
        XCTAssertTrue(plain.contains("$50"))
        XCTAssertTrue(plain.contains("ℝ"))

        let snakeNodes = ChatInlineMarkdownParser.parse("变量 foo_bar_baz 不应被斜体化。")
        XCTAssertEqual(snakeNodes, [.text("变量 foo_bar_baz 不应被斜体化。")])
    }

    func testMarkdownMessageParserSplitsEmbeddedDisplayMath() {
        let md = #"核心目标为：$$p^* = \arg\max_{p \in \mathcal{P}} \ell_{\text{eval}}(p; D)$$ 其中 $p \in \mathcal{P}$。"#
        let blocks = MarkdownMessageParser.parse(md)
        XCTAssertEqual(blocks.count, 3)
        if case .paragraph(let lead) = blocks[0].kind {
            XCTAssertEqual(lead.rawText, "核心目标为：")
        } else {
            XCTFail("Expected leading paragraph block")
        }
        if case .mathBlock(let latex) = blocks[1].kind {
            XCTAssertEqual(latex, #"p^* = \arg\max_{p \in \mathcal{P}} \ell_{\text{eval}}(p; D)"#)
        } else {
            XCTFail("Expected embedded mathBlock")
        }
        if case .paragraph(let tail) = blocks[2].kind {
            XCTAssertTrue(tail.nodes.contains { if case .math = $0 { return true }; return false })
        } else {
            XCTFail("Expected trailing paragraph block")
        }
    }
}
#endif
