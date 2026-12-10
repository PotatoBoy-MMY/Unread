//
//  PaperAnnotationHighlightTests.swift
//  PaperReaderCoreTests
//
//  作用：测试 PDF 划词高亮的矩形越界/整页异常过滤、同行合并、选区重叠匹配、UseCase 清洗落库及 PDF.js viewer.js 脚本契约。
//  运行：在安装 Xcode 工具链后通过 `swift test --filter PaperAnnotationHighlightTests` 运行。
//  输入：构造的 NormalizedPDFRect、PaperAnnotation、PDFSelectionContext、临时 SQLite 数据库与 PDFJSRuntimeService。
//  输出：断言异常整页矩形被过滤、同行碎片合并正确、选区/历史污染标注均可命中取消，以及 viewer.js 包含对应修复符号。
//  注意事项：缺失 XCTest 的环境下经 `#if canImport(XCTest)` 条件编译跳过，等效核心断言亦在 PaperReaderSmokeTests 中执行。
//

import Foundation
@testable import PaperReaderCore

#if canImport(XCTest)
import XCTest

final class PaperAnnotationHighlightTests: XCTestCase {
    func testNormalizedPDFRectClampingAndOversizedDetection() {
        let overflowRect = NormalizedPDFRect(x: 0.85, y: 0.90, width: 0.5, height: 0.3)
        XCTAssertEqual(overflowRect.x, 0.85, accuracy: 0.0001)
        XCTAssertEqual(overflowRect.y, 0.90, accuracy: 0.0001)
        XCTAssertEqual(overflowRect.width, 0.15, accuracy: 0.0001)
        XCTAssertEqual(overflowRect.height, 0.10, accuracy: 0.0001)

        let nonFiniteRect = NormalizedPDFRect(x: .nan, y: .infinity, width: 0.2, height: 0.1)
        XCTAssertEqual(nonFiniteRect.x, 0)
        XCTAssertEqual(nonFiniteRect.y, 0)
        XCTAssertEqual(nonFiniteRect.width, 0)
        XCTAssertEqual(nonFiniteRect.height, 0)
        XCTAssertTrue(nonFiniteRect.isEmpty)

        let fullPage = NormalizedPDFRect(x: 0, y: 0, width: 1, height: 1)
        let halfPage = NormalizedPDFRect(x: 0.05, y: 0.1, width: 0.80, height: 0.50)
        let normalLine = NormalizedPDFRect(x: 0.12, y: 0.72, width: 0.76, height: 0.022)
        let largeTitle = NormalizedPDFRect(x: 0.10, y: 0.80, width: 0.85, height: 0.06)
        let verticalMarginStamp = NormalizedPDFRect(x: 0.03, y: 0.25, width: 0.025, height: 0.48)

        XCTAssertTrue(fullPage.isOversizedForTextHighlight)
        XCTAssertTrue(halfPage.isOversizedForTextHighlight)
        XCTAssertFalse(normalLine.isOversizedForTextHighlight)
        XCTAssertFalse(largeTitle.isOversizedForTextHighlight)
        XCTAssertFalse(verticalMarginStamp.isOversizedForTextHighlight)
    }

    func testSanitizedHighlightRectsFiltersOversizedAndMergesSameLineFragments() {
        let line1Part1 = NormalizedPDFRect(x: 0.10, y: 0.70, width: 0.20, height: 0.02)
        let line1Part2 = NormalizedPDFRect(x: 0.305, y: 0.701, width: 0.25, height: 0.019)
        let line2 = NormalizedPDFRect(x: 0.10, y: 0.675, width: 0.45, height: 0.02)
        let fullPageBug = NormalizedPDFRect(x: 0, y: 0, width: 1, height: 1)
        let marginVertical = NormalizedPDFRect(x: 0.03, y: 0.25, width: 0.02, height: 0.46)

        let sanitized = NormalizedPDFRect.sanitizedHighlightRects([
            line2,
            fullPageBug,
            line1Part2,
            line1Part1,
            marginVertical
        ])

        XCTAssertEqual(sanitized.count, 3)
        XCTAssertFalse(sanitized.contains { $0.isOversizedForTextHighlight })
        XCTAssertEqual(sanitized[0].x, 0.10, accuracy: 0.0001)
        XCTAssertEqual(sanitized[0].width, 0.455, accuracy: 0.001)
        XCTAssertEqual(sanitized[1].y, 0.675, accuracy: 0.0001)
        XCTAssertEqual(sanitized[2], marginVertical)
    }

    func testOverlapsHighlightSeparatesTouchingAdjacentLines() {
        let upperLine = NormalizedPDFRect(x: 0.10, y: 0.70, width: 0.60, height: 0.02)
        let touchingLowerLine = NormalizedPDFRect(x: 0.10, y: 0.68, width: 0.60, height: 0.02)
        let overlappingSameLine = NormalizedPDFRect(x: 0.25, y: 0.702, width: 0.30, height: 0.018)

        XCTAssertFalse(upperLine.overlapsHighlight(touchingLowerLine))
        XCTAssertTrue(upperLine.overlapsHighlight(overlappingSameLine))
    }

