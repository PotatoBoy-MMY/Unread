//
//  PDFNavigationUseCases.swift
//  PaperReaderCore
//
//  作用：提供阅读器左抽屉目录回退章节查询与文内交叉引用/图表悬浮预览用例。
//  运行：由 ReaderViewModel 调用，使 Presentation 层不直接依赖底层仓储与文本解析服务。
//  输入：paperID、attachmentID 与可选引用文本片段。
//  输出：PDFOutlineItem 回退目录列表或 PDFReferencePreview。
//  注意事项：仅当 PDF 文件本身缺少内嵌大纲书签时，界面回退展示本用例提取的章节大纲。
//

import Foundation

public struct LoadPaperSectionsUseCase: Sendable {
    private let textIndexRepository: PaperTextIndexRepository

    public init(textIndexRepository: PaperTextIndexRepository) {
        self.textIndexRepository = textIndexRepository
    }

    public func execute(paperID: String, attachmentID: String) async -> [PDFOutlineItem] {
        let sections = (try? await textIndexRepository.sections(paperID: paperID, attachmentID: attachmentID)) ?? []
        return sections.map { section in
            PDFOutlineItem(
                id: section.id,
                title: section.title,
                pageIndex: section.pageStart,
                level: max(0, section.level - 1),
                children: []
            )
        }
    }
}

public struct ResolvePDFReferencePreviewUseCase: Sendable {
    private let previewService: PDFReferencePreviewService

    public init(previewService: PDFReferencePreviewService) {
        self.previewService = previewService
    }

    public func execute(text: String, paperID: String, attachmentID: String) async -> PDFReferencePreview? {
        await previewService.resolvePreview(for: text, paperID: paperID, attachmentID: attachmentID)
    }
}
