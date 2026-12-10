//
//  PDFFullTextTranslationTests.swift
//  PaperReaderCoreTests
//
//  作用：验证基础全文翻译排版规则（分栏合段、噪声过滤、批次规划）与 LLM 结构化译文 JSON 解析。
//  运行：安装完整 Xcode 后通过 `swift test --filter PDFFullTextTranslationTests` 运行。
//  输入：构造的 PDFLayoutLine 样本与模拟 JSON 响应文本。
//  输出：断言分段分组、过滤及响应解析符合预期。
//  注意事项：缺失 XCTest 的环境下经 `#if canImport(XCTest)` 条件编译跳过。
//

import Foundation
import PaperReaderCore

#if canImport(XCTest)
import XCTest

final class PDFFullTextTranslationTests: XCTestCase {
    // MARK: - PDFLayoutBlockGrouper

    func testBlockGrouperMergesSameColumnLinesIntoParagraph() {
        let lines = [
            PDFLayoutLine(text: "The first line of the paragraph", rect: PDFLayoutRect(x: 72, y: 700, width: 400, height: 10)),
            PDFLayoutLine(text: "and the second line continues here", rect: PDFLayoutRect(x: 72, y: 688, width: 410, height: 10)),
            PDFLayoutLine(text: "with a third line at the end.", rect: PDFLayoutRect(x: 72, y: 676, width: 380, height: 10))
        ]

        let blocks = PDFLayoutBlockGrouper.groupLines(lines: lines, pageIndex: 0)

        XCTAssertEqual(blocks.count, 1)
        XCTAssertEqual(blocks[0].pageIndex, 0)
        XCTAssertEqual(blocks[0].text, "The first line of the paragraph and the second line continues here with a third line at the end.")
        XCTAssertEqual(blocks[0].rect.minY, 676)
        XCTAssertEqual(blocks[0].rect.maxY, 710)
        XCTAssertEqual(blocks[0].approximateLineHeight, 10, accuracy: 0.01)
    }

    func testBlockGrouperSplitsTwoColumnsAndKeepsSpanningTitleSeparate() {
        var lines: [PDFLayoutLine] = [
            PDFLayoutLine(text: "Paper Title Spanning Both Columns", rect: PDFLayoutRect(x: 50, y: 740, width: 510, height: 12))
        ]
        for offset in 0..<3 {
            lines.append(PDFLayoutLine(
                text: "Left column line \(offset)",
                rect: PDFLayoutRect(x: 50, y: 700 - Double(offset) * 12, width: 240, height: 10)
            ))
            lines.append(PDFLayoutLine(
                text: "Right column line \(offset)",
                rect: PDFLayoutRect(x: 320, y: 700 - Double(offset) * 12, width: 240, height: 10)
            ))
        }

        let blocks = PDFLayoutBlockGrouper.groupLines(lines: lines, pageIndex: 1)

        XCTAssertEqual(blocks.count, 3, "expected title + merged left column + merged right column, got \(blocks.map(\.text))")
        XCTAssertEqual(blocks[0].text, "Paper Title Spanning Both Columns")
        XCTAssertEqual(blocks[1].text, "Left column line 0 Left column line 1 Left column line 2")
        XCTAssertEqual(blocks[2].text, "Right column line 0 Right column line 1 Right column line 2")
        XCTAssertEqual(blocks.map(\.pageIndex), [1, 1, 1])
    }

    func testBlockGrouperJoinsHyphenatedLineBreaks() {
        let lines = [
            PDFLayoutLine(text: "we propose a transla-", rect: PDFLayoutRect(x: 72, y: 700, width: 300, height: 10)),
            PDFLayoutLine(text: "tion method for papers", rect: PDFLayoutRect(x: 72, y: 688, width: 290, height: 10))
        ]

        let blocks = PDFLayoutBlockGrouper.groupLines(lines: lines, pageIndex: 0)

        XCTAssertEqual(blocks.count, 1)
        XCTAssertEqual(blocks[0].text, "we propose a translation method for papers")
    }

    func testBlockGrouperSplitsBlocksOnLargeVerticalGaps() {
        let lines = [
            PDFLayoutLine(text: "First paragraph text here", rect: PDFLayoutRect(x: 72, y: 700, width: 300, height: 10)),
            PDFLayoutLine(text: "Second paragraph far below", rect: PDFLayoutRect(x: 72, y: 640, width: 300, height: 10))
        ]

        let blocks = PDFLayoutBlockGrouper.groupLines(lines: lines, pageIndex: 0)

        XCTAssertEqual(blocks.count, 2)
    }

