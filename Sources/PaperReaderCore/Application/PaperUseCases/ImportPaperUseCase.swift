//
//  ImportPaperUseCase.swift
//  PaperReaderCore
//
//  作用：将本地 PDF 论文或附属文件导入沙盒存储并写入数据库，同时执行 SHA-256 重复校验、目标文件夹归属、基础元数据提取与全文索引预热。
//  运行：在论文库手工导入、拖拽导入、URL/arXiv 导入或浏览器扩展导入时调用。
//  输入：本地源文件 URL、可选元数据覆盖、跳过在线补全标志以及可选目标文件夹 ID。
//  输出：新写入或已存在（并完成目标文件夹关联）的 Paper 或 Attachment 领域实体。
//  注意事项：物理文件全局只存一份；相同 SHA-256 的 PDF 拖入新文件夹时直接复用已有论文建立关联，不复制文件。
//

import Foundation

public struct ImportPaperUseCase: Sendable {
    private let paperRepository: PaperRepository
    private let attachmentRepository: AttachmentRepository
    private let fileStorageService: FileStorageService
    private let metadataExtractionService: PaperMetadataExtractionService?
    private let warmIndexUseCase: WarmPaperTextIndexUseCase?
    private let scholarlyMetadataLookupService: ScholarlyMetadataLookupService?
    private let folderRepository: FolderRepository?

    public init(
        paperRepository: PaperRepository,
        attachmentRepository: AttachmentRepository,
        fileStorageService: FileStorageService,
        metadataExtractionService: PaperMetadataExtractionService? = nil,
        warmIndexUseCase: WarmPaperTextIndexUseCase? = nil,
        scholarlyMetadataLookupService: ScholarlyMetadataLookupService? = nil,
        folderRepository: FolderRepository? = nil
    ) {
        self.paperRepository = paperRepository
        self.attachmentRepository = attachmentRepository
        self.fileStorageService = fileStorageService
        self.metadataExtractionService = metadataExtractionService
        self.warmIndexUseCase = warmIndexUseCase
        self.scholarlyMetadataLookupService = scholarlyMetadataLookupService
        self.folderRepository = folderRepository
    }

    public func execute(
        sourceURL: URL,
        metadataOverride: PaperMetadata? = nil,
        allowDuplicate: Bool = false,
        skipOnlineLookup: Bool = false,
        targetFolderID: String? = nil
    ) async throws -> Paper {
        guard sourceURL.pathExtension.lowercased() == "pdf" else {
            throw AppError.invalidPDF
        }

        try Task.checkCancellation()
        if let targetFolderID {
            guard let folderRepository, try await folderRepository.find(id: targetFolderID) != nil else {
                throw AppError.notFound("所选文件夹不存在，请重新选择。")
            }
        }
        let sourceChecksum = try? fileStorageService.computeSHA256(for: sourceURL)
        try Task.checkCancellation()
        if !allowDuplicate,
           let sourceChecksum,
           let existingAttachment = try await attachmentRepository.findPrimaryAttachment(checksum: sourceChecksum),
           let existingPaper = try await paperRepository.find(id: existingAttachment.paperID) {
            if let targetFolderID, let folderRepository {
                let allFolders = try await folderRepository.list()
                let targetSubtree = FolderHierarchy.subtreeIDs(rootID: targetFolderID, in: allFolders)
                var alreadyInSubtree = false
                for folderID in targetSubtree {
                    let ids = try await folderRepository.paperIDs(folderID: folderID)
                    if ids.contains(existingPaper.id) {
                        alreadyInSubtree = true
                        break
                    }
                }
                if !alreadyInSubtree {
                    try Task.checkCancellation()
                    try await folderRepository.addPaper(folderID: targetFolderID, paperID: existingPaper.id)
                    return existingPaper
                }
                throw AppError.validation("当前文件夹中已存在相同 PDF 文件：「\(existingPaper.title)」。")
            }
            throw AppError.validation("论文库中已存在相同 PDF 文件：「\(existingPaper.title)」。")
        }

        let fileStem = sourceURL.deletingPathExtension().lastPathComponent
        let fromFilename = ScholarlyIdentifier.metadata(fromFileStem: fileStem)
        let extracted = try await extractedMetadata(from: sourceURL).fillingMissingFields(from: fromFilename)
        let overrides = metadataOverride ?? .empty
        let scholarly: PaperMetadata?
        if let scholarlyMetadataLookupService, !skipOnlineLookup {
            let queries = ScholarlyIdentifier.lookupQueries(
                metadata: [overrides, extracted],
                titles: [overrides.title, extracted.title]
            )
            scholarly = try await scholarlyMetadataLookupService.firstMatch(for: queries)?.metadata
        } else {
            scholarly = nil
        }
        try Task.checkCancellation()

        let title = PaperTitleResolver.resolveTitle(
            authoritative: scholarly?.title,
            extractedTitle: extracted.title,
            overrideTitle: overrides.title,
            fileStem: fileStem
        ) ?? "未命名论文"
        let metadata = (scholarly ?? .empty).fillingMissingFields(from: overrides.fillingMissingFields(from: extracted))

        let now = Date()
        let paperID = UUID().uuidString
        let attachmentID = UUID().uuidString
        let storedFile = try fileStorageService.importAttachment(
            sourceURL: sourceURL,
            paperID: paperID,
            attachmentID: attachmentID,
            role: .paper
        )

        let paper = Paper(
            id: paperID,
            title: title,
            authors: metadata.authors,
            year: metadata.year,
            venue: metadata.venue,
            doi: metadata.doi,
            abstract: metadata.abstract,
            tags: metadata.tags,
            mainAttachmentID: attachmentID,
            createdAt: now,
            updatedAt: now
        )

        let attachment = Attachment(
            id: attachmentID,
            paperID: paperID,
            fileName: sourceURL.lastPathComponent,
            fileType: .pdf,
            role: .paper,
            relativePath: storedFile.relativePath,
            fileSize: storedFile.fileSize,
            checksum: storedFile.checksum ?? sourceChecksum,
            createdAt: now
        )

        do {
            try Task.checkCancellation()
            try await paperRepository.insert(paper)
            do {
                try await attachmentRepository.insert(attachment)
                if let targetFolderID, let folderRepository {
                    guard try await folderRepository.find(id: targetFolderID) != nil else {
                        throw AppError.notFound("所选文件夹不存在，请重新选择。")
                    }
                    try await folderRepository.addPaper(folderID: targetFolderID, paperID: paper.id)
                }
            } catch {
                try? await paperRepository.delete(id: paperID)
                throw error
            }
        } catch {
            try? fileStorageService.delete(relativePath: storedFile.relativePath)
            throw error
        }
        await warmIndexIfPossible(paperID: paper.id)
        return paper
    }

