//
//  PaperAnnotationUseCases.swift
//  PaperReaderCore
//
//  作用：提供 PDF 高亮、批注与书签的列表查询、创建、编辑、删除及导出 Markdown 摘要用例。
//  运行：由 ReaderViewModel 与 AppContainer 调用，隔离 UI 与底层仓储细节。
//  输入：paperID、attachmentID、页码索引、归一化选区矩形、颜色、摘录文本与批注内容。
//  输出：PaperAnnotation 实体或按页组织好的 Markdown 汇总文本。
//  注意事项：书签以 PaperAnnotation(kind: .bookmark, rects: []) 统一存储，方便与高亮和批注共同索引与跳转。
//

import Foundation

public struct ListPaperAnnotationsUseCase: Sendable {
    private let repository: PaperAnnotationRepository

    public init(repository: PaperAnnotationRepository) {
        self.repository = repository
    }

    public func execute(paperID: String, attachmentID: String? = nil) async throws -> [PaperAnnotation] {
        try await repository.list(paperID: paperID, attachmentID: attachmentID)
    }
}

public struct CreatePaperAnnotationUseCase: Sendable {
    private let repository: PaperAnnotationRepository

    public init(repository: PaperAnnotationRepository) {
        self.repository = repository
    }

    public func execute(
        paperID: String,
        attachmentID: String,
        kind: PaperAnnotationKind,
        color: PaperHighlightColor = .yellow,
        pageIndex: Int,
        rects: [NormalizedPDFRect] = [],
        quote: String = "",
        comment: String = ""
    ) async throws -> PaperAnnotation {
        let trimmedQuote = quote.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedComment = comment.trimmingCharacters(in: .whitespacesAndNewlines)
        let finalRects = (kind == .bookmark) ? [] : NormalizedPDFRect.sanitizedHighlightRects(rects)
        if kind == .highlight && trimmedQuote.isEmpty && finalRects.isEmpty {
            throw AppError.validation("高亮标注需要包含选中文本或区域。")
        }
        let now = Date()
        let annotation = PaperAnnotation(
            id: UUID().uuidString,
            paperID: paperID,
            attachmentID: attachmentID,
            kind: kind,
            color: color,
            pageIndex: max(0, pageIndex),
            rects: finalRects,
            quote: trimmedQuote,
            comment: trimmedComment,
            createdAt: now,
            updatedAt: now
        )
        try await repository.insert(annotation)
        return annotation
    }
}

public struct UpdatePaperAnnotationUseCase: Sendable {
    private let repository: PaperAnnotationRepository

    public init(repository: PaperAnnotationRepository) {
        self.repository = repository
    }

    public func execute(
        id: String,
        color: PaperHighlightColor? = nil,
        comment: String? = nil,
        kind: PaperAnnotationKind? = nil
    ) async throws -> PaperAnnotation {
        guard var existing = try await repository.find(id: id) else {
            throw AppError.notFound("未找到指定标注。")
        }
        if let color {
            existing.color = color
        }
        if let comment {
            existing.comment = comment.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if let kind {
            existing.kind = kind
        }
        existing.updatedAt = Date()
        try await repository.update(existing)
        return existing
    }
}

public struct DeletePaperAnnotationUseCase: Sendable {
    private let repository: PaperAnnotationRepository

    public init(repository: PaperAnnotationRepository) {
        self.repository = repository
    }

    public func execute(id: String) async throws {
        try await repository.delete(id: id)
    }
}

public struct FormatAnnotationsAsMarkdownUseCase: Sendable {
    public init() {}

    public func execute(annotations: [PaperAnnotation], paperTitle: String) -> String {
        let sorted = annotations.sorted {
            if $0.pageIndex == $1.pageIndex {
                return $0.createdAt < $1.createdAt
            }
            return $0.pageIndex < $1.pageIndex
        }
        var lines: [String] = ["## 《\(paperTitle)》阅读标注与书签汇总\n"]
        for item in sorted {
            let page = ProjectSourceLink.pageMarkdown(
                paperID: item.paperID, attachmentID: item.attachmentID, pageIndex: item.pageIndex
            )
            switch item.kind {
            case .bookmark:
                let label = item.comment.isEmpty ? (item.quote.isEmpty ? "阅读书签" : item.quote) : item.comment
                lines.append("- **书签** \(page)：\(label)")
            case .highlight, .note:
                lines.append("### \(page) · \(item.kind.displayName)（\(item.color.displayName)）")
                if !item.quote.isEmpty {
                    let quoted = item.quote
                        .components(separatedBy: .newlines)
                        .map { "> \($0)" }
                        .joined(separator: "\n")
                    lines.append(quoted)
                }
                if !item.comment.isEmpty {
                    lines.append("\n**批注**：\(item.comment)")
                }
                lines.append("")
            }
        }
        return lines.joined(separator: "\n")
    }
}
