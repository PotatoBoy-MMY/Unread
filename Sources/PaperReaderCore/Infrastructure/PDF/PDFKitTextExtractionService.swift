import Foundation
import PDFKit

public struct PDFKitTextExtractionService: PDFTextExtractionService {
    public init() {}

    public func text(from url: URL, pageRange: ClosedRange<Int>?, maxCharacters: Int) async throws -> String {
        try await Task.detached(priority: .utility) {
            guard maxCharacters > 0 else {
                return ""
            }
            guard let document = PDFDocument(url: url) else {
                throw AppError.fileStorage("Unable to open PDF for text extraction.")
            }

            let pageCount = document.pageCount
            guard pageCount > 0 else {
                return ""
            }

            let range = pageRange ?? 0...(pageCount - 1)
            let start = max(0, range.lowerBound)
            guard start < pageCount else {
                return ""
            }
            let end = min(pageCount - 1, max(start, range.upperBound))
            var chunks: [String] = []
            var remaining = maxCharacters

            for index in start...end where remaining > 0 {
                guard let page = document.page(at: index), let pageText = page.string else {
                    continue
                }
                let normalized = pageText.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !normalized.isEmpty else {
                    continue
                }
                let piece = String(normalized.prefix(remaining))
                chunks.append(piece)
                remaining -= piece.count
            }

            return chunks.joined(separator: "\n\n")
        }.value
    }
}
