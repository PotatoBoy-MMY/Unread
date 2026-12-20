//
//  ContextReference.swift
//  PaperReaderCore
//
//  作用：定义 PDF 阅读选区与对话上下文引用实体，承载选区文本、页码范围与归一化高亮区域。
//  运行：由 PDFKit / Dark PDF.js 选中事件产生，用于 AI 提问、划词翻译与高亮批注创建。
//  输入：论文 ID、附件 ID、选中文本、页码范围、归一化矩形列表与渲染引擎标识。
//  输出：PDFSelectionContext 与 ContextReference 领域实体。
//  注意事项：selectionRects 默认为空数组以保持历史调用点与反序列化完全兼容。
//

import Foundation

public enum ContextReferenceType: String, Codable, Sendable {
    case pdfSelection
}

public enum PDFRendererKind: String, Codable, Sendable {
    case pdfKit
    case pdfJS
    case text
}

public struct PDFSelectionContext: Identifiable, Equatable, Sendable {
    public let id: String
    public let paperID: String
    public let attachmentID: String?
    public var selectedText: String
    public var pageRange: ClosedRange<Int>?
    public var selectionRects: [NormalizedPDFRect]
    public var rendererKind: PDFRendererKind
    public var createdAt: Date

    public init(
        id: String = UUID().uuidString,
        paperID: String,
        attachmentID: String?,
        selectedText: String,
        pageRange: ClosedRange<Int>?,
        selectionRects: [NormalizedPDFRect] = [],
        rendererKind: PDFRendererKind,
        createdAt: Date = Date()
    ) {
        self.id = id
        self.paperID = paperID
        self.attachmentID = attachmentID
        self.selectedText = selectedText
        self.pageRange = pageRange
        self.selectionRects = selectionRects
        self.rendererKind = rendererKind
        self.createdAt = createdAt
    }
}

public struct ContextReference: Identifiable, Codable, Equatable, Sendable {
    public let id: String
    public let type: ContextReferenceType
    public let paperID: String
    public let attachmentID: String?
    public let pageStart: Int?
    public let pageEnd: Int?
    public let quote: String
    public let selectionRects: [NormalizedPDFRect]?
    public let createdAt: Date

    public init(
        id: String = UUID().uuidString,
        type: ContextReferenceType = .pdfSelection,
        paperID: String,
        attachmentID: String?,
        pageStart: Int?,
        pageEnd: Int?,
        quote: String,
        selectionRects: [NormalizedPDFRect]? = nil,
        createdAt: Date = Date()
    ) {
        self.id = id
        self.type = type
        self.paperID = paperID
        self.attachmentID = attachmentID
        self.pageStart = pageStart
        self.pageEnd = pageEnd
        self.quote = quote
        self.selectionRects = selectionRects
        self.createdAt = createdAt
    }

    public init(selection: PDFSelectionContext) {
        self.init(
            id: selection.id,
            type: .pdfSelection,
            paperID: selection.paperID,
            attachmentID: selection.attachmentID,
            pageStart: selection.pageRange?.lowerBound,
            pageEnd: selection.pageRange?.upperBound,
            quote: selection.selectedText,
            selectionRects: selection.selectionRects.isEmpty ? nil : selection.selectionRects,
            createdAt: selection.createdAt
        )
    }
}

