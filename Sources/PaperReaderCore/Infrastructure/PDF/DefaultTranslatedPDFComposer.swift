//
//  DefaultTranslatedPDFComposer.swift
//  PaperReaderCore
//
//  作用：在未启用 BabelDOC 时作为基础全文翻译回退合成器，生成「左原页 + 右中文重排对照」PDF。
//  运行：由 TranslatePaperFullTextUseCase 在基础排版流水线最后一步调用。
//  输入：源 PDF URL 与包含译文块的 PDFTranslationPageLayout 数组。
//  输出：写入临时目录的宽幅双语对照 PDF 文件 URL。
//  注意事项：Core Text 排版在翻转坐标系下显式设置 textMatrix 与逐行 textPosition，内容溢出时自动续页绝不静默截断。
//

import CoreGraphics
import CoreText
import Foundation
import PDFKit

/// 译文 PDF 合成实现：左右对照版式——每页左半是原封不动的原 PDF 页（文字、图片、公式完整保留），
/// 右半是按阅读顺序重排的中文译文；右半放不下时把剩余译文续排到新的对照页，绝不静默丢内容。
public struct DefaultTranslatedPDFComposer: TranslatedPDFComposer {
    private enum LayoutPolicy {
        /// 原文页与译文页之间的装订线宽度
        static let gutterWidth: CGFloat = 24
        /// 译文栏内边距
        static let textMargin: CGFloat = 26
        /// 页面上下边距
        static let verticalMargin: CGFloat = 30
        /// 续排页双子栏间距
        static let subColumnGap: CGFloat = 20
        /// 续排页页首标注高度
        static let continuationHeaderHeight: CGFloat = 22
        static let baseFontSize: CGFloat = 10.5
        static let minimumFontSize: CGFloat = 7.0
        /// 段间距（相对字号）
        static let paragraphSpacingRatio: CGFloat = 0.55
        /// 行间距（固定附加值）
        static let lineSpacing: CGFloat = 1.5
        static let dividerGray: CGFloat = 0.78
        static let noteGray: CGFloat = 0.45
    }

    public init() {}

    public func compose(sourceURL: URL, pages: [PDFTranslationPageLayout]) async throws -> URL {
        try await Task.detached(priority: .utility) {
            try Self.composeSync(sourceURL: sourceURL, pages: pages)
        }.value
    }

    public func removeComposedDocument(at url: URL) {
        let directory = url.deletingLastPathComponent()
        try? FileManager.default.removeItem(at: directory)
    }

    // MARK: - 合成主流程

