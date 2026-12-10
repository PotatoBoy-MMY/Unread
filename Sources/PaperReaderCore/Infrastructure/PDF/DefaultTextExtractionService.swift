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
                extractorVersion: "ocr-placeholder.v1",
                isIndexable: false,
                unsupportedReason: "OCR 索引接口已预留，当前版本尚未启用。"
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
        case .ocr, .unsupported:
            throw AppError.validation(descriptor.unsupportedReason ?? "当前文件类型不可索引。")
        }
    }

    private func plainText(from url: URL) throws -> String {
        let fileSize = try plainTextFileSize(at: url)
        guard fileSize <= maxPlainTextBytes else {
            throw AppError.validation("文本附件超过当前索引大小上限。")
        }

        let handle = try FileHandle(forReadingFrom: url)
        defer {
            try? handle.close()
        }
        let data = try handle.read(upToCount: maxPlainTextBytes + 1) ?? Data()
        guard data.count <= maxPlainTextBytes else {
            throw AppError.validation("文本附件超过当前索引大小上限。")
        }
        for encoding in [String.Encoding.utf8, .unicode, .utf16LittleEndian, .utf16BigEndian] {
            if let text = String(data: data, encoding: encoding) {
                return text
            }
        }
        throw AppError.validation("文本附件编码不受支持。")
    }

    private func plainTextFileSize(at url: URL) throws -> Int {
        let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
        let size = attributes[.size] as? NSNumber
        return size?.intValue ?? 0
    }
}
