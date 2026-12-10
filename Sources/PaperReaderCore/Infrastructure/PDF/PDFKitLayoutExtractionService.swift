//
//  PDFKitLayoutExtractionService.swift
//  PaperReaderCore
//
//  作用：抽取 PDF 每页的段落级版面块与坐标，并在嵌入文本层稀疏时可选调用 macOS Vision OCR 回退识别扫描页。
//  运行：由基础全文翻译排版流水线调用。
//  输入：本地 PDF 文件 URL，以及可选 OCR 开关与目标页码子集。
//  输出：每页包含 PDFLayoutBlock 的 PDFTranslationPageLayout 数组。
//  注意事项：Vision OCR 返回的坐标系同为左下角原点，可直接合成为译文排版参考块。
//

import Foundation
import PDFKit

/// 基于 PDFKit 的版面抽取实现：用整页 selection 拆出行级文本与位置，再合并为段落块。
public struct PDFKitLayoutExtractionService: PDFLayoutExtractionService {
    public init() {}

    public func extractPageLayouts(from url: URL) async throws -> [PDFTranslationPageLayout] {
        try await extractPageLayouts(from: url, enableOCRFallback: true, pageIndices: nil)
    }

    public func extractPageLayouts(
        from url: URL,
        enableOCRFallback: Bool,
        pageIndices: Set<Int>?
    ) async throws -> [PDFTranslationPageLayout] {
        try await Task.detached(priority: .utility) {
            guard let document = PDFDocument(url: url) else {
                throw AppError.fileStorage("无法打开 PDF 文件进行版面抽取。")
            }
            guard document.pageCount > 0 else {
                return []
            }

            var pages: [PDFTranslationPageLayout] = []
            for index in 0..<document.pageCount {
                if let pageIndices, !pageIndices.contains(index) {
                    continue
                }
                guard let page = document.page(at: index) else {
                    continue
                }
                let mediaBox = page.bounds(for: .mediaBox)
                var lines: [PDFLayoutLine] = []
                if let pageSelection = page.selection(for: mediaBox) {
                    for lineSelection in pageSelection.selectionsByLine() {
                        let text = (lineSelection.string ?? "")
                            .trimmingCharacters(in: .whitespacesAndNewlines)
                        guard !text.isEmpty else {
                            continue
                        }
                        let bounds = lineSelection.bounds(for: page)
                        lines.append(PDFLayoutLine(
                            text: text,
                            rect: PDFLayoutRect(
                                x: bounds.minX,
                                y: bounds.minY,
                                width: bounds.width,
                                height: bounds.height
                            )
                        ))
                    }
                }
                if enableOCRFallback && VisionPDFOCRService.isSparseText(lines.map(\.text).joined()) {
                    let ocrLines = VisionPDFOCRService.recognizeLines(on: page)
                    if !ocrLines.isEmpty {
                        lines = ocrLines
                    }
                }
                pages.append(PDFTranslationPageLayout(
                    pageIndex: index,
                    pageWidth: mediaBox.width,
                    pageHeight: mediaBox.height,
                    blocks: PDFLayoutBlockGrouper.groupLines(lines: lines, pageIndex: index)
                ))
            }
            return pages
        }.value
    }
}