    private static func composeSync(sourceURL: URL, pages: [PDFTranslationPageLayout]) throws -> URL {
        guard let sourceDocument = PDFDocument(url: sourceURL) else {
            throw AppError.fileStorage("无法打开原始 PDF 进行译文合成。")
        }
        guard let firstPage = pages.first else {
            throw AppError.validation("没有可合成的页面。")
        }

        let fileStem = sanitizeFileName(sourceURL.deletingPathExtension().lastPathComponent)
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("PaperReaderTranslation-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let outputURL = directory.appendingPathComponent("\(fileStem)-中文翻译.pdf")

        // 页面尺寸在 context 级指定：beginPDFPage 附属字典里的 MediaBox 在 context 以 nil 创建时
        // 可能被 CGPDFContext 忽略，因此用首页的输出尺寸创建 context（常规论文页面尺寸统一），
        // 页字典里再传四数字数组兜底。
        var contextMediaBox = CGRect(x: 0, y: 0, width: outputPageWidth(of: firstPage), height: firstPage.pageHeight)
        guard let context = CGContext(
            outputURL as CFURL,
            mediaBox: &contextMediaBox,
            nil
        ) else {
            throw AppError.fileStorage("无法创建译文 PDF 文件。")
        }

        for layout in pages {
            guard layout.pageWidth > 0, layout.pageHeight > 0,
                  let sourcePage = sourceDocument.page(at: layout.pageIndex) else {
                continue
            }
            let pageWidth = CGFloat(layout.pageWidth)
            let pageHeight = CGFloat(layout.pageHeight)
            let outputWidth = outputPageWidth(of: layout)
            let paragraphs = layout.blocks
                .filter {
                    ($0.translatedText ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
                }
                .map { ($0.translatedText ?? "").trimmingCharacters(in: .whitespacesAndNewlines) }

            let primaryArea = primaryArea(pageWidth: pageWidth, pageHeight: pageHeight)

            // 右半栏整体放得下时优先单页放入（10.5 → 7pt 逐档尝试）；放不下则按 10.5pt 排，
            // 溢出内容续排到新的对照页，直到排完。
            let fontSize = fittedFontSize(paragraphs: paragraphs, area: primaryArea) ?? LayoutPolicy.baseFontSize
            var continuationCount = 0
            let placements = flowParagraphs(
                paragraphs: paragraphs,
                fontSize: fontSize,
                areaProvider: { index in
                    guard index > 0 else {
                        return primaryArea
                    }
                    continuationCount = max(continuationCount, index)
                    return continuationArea(pageWidth: pageWidth, outputWidth: outputWidth, pageHeight: pageHeight)
                }
            )

            // 第 1 张输出页：左原文 + 右译文
            beginPage(context: context, mediaBox: CGRect(x: 0, y: 0, width: outputWidth, height: pageHeight))
            context.setFillColor(CGColor(gray: 1, alpha: 1))
            context.fill(CGRect(x: 0, y: 0, width: outputWidth, height: pageHeight))
            if let pageRef = sourcePage.pageRef {
                context.saveGState()
                context.drawPDFPage(pageRef)
                context.restoreGState()
            }
            let dividerX = pageWidth + LayoutPolicy.gutterWidth / 2
            context.setStrokeColor(CGColor(gray: LayoutPolicy.dividerGray, alpha: 1))
            context.setLineWidth(0.6)
            context.move(to: CGPoint(x: dividerX, y: LayoutPolicy.verticalMargin / 2))
            context.addLine(to: CGPoint(x: dividerX, y: pageHeight - LayoutPolicy.verticalMargin / 2))
            context.strokePath()
            drawPlacements(
                context: context,
                placements: placements.filter { $0.pageOffset == 0 },
                pageHeight: pageHeight
            )
            context.endPDFPage()

            // 续排页：整页双子栏译文
            if continuationCount > 0 {
                for offset in 1...continuationCount {
                    beginPage(context: context, mediaBox: CGRect(x: 0, y: 0, width: outputWidth, height: pageHeight))
                    context.setFillColor(CGColor(gray: 1, alpha: 1))
                    context.fill(CGRect(x: 0, y: 0, width: outputWidth, height: pageHeight))
                    drawPlacements(
                        context: context,
                        placements: placements.filter { $0.pageOffset == offset },
                        pageHeight: pageHeight
                    )
                    drawContinuationHeader(
                        context: context,
                        text: "第 \(layout.pageIndex + 1) 页译文（续）",
                        pageHeight: pageHeight
                    )
                    context.endPDFPage()
                }
            }
        }
        context.closePDF()
        return outputURL
    }

    private static func beginPage(context: CGContext, mediaBox: CGRect) {
        let box = [mediaBox.minX, mediaBox.minY, mediaBox.maxX, mediaBox.maxY] as [CGFloat]
        context.beginPDFPage([kCGPDFContextMediaBox as String: box as CFArray] as CFDictionary)
    }

    private static func outputPageWidth(of layout: PDFTranslationPageLayout) -> CGFloat {
        CGFloat(layout.pageWidth) * 2 + LayoutPolicy.gutterWidth
    }

    // MARK: - 排版

    /// 单个排版区域：若干根等宽栏，栏内 y 自区域顶部向下累计。
    private struct FlowArea {
        let columnsX: [CGFloat]
        let columnWidth: CGFloat
        let top: CGFloat
        let height: CGFloat
    }

    private struct FlowPlacement {
        /// 0 = 对照页；≥1 = 第 N 张续排页
        let pageOffset: Int
        let line: CTLine
        let x: CGFloat
        let y: CGFloat
    }

    private static func primaryArea(pageWidth: CGFloat, pageHeight: CGFloat) -> FlowArea {
        FlowArea(
            columnsX: [pageWidth + LayoutPolicy.gutterWidth + LayoutPolicy.textMargin],
            columnWidth: pageWidth - LayoutPolicy.textMargin * 2,
            top: LayoutPolicy.verticalMargin,
            height: pageHeight - LayoutPolicy.verticalMargin * 2
        )
    }

    private static func continuationArea(pageWidth: CGFloat, outputWidth: CGFloat, pageHeight: CGFloat) -> FlowArea {
        let top = LayoutPolicy.verticalMargin + LayoutPolicy.continuationHeaderHeight
        let usableWidth = outputWidth - LayoutPolicy.textMargin * 2
        let columnWidth = (usableWidth - LayoutPolicy.subColumnGap) / 2
        return FlowArea(
            columnsX: [
                LayoutPolicy.textMargin,
                LayoutPolicy.textMargin + columnWidth + LayoutPolicy.subColumnGap
            ],
            columnWidth: columnWidth,
            top: top,
            height: pageHeight - top - LayoutPolicy.verticalMargin
        )
    }

    /// 在右半栏能整体放下时选择最大可用字号。
    private static func fittedFontSize(paragraphs: [String], area: FlowArea) -> CGFloat? {
        var fontSize = LayoutPolicy.baseFontSize
        while fontSize >= LayoutPolicy.minimumFontSize {
            let height = measureFlowHeight(paragraphs: paragraphs, fontSize: fontSize, width: area.columnWidth)
            if height <= area.height {
                return fontSize
            }
            fontSize -= 0.5
        }
        return nil
    }

    private static func measureFlowHeight(paragraphs: [String], fontSize: CGFloat, width: CGFloat) -> CGFloat {
        let paragraphSpacing = fontSize * LayoutPolicy.paragraphSpacingRatio
        var total: CGFloat = 0
        for (index, paragraph) in paragraphs.enumerated() {
            if index > 0 {
                total += paragraphSpacing
            }
            for line in makeLines(text: paragraph, fontSize: fontSize, width: width) {
                var ascent: CGFloat = 0
                var descent: CGFloat = 0
                var leading: CGFloat = 0
                _ = CTLineGetTypographicBounds(line, &ascent, &descent, &leading)
                total += ascent + descent + LayoutPolicy.lineSpacing
            }
        }
        return total
    }

    /// 把段落流式排进区域序列：区域 0 是对照页右半栏，之后按需生成续排页。
    /// 每行都按当前栏宽现场断行，跨栏/跨页时自动重新断行；极端几何下放不下会强制放置，保证推进。
    private static func flowParagraphs(
        paragraphs: [String],
        fontSize: CGFloat,
        areaProvider: (Int) -> FlowArea
    ) -> [FlowPlacement] {
        let paragraphSpacing = fontSize * LayoutPolicy.paragraphSpacingRatio
        var placements: [FlowPlacement] = []
        var areaIndex = 0
        var columnIndex = 0
        var cursorY: CGFloat = 0

        for (paragraphIndex, paragraph) in paragraphs.enumerated() {
            let attributed = makeAttributedString(text: paragraph, fontSize: fontSize)
            let typesetter = CTTypesetterCreateWithAttributedString(attributed)
            let totalLength = attributed.length
            var start = 0
            var isParagraphStart = true

            while start < totalLength {
                let area = areaProvider(areaIndex)
                var breakLength = CTTypesetterSuggestLineBreak(typesetter, start, Double(area.columnWidth))
                if breakLength <= 0 {
                    breakLength = totalLength - start
                }
                let line = CTTypesetterCreateLine(typesetter, CFRange(location: start, length: breakLength))
                var ascent: CGFloat = 0
                var descent: CGFloat = 0
                var leading: CGFloat = 0
                _ = CTLineGetTypographicBounds(line, &ascent, &descent, &leading)

                // 段前距：仅当段落首行不在区域顶部时
                if isParagraphStart, paragraphIndex > 0, cursorY > 0 {
                    cursorY += paragraphSpacing
                }

                if cursorY + ascent + descent > area.height {
                    // 装不下：换下一栏 / 下一页，并在新栏宽下重新断行
                    columnIndex += 1
                    if columnIndex >= area.columnsX.count {
                        areaIndex += 1
                        columnIndex = 0
                    }
                    cursorY = 0
                    let nextArea = areaProvider(areaIndex)
                    if nextArea.height >= ascent + descent {
                        continue
                    }
                    // 极端几何（新栏连一行都放不下）：强制放置当前行，保证推进
                    placements.append(FlowPlacement(
                        pageOffset: areaIndex,
                        line: line,
                        x: nextArea.columnsX[columnIndex],
                        y: nextArea.top + cursorY + ascent
                    ))
                    cursorY = ascent + descent + LayoutPolicy.lineSpacing
                    start += breakLength
                    isParagraphStart = false
                    continue
                }

                placements.append(FlowPlacement(
                    pageOffset: areaIndex,
                    line: line,
                    x: area.columnsX[columnIndex],
                    y: area.top + cursorY + ascent
                ))
                cursorY += ascent + descent + LayoutPolicy.lineSpacing
                start += breakLength
                isParagraphStart = false
            }
        }
        return placements
    }

    private static func makeLines(text: String, fontSize: CGFloat, width: CGFloat) -> [CTLine] {
        let attributed = makeAttributedString(text: text, fontSize: fontSize)
        let typesetter = CTTypesetterCreateWithAttributedString(attributed)
        let totalLength = attributed.length
        var lines: [CTLine] = []
        var start = 0
        while start < totalLength {
            var breakLength = CTTypesetterSuggestLineBreak(typesetter, start, Double(width))
            if breakLength <= 0 {
                breakLength = totalLength - start
            }
            lines.append(CTTypesetterCreateLine(typesetter, CFRange(location: start, length: breakLength)))
            start += breakLength
        }
        return lines
    }

    private static func makeAttributedString(text: String, fontSize: CGFloat) -> NSMutableAttributedString {
        let font = CTFontCreateWithName("PingFang SC" as CFString, fontSize, nil)
        let attributed = NSMutableAttributedString(string: text)
        let range = NSRange(location: 0, length: (text as NSString).length)
        attributed.addAttribute(
            NSAttributedString.Key(kCTFontAttributeName as String),
            value: font,
            range: range
        )
        attributed.addAttribute(
            NSAttributedString.Key(kCTForegroundColorAttributeName as String),
            value: CGColor(gray: 0, alpha: 1),
            range: range
        )
        return attributed
    }

    // MARK: - 绘制

    private static func drawPlacements(
        context: CGContext,
        placements: [FlowPlacement],
        pageHeight: CGFloat
    ) {
        guard !placements.isEmpty else {
            return
        }
        context.saveGState()
        context.translateBy(x: 0, y: pageHeight)
        context.scaleBy(x: 1, y: -1)
        for placement in placements {
            context.textMatrix = CGAffineTransform(scaleX: 1, y: -1)
            context.textPosition = CGPoint(x: placement.x, y: placement.y)
            CTLineDraw(placement.line, context)
        }
        context.restoreGState()
    }

    private static func drawContinuationHeader(
        context: CGContext,
        text: String,
        pageHeight: CGFloat
    ) {
        let font = CTFontCreateWithName("PingFang SC" as CFString, 9, nil)
        let attributed = NSMutableAttributedString(string: text)
        let range = NSRange(location: 0, length: (text as NSString).length)
        attributed.addAttribute(
            NSAttributedString.Key(kCTFontAttributeName as String),
            value: font,
            range: range
        )
        attributed.addAttribute(
            NSAttributedString.Key(kCTForegroundColorAttributeName as String),
            value: CGColor(gray: LayoutPolicy.noteGray, alpha: 1),
            range: range
        )
        let line = CTLineCreateWithAttributedString(attributed)
        context.saveGState()
        context.translateBy(x: 0, y: pageHeight)
        context.scaleBy(x: 1, y: -1)
        context.textMatrix = CGAffineTransform(scaleX: 1, y: -1)
        context.textPosition = CGPoint(
            x: LayoutPolicy.textMargin,
            y: LayoutPolicy.verticalMargin + LayoutPolicy.continuationHeaderHeight - 10
        )
        CTLineDraw(line, context)
        context.restoreGState()
    }

    private static func sanitizeFileName(_ name: String) -> String {
        let invalid = CharacterSet(charactersIn: "/:\\?%*|\"<>")
        let cleaned = name.components(separatedBy: invalid).joined(separator: "-")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return cleaned.isEmpty ? "translation" : cleaned
    }
}