    private func warmIndexIfPossible(paperID: String) async {
        // 入库已经提交。取消预热不能让调用方误以为导入失败并重复提交。
        try? await warmIndexUseCase?.executeBestEffort(paperIDs: [paperID])
    }

    private func extractedMetadata(from sourceURL: URL) async throws -> PaperMetadata {
        guard let metadataExtractionService else { return .empty }
        do {
            return try await metadataExtractionService.metadata(from: sourceURL)
        } catch AppError.invalidPDF {
            throw AppError.invalidPDF
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            try Task.checkCancellation()
            return .empty
        }
    }
}

public struct ImportSupplementaryAttachmentUseCase: Sendable {
    private let paperRepository: PaperRepository
    private let attachmentRepository: AttachmentRepository
    private let fileStorageService: FileStorageService
    private let warmIndexUseCase: WarmPaperTextIndexUseCase?

    public init(
        paperRepository: PaperRepository,
        attachmentRepository: AttachmentRepository,
        fileStorageService: FileStorageService,
        warmIndexUseCase: WarmPaperTextIndexUseCase? = nil
    ) {
        self.paperRepository = paperRepository
        self.attachmentRepository = attachmentRepository
        self.fileStorageService = fileStorageService
        self.warmIndexUseCase = warmIndexUseCase
    }

    public func execute(paperID: String, sourceURL: URL) async throws -> Attachment {
        guard try await paperRepository.find(id: paperID) != nil else {
            throw AppError.notFound("未找到指定论文。")
        }

        let attachmentID = UUID().uuidString
        let now = Date()
        let storedFile = try fileStorageService.importAttachment(
            sourceURL: sourceURL,
            paperID: paperID,
            attachmentID: attachmentID,
            role: .supplementary
        )
        let attachment = Attachment(
            id: attachmentID,
            paperID: paperID,
            fileName: sourceURL.lastPathComponent,
            fileType: sourceURL.pathExtension.lowercased() == "pdf" ? .pdf : .other,
            role: .supplementary,
            relativePath: storedFile.relativePath,
            fileSize: storedFile.fileSize,
            checksum: storedFile.checksum,
            createdAt: now
        )

        do {
            try await attachmentRepository.insert(attachment)
        } catch {
            try? fileStorageService.delete(relativePath: storedFile.relativePath)
            throw error
        }
        await warmIndexIfPossible(paperID: paperID)
        return attachment
    }

    private func warmIndexIfPossible(paperID: String) async {
        // 入库已经提交。取消预热不能让调用方误以为导入失败并重复提交。
        try? await warmIndexUseCase?.executeBestEffort(paperIDs: [paperID])
    }
}
