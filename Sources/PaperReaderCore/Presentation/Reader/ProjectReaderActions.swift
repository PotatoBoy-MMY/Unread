import Foundation

/// 工作台拥有对话与文档导航，左右两侧阅读器只上报自己当前的文件与选择。
@MainActor
struct ProjectReaderActions {
    let isFocused: Bool
    let onPosition: (ProjectReadingLocation) -> Void
    let onQuote: (PDFSelectionContext) -> Void
    let onImage: (Data, ProjectReadingLocation) -> Void
    let onOpenAttachment: (String) -> Void
    let captureToken: UUID
    let highlight: ProjectReaderHighlight?
}

struct ProjectReaderHighlight: Equatable, Sendable {
    let excerpt: String
    let rects: [NormalizedPDFRect]
    let pageIndex: Int?
}

/// 同一处来源可以反复点击；切换文件或发起新跳转会取消前一次定位。
struct ProjectHighlightRequest: Equatable, Sendable {
    let navigationToken: UUID
    let attachmentID: String
    let highlight: ProjectReaderHighlight
}

extension ReaderViewModel {
    var readingLocation: ProjectReadingLocation? {
        guard let paper, let attachment else { return nil }
        return ProjectReadingLocation(
            paperID: paper.id, attachmentID: attachment.id,
            pageIndex: attachment.previewKind == .pdf ? currentPage : nil
        )
    }
}
