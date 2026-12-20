//
//  ListPaperItemsUseCase.swift
//  PaperReaderCore
//
//  作用：组装论文库列表项实体 PaperLibraryItem（整合 Paper 题录、主 PDF 附件、附属文件及阅读进度状态）。
//  运行：由论文库与文件夹检索用例复用，供 LibraryViewModel 渲染列表与进度条。
//  输入：论文列表与 PaperRepository / AttachmentRepository / ReaderStateRepository。
//  输出：[PaperLibraryItem]。
//  注意事项：抽取共享 PaperLibraryItemLoader 避免全库列表与按文件夹列表重复构造逻辑。
//

import Foundation

public struct PaperLibraryItem: Identifiable, Equatable, Sendable {
    public let paper: Paper
    public let paperAttachment: Attachment?
    public let supplementaryAttachments: [Attachment]
    public let readerState: ReaderState?

    public init(
        paper: Paper,
        paperAttachment: Attachment?,
        supplementaryAttachments: [Attachment],
        readerState: ReaderState? = nil
    ) {
        self.paper = paper
        self.paperAttachment = paperAttachment
        self.supplementaryAttachments = supplementaryAttachments
        self.readerState = readerState
    }

    public var id: String {
        paper.id
    }
}

public enum PaperLibraryItemLoader {
    public static func buildItems(
        for papers: [Paper],
        attachmentRepository: AttachmentRepository,
        readerStateRepository: ReaderStateRepository?
    ) async throws -> [PaperLibraryItem] {
        var items: [PaperLibraryItem] = []
        items.reserveCapacity(papers.count)
        for paper in papers {
            try Task.checkCancellation()
            let paperAttachment = try await attachmentRepository.mainAttachment(for: paper)
            let supplementaryAttachments = try await attachmentRepository.supplementaryAttachments(for: paper.id)
            let readerState: ReaderState?
            if let readerStateRepository, let paperAttachment {
                readerState = try? await readerStateRepository.state(paperID: paper.id, attachmentID: paperAttachment.id)
            } else {
                readerState = nil
            }
            items.append(PaperLibraryItem(
                paper: paper,
                paperAttachment: paperAttachment,
                supplementaryAttachments: supplementaryAttachments,
                readerState: readerState
            ))
        }
        return items
    }
}

public struct ListPaperItemsUseCase: Sendable {
    private let paperRepository: PaperRepository
    private let attachmentRepository: AttachmentRepository
    private let readerStateRepository: ReaderStateRepository?

    public init(
        paperRepository: PaperRepository,
        attachmentRepository: AttachmentRepository,
        readerStateRepository: ReaderStateRepository? = nil
    ) {
        self.paperRepository = paperRepository
        self.attachmentRepository = attachmentRepository
        self.readerStateRepository = readerStateRepository
    }

    public func execute() async throws -> [PaperLibraryItem] {
        let papers = try await paperRepository.list()
        return try await PaperLibraryItemLoader.buildItems(
            for: papers,
            attachmentRepository: attachmentRepository,
            readerStateRepository: readerStateRepository
        )
    }
}
