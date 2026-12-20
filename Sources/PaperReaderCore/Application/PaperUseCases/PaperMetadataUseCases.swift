//
//  PaperMetadataUseCases.swift
//  PaperReaderCore
//
//  作用：提供论文题录编辑、学术元数据在线补全（DOI/arXiv/OpenAlex/CrossRef）、阅读状态更新与 URL/arXiv/DOI 一键导入用例。
//  运行：由 AppContainer 装配供论文库、元数据编辑窗及阅读器调用。
//  输入：论文 ID、编辑后的元数据、外部标识字符串（arXiv ID / DOI / PDF URL）或阅读状态。
//  输出：更新或新导入的 Paper 实体。
//  注意事项：导入远端 PDF 时复用了 URLSessionPaperAssetDownloadService 并确保清理临时下载文件。
//

import Foundation

public struct UpdatePaperMetadataUseCase: Sendable {
    private let paperRepository: PaperRepository

    public init(paperRepository: PaperRepository) {
        self.paperRepository = paperRepository
    }

    public func execute(
        paperID: String,
        title: String,
        authors: [String],
        year: Int?,
        venue: String?,
        doi: String?,
        abstract: String?,
        tags: [String],
        readingStatus: PaperReadingStatus? = nil
    ) async throws -> Paper {
        let trimmedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedTitle.isEmpty else {
            throw AppError.validation("论文标题不能为空。")
        }
        guard var paper = try await paperRepository.find(id: paperID) else {
            throw AppError.notFound("未找到要编辑的论文。")
        }
        paper.title = trimmedTitle
        paper.authors = authors.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        paper.year = year
        paper.venue = venue?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
        paper.doi = doi?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
        paper.abstract = abstract?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
        paper.tags = tags.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        if let readingStatus {
            paper.readingStatus = readingStatus
        }
        paper.updatedAt = Date()
        try await paperRepository.update(paper)
        return paper
    }
}

public struct UpdatePaperReadingStatusUseCase: Sendable {
    private let paperRepository: PaperRepository

    public init(paperRepository: PaperRepository) {
        self.paperRepository = paperRepository
    }

    public func execute(paperID: String, status: PaperReadingStatus) async throws -> Paper {
        guard var paper = try await paperRepository.find(id: paperID) else {
            throw AppError.notFound("未找到指定论文。")
        }
        paper.readingStatus = status
        paper.updatedAt = Date()
        try await paperRepository.update(paper)
        return paper
    }
}

public struct EnrichPaperMetadataUseCase: Sendable {
    private let paperRepository: PaperRepository
    private let lookupService: ScholarlyMetadataLookupService
    private let attachmentRepository: AttachmentRepository?
    private let fileStorageService: FileStorageService?
    private let metadataExtractionService: PaperMetadataExtractionService?

    public init(
        paperRepository: PaperRepository,
        lookupService: ScholarlyMetadataLookupService,
        attachmentRepository: AttachmentRepository? = nil,
        fileStorageService: FileStorageService? = nil,
        metadataExtractionService: PaperMetadataExtractionService? = nil
    ) {
        self.paperRepository = paperRepository
        self.lookupService = lookupService
        self.attachmentRepository = attachmentRepository
        self.fileStorageService = fileStorageService
        self.metadataExtractionService = metadataExtractionService
    }

    public func execute(
        paperID: String,
        queryOverride: String? = nil,
        overwriteExisting: Bool = false
    ) async throws -> (paper: Paper, sourceName: String) {
        guard let original = try await paperRepository.find(id: paperID) else {
            throw AppError.notFound("未找到指定论文。")
        }
        return try await resolve(original, queryOverride: queryOverride, overwriteExisting: overwriteExisting, save: true)
    }

    /// 编辑器的联网补全只生成预览。确认保存后再由 UpdatePaperMetadataUseCase 写回。
    public func preview(draft: Paper, queryOverride: String? = nil) async throws -> Paper {
        let query = queryOverride?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
        return try await resolve(draft, queryOverride: query, overwriteExisting: query != nil, save: false).paper
    }

