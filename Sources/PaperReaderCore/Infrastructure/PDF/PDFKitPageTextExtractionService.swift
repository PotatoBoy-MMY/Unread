//
//  PDFKitPageTextExtractionService.swift
//  PaperReaderCore
//
//  作用：基于 PDFKit 逐页提取 PDF 文本，当某页为扫描图片导致内嵌文本稀疏时自动回退到 macOS Vision OCR。
//  运行：由文本索引与全文摘要模块调用。
//  输入：本地 PDF 文件 URL。
//  输出：每页对应页码和文本内容的 PaperTextPage 数组。
//  注意事项：仅在单页非空白字符少于阈值时触发 Vision OCR，不影响正常可复制 PDF 的索引速度。
//

import Foundation
import PDFKit

public struct PDFKitPageTextExtractionService: PDFPageTextExtractionService {
    public let extractorVersion = "pdfkit-page-text.v2-ocr"
    private let enableOCRFallback: Bool

    public init(enableOCRFallback: Bool = true) {
        self.enableOCRFallback = enableOCRFallback
    }

    public func pages(from url: URL) async throws -> [PaperTextPage] {
        let allowOCR = enableOCRFallback
        try Task.checkCancellation()
        let task = Task.detached(priority: .utility) { () throws -> [PaperTextPage] in
            guard let document = PDFDocument(url: url) else {
                throw AppError.fileStorage("Unable to open PDF for page text extraction.")
            }

            guard document.pageCount > 0 else {
                return []
            }

            var pages: [PaperTextPage] = []
            for index in 0..<document.pageCount {
                try Task.checkCancellation()
                guard let page = document.page(at: index) else {
                    continue
                }
                var text = (page.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                if allowOCR && VisionPDFOCRService.isSparseText(text) {
                    let ocrText = VisionPDFOCRService.recognizeText(on: page).trimmingCharacters(in: .whitespacesAndNewlines)
                    if !ocrText.isEmpty {
                        text = ocrText
                    }
                }
                guard !text.isEmpty else {
                    continue
                }
                pages.append(PaperTextPage(pageIndex: index, text: text, characterCount: text.count))
            }
            try Task.checkCancellation()
            return pages
        }
        return try await withTaskCancellationHandler {
            try await task.value
        } onCancel: {
            task.cancel()
        }
    }
}
