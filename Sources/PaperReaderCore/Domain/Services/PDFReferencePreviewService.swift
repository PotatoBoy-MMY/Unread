//
//  PDFReferencePreviewService.swift
//  PaperReaderCore
//
//  作用：定义 PDF 文内引用与图表交叉引用的悬浮预览领域模型与解析服务协议。
//  运行：由 DefaultPDFReferencePreviewService 实现，在用户选中包含 [12] / Figure N / Table N 文本或点击引用时调用。
//  输入：待解析的引用文本片段、paperID 与 attachmentID。
//  输出：包含目标类别、参考文献条目或图表标题摘要及建议跳转页码的 PDFReferencePreview。
//  注意事项：采用异步可选返回，索引未就绪时安全返回 nil 而不阻塞阅读流程。
//

import Foundation

public enum PDFReferenceKind: String, Equatable, Sendable {
    case citation
    case figure
    case table
    case section

    public var displayName: String {
        switch self {
        case .citation:
            return "参考文献预览"
        case .figure:
            return "插图引用预览"
        case .table:
            return "表格引用预览"
        case .section:
            return "章节引用预览"
        }
    }
}

public struct PDFReferencePreview: Equatable, Sendable {
    public let label: String
    public let kind: PDFReferenceKind
    public let snippet: String
    public let targetPageIndex: Int?

    public init(label: String, kind: PDFReferenceKind, snippet: String, targetPageIndex: Int?) {
        self.label = label
        self.kind = kind
        self.snippet = snippet
        self.targetPageIndex = targetPageIndex
    }
}

public protocol PDFReferencePreviewService: Sendable {
    func resolvePreview(for text: String, paperID: String, attachmentID: String) async -> PDFReferencePreview?
}
