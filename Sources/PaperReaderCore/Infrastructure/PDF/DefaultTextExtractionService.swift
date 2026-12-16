import Foundation

public final class DefaultTextExtractionService: TextExtractionService, @unchecked Sendable {
    private let pdfTextExtractionService: PDFTextExtractionService
    private let pdfPageTextExtractionService: PDFPageTextExtractionService?
    private let maxPlainTextBytes: Int

    public init(
        pdfTextExtractionService: PDFTextExtractionService,
        pdfPageTextExtractionService: PDFPageTextExtractionService? = nil,
        maxPlainTextBytes: Int = 2_000_000
    ) {
        self.pdfTextExtractionService = pdfTextExtractionService
        self.pdfPageTextExtractionService = pdfPageTextExtractionService
        self.maxPlainTextBytes = max(1_024, maxPlainTextBytes)
    }

    public func descriptor(for attachment: Attachment) -> TextExtractionDescriptor {
        let sourceKind = PaperTextSourceKind.classify(attachment: attachment)
        switch sourceKind {
        case .paperPDF, .supplementaryPDF:
            return TextExtractionDescriptor(
                sourceKind: sourceKind,
                extractorVersion: pdfPageTextExtractionService?.extractorVersion ?? "full-document-text.v1",
                isIndexable: true
            )
        case .markdown:
            return TextExtractionDescriptor(
                sourceKind: sourceKind,
                extractorVersion: "plain-text-markdown.v1",
                isIndexable: true
            )
        case .plainText:
            return TextExtractionDescriptor(
                sourceKind: sourceKind,
                extractorVersion: "plain-text.v1",
                isIndexable: true
            )
        case .ocr:
            return TextExtractionDescriptor(
                sourceKind: sourceKind,
                extractorVersion: "vision-image.v1",
                isIndexable: true
            )
        case .unsupported:
            return TextExtractionDescriptor(
                sourceKind: sourceKind,
                extractorVersion: "unsupported.v1",
                isIndexable: false,
                unsupportedReason: "当前文件类型不可索引。"
            )
        }
    }

    public func pages(from url: URL, attachment: Attachment) async throws -> [PaperTextPage] {
        let descriptor = descriptor(for: attachment)
        guard descriptor.isIndexable else {
            throw AppError.validation(descriptor.unsupportedReason ?? "当前文件类型不可索引。")
        }

        switch descriptor.sourceKind {
        case .paperPDF, .supplementaryPDF:
            if let pdfPageTextExtractionService {
                return try await pdfPageTextExtractionService.pages(from: url)
            }
            let text = try await pdfTextExtractionService.text(from: url, pageRange: nil, maxCharacters: Int.max)
            return [PaperTextPage(pageIndex: 0, text: text)]
        case .markdown, .plainText:
            return [PaperTextPage(pageIndex: 0, text: try plainText(from: url))]
        case .ocr:
            try Task.checkCancellation()
            let data = try LocalFileStorageService.readAttachment(at: url, limit: 64 * 1024 * 1024)
            let text = try VisionPDFOCRService.recognizeImage(data)
            return [PaperTextPage(pageIndex: 0, text: text)]
        case .unsupported:
            throw AppError.validation(descriptor.unsupportedReason ?? "当前文件类型不可索引。")
        }
    }

    private func plainText(from url: URL) throws -> String {
        let data: Data
        do {
            data = try LocalFileStorageService.readAttachment(at: url, limit: maxPlainTextBytes)
        } catch CocoaError.fileReadTooLarge {
            throw AppError.validation("文本附件超过当前大小上限。")
        }
        if data.starts(with: [0xff, 0xfe]) || data.starts(with: [0xfe, 0xff]) {
            if let text = String(data: data, encoding: .utf16) { return text }
        } else if let text = String(data: data, encoding: .utf8), !text.contains("\0") {
            return text.hasPrefix("\u{feff}") ? String(text.dropFirst()) : text
        } else if data.contains(0), data.count.isMultiple(of: 2) {
            let encoding: String.Encoding = data.first == 0 ? .utf16BigEndian : .utf16LittleEndian
            if let text = String(data: data, encoding: encoding) { return text }
        }
        throw AppError.validation("文本附件编码不受支持。")
    }
}