    func testMatchingHighlightsMatchesByRectOverlapAndLegacyQuoteFallback() {
        let validHighlight = PaperAnnotation(
            id: "valid-hl",
            paperID: "paper-1",
            attachmentID: "att-1",
            kind: .highlight,
            color: .yellow,
            pageIndex: 0,
            rects: [NormalizedPDFRect(x: 0.12, y: 0.70, width: 0.70, height: 0.02)],
            quote: "We introduce Paper2Agent, an automated framework."
        )
        let legacyCorrupted = PaperAnnotation(
            id: "legacy-hl",
            paperID: "paper-1",
            attachmentID: "att-1",
            kind: .highlight,
            color: .blue,
            pageIndex: 0,
            rects: [NormalizedPDFRect(x: 0, y: 0, width: 1, height: 1)],
            quote: "The research paper is the traditional unit of scientific communication."
        )
        let bookmark = PaperAnnotation(
            id: "bm-1",
            paperID: "paper-1",
            attachmentID: "att-1",
            kind: .bookmark,
            color: .blue,
            pageIndex: 0
        )

        let rectSelection = PDFSelectionContext(
            paperID: "paper-1",
            attachmentID: "att-1",
            selectedText: "Paper2Agent",
            pageRange: 0...0,
            selectionRects: [NormalizedPDFRect(x: 0.25, y: 0.701, width: 0.12, height: 0.018)],
            rendererKind: .pdfJS
        )
        let matchedByRect = PaperAnnotation.matchingHighlights(
            for: rectSelection,
            in: [validHighlight, legacyCorrupted, bookmark],
            fallbackPageIndex: 0,
            fallbackAttachmentID: "att-1"
        )
        XCTAssertEqual(matchedByRect.map(\.id), ["valid-hl"])

        let legacySelection = PDFSelectionContext(
            paperID: "paper-1",
            attachmentID: "att-1",
            selectedText: "The research paper is   the traditional unit of scientific communication.",
            pageRange: 0...0,
            selectionRects: [NormalizedPDFRect(x: 0.15, y: 0.20, width: 0.60, height: 0.02)],
            rendererKind: .pdfJS
        )
        let matchedLegacy = PaperAnnotation.matchingHighlights(
            for: legacySelection,
            in: [validHighlight, legacyCorrupted, bookmark],
            fallbackPageIndex: 0,
            fallbackAttachmentID: "att-1"
        )
        XCTAssertEqual(matchedLegacy.map(\.id), ["legacy-hl"])
    }

    func testCreatePaperAnnotationUseCaseStripsOversizedRectsOnPersist() async throws {
        let root = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }

        let database = try SQLiteDatabase(url: root.appendingPathComponent("paperreader.sqlite"))
        let paperRepo = SQLitePaperRepository(database: database)
        let attachmentRepo = SQLiteAttachmentRepository(database: database)
        let annotationRepo = SQLitePaperAnnotationRepository(database: database)

        let now = Date()
        let paper = Paper(
            id: "p1",
            title: "Test Paper",
            authors: [],
            year: nil,
            venue: nil,
            doi: nil,
            abstract: nil,
            tags: [],
            mainAttachmentID: nil,
            createdAt: now,
            updatedAt: now
        )
        try await paperRepo.insert(paper)
        let attachment = Attachment(
            id: "a1",
            paperID: "p1",
            fileName: "main.pdf",
            fileType: .pdf,
            role: .paper,
            relativePath: "papers/p1/main.pdf",
            fileSize: 128,
            checksum: nil,
            createdAt: now
        )
        try await attachmentRepo.insert(attachment)

        let createUseCase = CreatePaperAnnotationUseCase(repository: annotationRepo)
        let validRect = NormalizedPDFRect(x: 0.12, y: 0.40, width: 0.50, height: 0.02)
        let fullPageRect = NormalizedPDFRect(x: 0, y: 0, width: 1, height: 1)
        let created = try await createUseCase.execute(
            paperID: "p1",
            attachmentID: "a1",
            kind: .highlight,
            color: .yellow,
            pageIndex: 0,
            rects: [validRect, fullPageRect],
            quote: "Test highlight"
        )

        XCTAssertEqual(created.rects, [validRect])
        let loaded = try await annotationRepo.list(paperID: "p1", attachmentID: "a1")
        XCTAssertEqual(loaded.count, 1)
        XCTAssertEqual(loaded[0].rects, [validRect])
    }

    func testDarkViewerScriptContainsTextNodeRectExtractionAndClickCancelSupport() throws {
        let root = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let pdfURL = root.appendingPathComponent("sample.pdf")
        try Data("%PDF-1.7\nfixture".utf8).write(to: pdfURL)

        let service = PDFJSRuntimeService(temporaryDirectory: root)
        defer { service.cleanupRuntimeFiles() }
        _ = try service.prepareViewer(documentURL: pdfURL, currentPage: 0, zoomScale: 1)

        let scriptResponse = try service.resourceResponse(for: URL(string: "\(PDFJSRuntimeService.scheme)://reader/viewer.js")!)
        let script = try XCTUnwrap(String(data: scriptResponse.data, encoding: .utf8))

        XCTAssertTrue(script.contains("NodeFilter.SHOW_TEXT"))
        XCTAssertTrue(script.contains("isOversizedHighlightRect"))
        XCTAssertTrue(script.contains("mergeNormalizedHighlightRects"))
        XCTAssertTrue(script.contains("paperReaderClearSelection"))
        XCTAssertTrue(script.contains("annotationClicked"))
        XCTAssertTrue(script.contains("annotationDismissed"))
    }

    private func temporaryDirectory() throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("PaperAnnotationHighlightTests", isDirectory: true)
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }
}
#endif
