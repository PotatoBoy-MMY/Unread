//
//  LoadPaperForReadingUseCase.swift
//  PaperReaderCore
//
//  作用：加载论文阅读所需的文件路径、附件与历史阅读进度，同时记录最近阅读时间并将未读论文自动转为阅读中状态。
//  运行：在进入阅读器打开论文或切换附件时由 ReaderViewModel 调用。
//  输入：paperID 与可选 attachmentID。
//  输出：PaperReadingBundle。
//  注意事项：更新 lastOpenedAt 仅影响阅读记录；若论文原为 unread 则自动更新为 reading。
//

import Foundation

public struct PaperReadingBundle: Equatable, Sendable {
    public let paper: Paper
    public let attachment: Attachment
    public let attachments: [Attachment]
    public let fileURL: URL
    public let readerState: ReaderState?

    public init(
        paper: Paper,
        attachment: Attachment,
        attachments: [Attachment] = [],
        fileURL: URL,
        readerState: ReaderState?
    ) {
        self.paper = paper
        self.attachment = attachment
        self.attachments = attachments.isEmpty ? [attachment] : attachments
        self.fileURL = fileURL
        self.readerState = readerState
    }
}

public struct LoadPaperForReadingUseCase: Sendable {
    private let paperRepository: PaperRepository
    private let attachmentRepository: AttachmentRepository
    private let readerStateRepository: ReaderStateRepository
    private let fileStorageService: FileStorageService
    private let sourceTextExtractionService: TextExtractionService?
    private let excerptLocator: PDFExcerptLocating?

    public init(
        paperRepository: PaperRepository,
        attachmentRepository: AttachmentRepository,
        readerStateRepository: ReaderStateRepository,
        fileStorageService: FileStorageService,
        sourceTextExtractionService: TextExtractionService? = nil,
        excerptLocator: PDFExcerptLocating? = nil
    ) {
        self.paperRepository = paperRepository
        self.attachmentRepository = attachmentRepository
        self.readerStateRepository = readerStateRepository
        self.fileStorageService = fileStorageService
        self.sourceTextExtractionService = sourceTextExtractionService
        self.excerptLocator = excerptLocator
    }

    func excerptRectangles(for file: Attachment, pageIndex: Int, excerpt: String) async throws -> [NormalizedPDFRect] {
        guard let excerptLocator, file.previewKind == .pdf, pageIndex >= 0, !excerpt.isEmpty else { return [] }
        let url = try fileStorageService.resolve(relativePath: file.relativePath)
        return try await excerptLocator.rectangles(in: url, pageIndex: pageIndex, excerpt: excerpt)
    }

    public func previewText(for attachment: Attachment) async throws -> String {
        guard attachment.previewKind == .text, let sourceTextExtractionService else {
            throw AppError.validation("无法预览该文本附件。")
        }
        let url = try fileStorageService.resolve(relativePath: attachment.relativePath)
        let pages = try await sourceTextExtractionService.pages(from: url, attachment: attachment)
        try Task.checkCancellation()
        return pages.map(\.text).joined(separator: "\n")
    }

    public func execute(paperID: String, attachmentID: String? = nil, recordOpen: Bool = true) async throws -> PaperReadingBundle {
        guard var paper = try await paperRepository.find(id: paperID) else {
            throw AppError.notFound("未找到指定论文。")
        }

        let attachment: Attachment?
        if let attachmentID {
            attachment = try await attachmentRepository.find(id: attachmentID, paperID: paper.id)
        } else {
            attachment = try await attachmentRepository.mainAttachment(for: paper)
        }

        guard let attachment else {
            if attachmentID != nil {
                throw AppError.notFound("未找到指定附件。")
            }
            throw AppError.missingAttachment
        }

        let allAttachments = (try? await attachmentRepository.attachments(for: paper.id)) ?? [attachment]
        let fileURL = try fileStorageService.resolve(relativePath: attachment.relativePath)
        let state = try await readerStateRepository.state(paperID: paper.id, attachmentID: attachment.id)
        try Task.checkCancellation()
        if recordOpen { paper = try await paperRepository.recordOpen(paper: paper, at: Date()) }
        return PaperReadingBundle(
            paper: paper,
            attachment: attachment,
            attachments: allAttachments,
            fileURL: fileURL,
            readerState: state
        )
    }
}