    func testBlockGrouperPreservesVerticalOrderWithIndentedParagraphAndSpanningTitle() {
        let lines = [
            PDFLayoutLine(text: "Spanning Paper Title Across Two Columns", rect: PDFLayoutRect(x: 50, y: 740, width: 510, height: 12)),
            PDFLayoutLine(text: "First indented left paragraph line 1.", rect: PDFLayoutRect(x: 92, y: 660, width: 198, height: 10)),
            PDFLayoutLine(text: "First indented left paragraph line 2.", rect: PDFLayoutRect(x: 92, y: 648, width: 198, height: 10)),
            PDFLayoutLine(text: "Second unindented left paragraph line 1.", rect: PDFLayoutRect(x: 72, y: 600, width: 218, height: 10)),
            PDFLayoutLine(text: "Second unindented left paragraph line 2.", rect: PDFLayoutRect(x: 72, y: 588, width: 218, height: 10)),
            PDFLayoutLine(text: "Right column line 1.", rect: PDFLayoutRect(x: 320, y: 660, width: 220, height: 10)),
            PDFLayoutLine(text: "Right column line 2.", rect: PDFLayoutRect(x: 320, y: 648, width: 220, height: 10)),
            PDFLayoutLine(text: "Right column line 3.", rect: PDFLayoutRect(x: 320, y: 636, width: 220, height: 10))
        ]

        let blocks = PDFLayoutBlockGrouper.groupLines(lines: lines, pageIndex: 0)

        XCTAssertEqual(blocks.map(\.text), [
            "Spanning Paper Title Across Two Columns",
            "First indented left paragraph line 1. First indented left paragraph line 2.",
            "Second unindented left paragraph line 1. Second unindented left paragraph line 2.",
            "Right column line 1. Right column line 2. Right column line 3."
        ])
    }

    func testNormalizePagesExpressionHandlesChineseCommasAndWhitespace() throws {
        XCTAssertEqual(TranslatePaperFullTextUseCase.normalizePagesExpression(" 1 - 3， 5 "), "1-3,5")
        XCTAssertEqual(TranslatePaperFullTextUseCase.normalizePagesExpression("1，2，4-6"), "1,2,4-6")
        XCTAssertNil(TranslatePaperFullTextUseCase.normalizePagesExpression("   \n "))
        XCTAssertEqual(
            try TranslatePaperFullTextUseCase.parsePageIndices(" 1 - 2， 4 "),
            Set([0, 1, 3])
        )
    }

    // MARK: - PDFTranslationBlockFilter

    func testFilterSkipsPageNumbersAndShortLabels() {
        let pageNumber = PDFLayoutBlock(id: "p0b0", pageIndex: 0, rect: PDFLayoutRect(x: 300, y: 20, width: 12, height: 10), approximateLineHeight: 10, text: "3")
        let figureLabel = PDFLayoutBlock(id: "p0b1", pageIndex: 0, rect: PDFLayoutRect(x: 300, y: 120, width: 60, height: 10), approximateLineHeight: 10, text: "Fig. 1")
        let body = PDFLayoutBlock(id: "p0b2", pageIndex: 0, rect: PDFLayoutRect(x: 72, y: 400, width: 400, height: 40), approximateLineHeight: 10, text: "This is a real body paragraph.")

        XCTAssertFalse(PDFTranslationBlockFilter.isTranslatable(pageNumber))
        XCTAssertTrue(PDFTranslationBlockFilter.isTranslatable(figureLabel))
        XCTAssertTrue(PDFTranslationBlockFilter.isTranslatable(body))
    }

    func testFilterDetectsVerticalStamps() {
        let stamp = PDFLayoutBlock(id: "p0b0", pageIndex: 0, rect: PDFLayoutRect(x: 10, y: 200, width: 30, height: 500), approximateLineHeight: 10, text: "arXiv:2401.00001v1 [cs.CL] 1 Jan 2024")
        let body = PDFLayoutBlock(id: "p0b1", pageIndex: 0, rect: PDFLayoutRect(x: 72, y: 400, width: 400, height: 40), approximateLineHeight: 10, text: "Normal body paragraph.")

        XCTAssertTrue(PDFTranslationBlockFilter.isVerticalStamp(stamp, pageWidth: 612, pageHeight: 792))
        XCTAssertFalse(PDFTranslationBlockFilter.isVerticalStamp(body, pageWidth: 612, pageHeight: 792))
    }

    func testFilterDetectsRepeatedFootersAcrossPages() {
        func makePage(pageIndex: Int) -> PDFTranslationPageLayout {
            PDFTranslationPageLayout(
                pageIndex: pageIndex,
                pageWidth: 612,
                pageHeight: 792,
                blocks: [
                    PDFLayoutBlock(
                        id: "p\(pageIndex)b0",
                        pageIndex: pageIndex,
                        rect: PDFLayoutRect(x: 200, y: 20, width: 212, height: 10),
                        approximateLineHeight: 10,
                        text: "Journal of Testing 2026"
                    ),
                    PDFLayoutBlock(
                        id: "p\(pageIndex)b1",
                        pageIndex: pageIndex,
                        rect: PDFLayoutRect(x: 72, y: 400, width: 400, height: 40),
                        approximateLineHeight: 10,
                        text: "Body text for page \(pageIndex) with enough words."
                    )
                ]
            )
        }

        let pages = (0..<4).map(makePage)
        let repeated = PDFTranslationBlockFilter.repeatedHeaderFooterBlockIDs(in: pages)

        XCTAssertEqual(repeated, Set((0..<4).map { "p\($0)b0" }))
    }

