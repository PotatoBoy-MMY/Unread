/// 两个阅读引擎共用的绘制数据。仅比较会影响页面显示或点击命中的字段。
struct PDFHighlightIndex {
    struct Highlight: Equatable {
        let id: String
        let color: PaperHighlightColor
        let rects: [NormalizedPDFRect]
    }

    private var source: [PaperAnnotation] = []
    private var attachmentID: String?
    private var pages: [Int: [Highlight]] = [:]

    var isEmpty: Bool { pages.isEmpty }

    subscript(page: Int) -> [Highlight] { pages[page] ?? [] }

    /// 返回需要替换的页码，包括最后一条高亮被移除的页面。
    mutating func update(_ annotations: [PaperAnnotation], attachmentID: String?) -> Set<Int> {
        guard self.attachmentID != attachmentID || source != annotations else { return [] }
        self.attachmentID = attachmentID
        source = annotations

        var next: [Int: [Highlight]] = [:]
        for item in annotations where attachmentID == nil || item.attachmentID == attachmentID {
            let rects = NormalizedPDFRect.sanitizedHighlightRects(item.rects)
            guard !rects.isEmpty else { continue }
            next[item.pageIndex, default: []].append(Highlight(id: item.id, color: item.color, rects: rects))
        }
        let changed = Set(pages.keys).union(next.keys).filter { pages[$0] != next[$0] }
        pages = next
        return changed
    }
}
