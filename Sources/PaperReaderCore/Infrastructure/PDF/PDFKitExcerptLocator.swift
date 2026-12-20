import Foundation
import PDFKit

public struct PDFKitExcerptLocator: PDFExcerptLocating {
    public init() {}

    public func rectangles(in url: URL, pageIndex: Int, excerpt: String) async throws -> [NormalizedPDFRect] {
        try Task.checkCancellation()
        guard pageIndex >= 0, let document = PDFDocument(url: url),
              pageIndex < document.pageCount, let page = document.page(at: pageIndex),
              let text = page.string, let range = SourceExcerptMatch.uniqueRange(of: excerpt, in: text),
              NSMaxRange(range) <= page.numberOfCharacters,
              let selection = page.selection(for: range),
              let selected = selection.string,
              selected.split(whereSeparator: \.isWhitespace) == excerpt.split(whereSeparator: \.isWhitespace) else {
            return []
        }
        try Task.checkCancellation()
        return PDFKitHighlightGeometry.rectangles(for: selection, primaryPage: page)
    }
}

/// 与手动划词共用左下角原点的 mediaBox 归一化规则。
enum PDFKitHighlightGeometry {
    static func rectangles(for selection: PDFSelection, primaryPage: PDFPage?) -> [NormalizedPDFRect] {
        guard let page = primaryPage ?? selection.pages.first else { return [] }
        let pageBounds = page.bounds(for: .mediaBox)
        guard pageBounds.width > 0, pageBounds.height > 0 else { return [] }

        func normalized(_ bounds: CGRect) -> NormalizedPDFRect {
            let left = max(0, min(1, (bounds.minX - pageBounds.minX) / pageBounds.width))
            let right = max(0, min(1, (bounds.maxX - pageBounds.minX) / pageBounds.width))
            let bottom = max(0, min(1, (bounds.minY - pageBounds.minY) / pageBounds.height))
            let top = max(0, min(1, (bounds.maxY - pageBounds.minY) / pageBounds.height))
            return NormalizedPDFRect(x: left, y: bottom, width: right - left, height: top - bottom)
        }

        var rects = selection.selectionsByLine().compactMap { line -> NormalizedPDFRect? in
            guard line.pages.contains(page) else { return nil }
            let rect = normalized(line.bounds(for: page))
            return rect.isEmpty ? nil : rect
        }
        if rects.isEmpty { rects = [normalized(selection.bounds(for: page))] }
        return NormalizedPDFRect.sanitizedHighlightRects(rects)
    }
}