    func testFilterKeepsFootersWhenDocumentHasFewPages() {
        func makePage(pageIndex: Int) -> PDFTranslationPageLayout {
            PDFTranslationPageLayout(
                pageIndex: pageIndex,
                pageWidth: 612,
                pageHeight: 792,
                blocks: [
                    PDFLayoutBlock(
                        id: "p\(pageIndex)b0",
                        pageIndex: pageIndex,
                        rect: PDFLayoutRect(x: 200, y: 20, width: 212, height: 10),
                        approximateLineHeight: 10,
                        text: "Journal of Testing 2026"
                    )
                ]
            )
        }

        let pages = (0..<2).map(makePage)

        XCTAssertTrue(PDFTranslationBlockFilter.repeatedHeaderFooterBlockIDs(in: pages).isEmpty)
    }

    // MARK: - PDFTranslationBatchPlanner

    func testPlannerRespectsCharacterAndBlockLimits() {
        let texts = (0..<5).map { index in String(repeating: "x", count: 1_000) + "-\(index)" }

        let ranges = PDFTranslationBatchPlanner.planBatchRanges(blockTexts: texts, maxCharactersPerBatch: 2_400, maxBlocksPerBatch: 14)

        XCTAssertEqual(ranges.map(\.lowerBound), [0, 2, 4])
        XCTAssertEqual(ranges.map(\.upperBound), [2, 4, 5])
        for range in ranges.dropLast() {
            XCTAssertTrue(range.count <= 14)
        }
    }

    func testPlannerKeepsOversizedBlockAsSingleBatch() {
        let texts = [String(repeating: "y", count: 5_000)]

        let ranges = PDFTranslationBatchPlanner.planBatchRanges(blockTexts: texts, maxCharactersPerBatch: 2_400, maxBlocksPerBatch: 14)

        XCTAssertEqual(ranges, [0..<1])
    }

    // MARK: - LLMBatchDocumentTranslationEngine 合约

    func testLLMBatchMessagesAlignBlockIDsWithTexts() {
        let messages = LLMBatchDocumentTranslationEngine.messages(
            blockIDs: ["b0000", "b0001"],
            texts: ["first block", "second block"],
            targetLanguage: "zh-Hans"
        )

        XCTAssertEqual(messages.count, 2)
        XCTAssertEqual(messages[0].role, .system)
        XCTAssertTrue(messages[0].content.contains("paper-reader.pdf-translation.v1"))
        XCTAssertTrue(messages[1].content.contains("[b0000] first block"))
        XCTAssertTrue(messages[1].content.contains("[b0001] second block"))
        XCTAssertTrue(messages[1].content.contains("目标语言：zh-Hans"))
    }

    func testLLMBatchParseResponseMapsTranslationsByID() throws {
        let content = #"{"schemaVersion":"paper-reader.pdf-translation.v1","task":"translate_pdf_blocks","translations":[{"id":"b0000","translation":"译文一"},{"id":"b0001","translation":"译文二"}]}"#

        let result = try LLMBatchDocumentTranslationEngine.parseResponse(content: content, blockIDs: ["b0000", "b0001"])

        XCTAssertEqual(result, ["译文一", "译文二"])
    }

    func testLLMBatchParseResponseToleratesCodeFencesAndMissingIDs() throws {
        let content = """
        ```json
        {"schemaVersion":"paper-reader.pdf-translation.v1","task":"translate_pdf_blocks","translations":[{"id":"b0001","translation":"译文二"}]}
        ```
        """

        let result = try LLMBatchDocumentTranslationEngine.parseResponse(content: content, blockIDs: ["b0000", "b0001"])

        XCTAssertEqual(result[0], nil, "missing block should fall back to original text")
        XCTAssertEqual(result[1], "译文二")
    }

    func testLLMBatchParseResponseRejectsNonJSONContent() {
        XCTAssertThrowsError(
            try LLMBatchDocumentTranslationEngine.parseResponse(content: "抱歉，我无法翻译。", blockIDs: ["b0000"])
        )
    }

    func testLLMBatchRecommendedMaxTokensStaysWithinBounds() {
        XCTAssertGreaterThanOrEqual(LLMBatchDocumentTranslationEngine.recommendedMaxTokens(for: [""]), 512)
        XCTAssertLessThanOrEqual(
            LLMBatchDocumentTranslationEngine.recommendedMaxTokens(for: [String(repeating: "a", count: 100_000)]),
            6_000
        )
    }
}
#endif