    private func resolve(
        _ original: Paper, queryOverride: String?, overwriteExisting: Bool, save: Bool
    ) async throws -> (paper: Paper, sourceName: String) {
        let (local, fileStem) = await localMetadata(for: original)
        let generatedTitle = PaperTitleResolver.looksGeneratedOrNoisyTitle(original.title, fileStem: fileStem)
        let storedIdentifiers = PaperMetadata(doi: original.doi, tags: original.tags)
        let titleQueries = generatedTitle ? [local.title] : [original.title, local.title]
        let queries = ScholarlyIdentifier.lookupQueries(metadata: [storedIdentifiers, local], titles: titleQueries)
        let manualQuery = queryOverride?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
        let matched = try await lookupService.firstMatch(for: manualQuery.map { [$0] } ?? queries)
        try Task.checkCancellation()
        guard matched != nil || local != .empty else {
            throw AppError.notFound("未找到匹配的在线题录，主 PDF 也未提供可用的元数据。")
        }

        var paper = original
        if save {
            guard let latest = try await paperRepository.find(id: original.id) else {
                throw AppError.notFound("未找到指定论文。")
            }
            paper = latest
        }
        let incoming = (matched?.metadata ?? .empty).fillingMissingFields(from: local)
        let newTitle = PaperTitleResolver.resolveTitle(
            authoritative: matched?.metadata.title,
            extractedTitle: local.title,
            overrideTitle: nil,
            fileStem: fileStem
        )
        if let newTitle,
           overwriteExisting
               || PaperTitleResolver.looksGeneratedOrNoisyTitle(paper.title, fileStem: fileStem)
               || PaperTitleResolver.preservesPrefix(candidate: newTitle, over: paper.title) {
            paper.title = newTitle
        }
        if overwriteExisting || paper.authors.isEmpty, !incoming.authors.isEmpty {
            paper.authors = incoming.authors
        }
        if overwriteExisting || paper.year == nil, let year = incoming.year {
            paper.year = year
        }
        if overwriteExisting || (paper.venue?.isEmpty ?? true), let venue = incoming.venue {
            paper.venue = venue
        }
        if overwriteExisting || paper.doi.flatMap({ ScholarlyIdentifier.doi(in: $0) }) == nil, let doi = incoming.doi {
            paper.doi = doi
        }
        if overwriteExisting || (paper.abstract?.isEmpty ?? true), let abstract = incoming.abstract {
            paper.abstract = abstract
        }
        paper.tags = PaperMetadata(tags: paper.tags).fillingMissingFields(from: incoming).tags
        if save {
            try Task.checkCancellation()
            paper.updatedAt = Date()
            try await paperRepository.update(paper)
        }
        return (paper, matched?.sourceName ?? "本地 PDF 解析")
    }

    private func localMetadata(for paper: Paper) async -> (PaperMetadata, String?) {
        guard let attachment = try? await attachmentRepository?.mainAttachment(for: paper),
              attachment.previewKind == .pdf else { return (.empty, nil) }

        let stem = (attachment.fileName as NSString).deletingPathExtension
        let fromFilename = ScholarlyIdentifier.metadata(fromFileStem: stem)
        guard let fileStorageService, let metadataExtractionService,
              let url = try? fileStorageService.resolve(relativePath: attachment.relativePath),
              let extracted = try? await metadataExtractionService.metadata(from: url) else {
            return (fromFilename, stem)
        }
        return (extracted.fillingMissingFields(from: fromFilename), stem)
    }
}

public struct ImportPaperFromIdentifierUseCase: Sendable {
    private let lookupService: ScholarlyMetadataLookupService
    private let downloadService: PaperAssetDownloadService
    private let importPaperUseCase: ImportPaperUseCase

    public init(
        lookupService: ScholarlyMetadataLookupService,
        downloadService: PaperAssetDownloadService,
        importPaperUseCase: ImportPaperUseCase
    ) {
        self.lookupService = lookupService
        self.downloadService = downloadService
        self.importPaperUseCase = importPaperUseCase
    }

    public func execute(input: String, targetFolderID: String? = nil) async throws -> Paper {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw AppError.validation("请输入 PDF 网址、arXiv 编号或 DOI。")
        }

        let matched = try? await lookupService.lookup(identifierOrTitle: trimmed)
        try Task.checkCancellation()
        let candidatePDFURL = resolvePDFURL(input: trimmed, match: matched)
        guard let pdfURL = candidatePDFURL else {
            throw AppError.validation("未能从该标识解析出开放获取的 PDF 下载链接（请尝试直接输入 PDF URL 或 arXiv ID）。")
        }

        let suggestedName: String?
        if let title = matched?.metadata.title, !title.isEmpty {
            suggestedName = "\(title.prefix(64)).pdf"
        } else {
            suggestedName = nil
        }

        let asset = try await downloadService.downloadPDF(from: pdfURL, suggestedFileName: suggestedName)
        defer { downloadService.removeTemporaryAsset(asset) }
        try Task.checkCancellation()

        return try await importPaperUseCase.execute(
            sourceURL: asset.localURL,
            metadataOverride: matched?.metadata,
            skipOnlineLookup: matched != nil,
            targetFolderID: targetFolderID
        )
    }

    private func resolvePDFURL(input: String, match: ScholarlyMetadataMatch?) -> URL? {
        if let matchedPDF = match?.pdfURL {
            return matchedPDF
        }
        if let arXivID = ScholarlyIdentifier.arXivID(in: input) {
            return URL(string: "https://arxiv.org/pdf/\(arXivID).pdf")
        }
        guard let url = URL(string: input),
              let scheme = url.scheme?.lowercased(),
              scheme == "https" || scheme == "http" else {
            return nil
        }
        return url
    }
}

private extension String {
    var nilIfEmpty: String? {
        isEmpty ? nil : self
    }
}
