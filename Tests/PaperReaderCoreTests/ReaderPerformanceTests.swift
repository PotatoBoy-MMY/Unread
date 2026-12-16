#if canImport(XCTest)
import AppKit
import CoreText
import PDFKit
import XCTest
@testable import PaperReaderCore

final class ReaderPerformanceTests: XCTestCase {
    func testOnlyTwoMostRecentlyVisitedTabsKeepTheirRenderer() {
        var tabs = ReaderTabRecency()
        let ids = (0..<12).map { _ in UUID().uuidString }
        for id in ids { tabs.activate(id) }
        XCTAssertEqual(ids.filter { tabs.keepsRenderer(for: $0) }, Array(ids.suffix(2)))
        tabs.activate(ids[2])
        tabs.activate(ids[2])
        XCTAssertEqual(ids.filter { tabs.keepsRenderer(for: $0) }, [ids[2], ids[11]])
        tabs.remove(ids[2])
        XCTAssertEqual(tabs.lastActiveID, ids[11])
        tabs.remove(ids[11])
        XCTAssertNil(tabs.lastActiveID)
    }

    func testHighlightChangesOnlyInvalidateAffectedPages() {
        var index = PDFHighlightIndex()
        let paper = UUID().uuidString
        let attachment = UUID().uuidString
        let other = UUID().uuidString
        let line = NormalizedPDFRect(x: 0.15, y: 0.6, width: 0.5, height: 0.025)
        let invalid = NormalizedPDFRect(x: 0, y: 0, width: 1, height: 1)
        var first = PaperAnnotation(paperID: paper, attachmentID: attachment, kind: .highlight,
                                    pageIndex: 2, rects: [line, invalid])
        let second = PaperAnnotation(paperID: paper, attachmentID: attachment, kind: .highlight,
                                     pageIndex: 380, rects: [line])
        let foreign = PaperAnnotation(paperID: paper, attachmentID: other, kind: .highlight,
                                      pageIndex: 3, rects: [line])
        XCTAssertEqual(index.update([first, second, foreign], attachmentID: attachment), [2, 380])
        XCTAssertEqual(index[2].first?.rects, [line])
        XCTAssertTrue(index.update([first, second, foreign], attachmentID: attachment).isEmpty)
        first.comment = "批注文字"
        XCTAssertTrue(index.update([first, second, foreign], attachmentID: attachment).isEmpty)
        first.color = .green
        XCTAssertEqual(index.update([first, second, foreign], attachmentID: attachment), [2])
        first.pageIndex = 7
        XCTAssertEqual(index.update([first, second, foreign], attachmentID: attachment), [2, 7])
        XCTAssertTrue(index[2].isEmpty)
        XCTAssertEqual(index.update([first, second, foreign], attachmentID: other), [3, 7, 380])
        XCTAssertEqual(index.update([], attachmentID: other), [3])
        XCTAssertTrue(index.isEmpty)
    }

    @MainActor
    func testMarkdownFlushesFinalTextAndDropsPendingUpdatesOnReuse() async throws {
        let id = UUID().uuidString
        let initial = ChatMarkdownCache.Input(id: id, content: "开始", rendersMarkdown: true, isStreaming: true)
        let cache = ChatMarkdownCache(initial)
        cache.update(.init(id: id, content: "中间", rendersMarkdown: true, isStreaming: true))
        XCTAssertEqual(cache.rendered, initial)
        let final = ChatMarkdownCache.Input(id: id, content: "# 完成", rendersMarkdown: true, isStreaming: false)
        cache.update(final)
        XCTAssertEqual(cache.rendered, final)
        XCTAssertEqual(cache.blocks.count, 1)
        cache.update(.init(id: id, content: "过期", rendersMarkdown: true, isStreaming: true))
        let other = ChatMarkdownCache.Input(id: UUID().uuidString, content: "原文", rendersMarkdown: false, isStreaming: false)
        cache.update(other)
        try await Task.sleep(nanoseconds: 100_000_000)
        XCTAssertEqual(cache.rendered, other)
        XCTAssertTrue(cache.blocks.isEmpty)
    }

    @MainActor
    func testNativeSearchReturnsOnlyTheFinalQuery() async throws {
        var state = PDFSearchState(query: "stale", currentMatchIndex: 1, totalMatches: 2, isVisible: true)
        state.query = "reader"
        XCTAssertTrue(state.isSearching)
        XCTAssertEqual(state.totalMatches, 0)
        state.query = ""
        XCTAssertFalse(state.isSearching)
        XCTAssertEqual(state.matchStatusText, "")

        let data = NSMutableData()
        let consumer = try XCTUnwrap(CGDataConsumer(data: data as CFMutableData))
        var bounds = CGRect(x: 0, y: 0, width: 400, height: 400)
        let context = try XCTUnwrap(CGContext(consumer: consumer, mediaBox: &bounds, nil))
        context.beginPDFPage(nil)
        context.textPosition = CGPoint(x: 50, y: 250)
        let text = NSAttributedString(string: "Reader example", attributes: [.font: NSFont.systemFont(ofSize: 14)])
        CTLineDraw(CTLineCreateWithAttributedString(text), context)
        context.endPDFPage()
        context.closePDF()
        let document = try XCTUnwrap(PDFDocument(data: data as Data))
        let cancelled = PDFKitFindSession(document: document, query: "example") { _ in XCTFail("旧查询不应回调") }
        cancelled.cancel()
        var result: [PDFSelection]?
        let session = PDFKitFindSession(document: document, query: "reader") { result = $0 }
        defer { session.cancel() }
        for _ in 0..<150 {
            if result != nil { break }
            try await Task.sleep(nanoseconds: 20_000_000)
        }
        XCTAssertEqual(result?.count, 1)
        XCTAssertEqual(result?.first?.string?.lowercased(), "reader")
    }

    @MainActor
    func testChatThumbnailIsDownsampledWithoutChangingOriginal() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let storage = LocalFileStorageService(baseURL: root)
        let context = try XCTUnwrap(CGContext(
            data: nil, width: 1600, height: 800, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        let bitmap = NSBitmapImageRep(cgImage: try XCTUnwrap(context.makeImage()))
        let data = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
        let url = try storage.saveData(data, relativePath: "chat-images/\(UUID().uuidString).png")
        let cache = ChatImageThumbnailCache()
        let result = await cache.image(for: url)
        let image = try XCTUnwrap(result)
        XCTAssertLessThanOrEqual(image.width, 440)
        XCTAssertLessThanOrEqual(abs(image.width - image.height * 2), 1)
        XCTAssertEqual(try Data(contentsOf: url), data)
    }
}
#endif
