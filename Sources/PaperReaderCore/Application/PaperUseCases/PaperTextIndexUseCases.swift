//
//  PaperTextIndexUseCases.swift
//  PaperReaderCore
//
//  作用：管理论文与附属文件全文分段、章节解析、SQLite FTS5 词法索引、向量 RAG 索引及混合 RRF + 双语学术检索。
//  运行：导入、阅读预热或对话上下文检索时调用；由 AppContainer 装配注入。
//  输入：论文实体、附件、查询语句、页码或项目检索作用域。
//  输出：PaperTextIndex 状态、ProjectSourceIndexStatus 及融合排序后的 RetrievedPaperTextChunk 列表。
//  注意事项：融合词法 FTS5 与语义向量时使用 Reciprocal Rank Fusion（k = 60），并保留 0.01 回退分支分值。
//

import Foundation

public struct PaperTextChunker: Sendable {
    public static let currentVersion = "paper-text-chunker.v2"

    public let maxCharacters: Int
    public let overlapCharacters: Int
    public let version: String

    public init(maxCharacters: Int = 2_400, overlapCharacters: Int = 240, version: String = Self.currentVersion) {
        self.maxCharacters = max(200, maxCharacters)
        self.overlapCharacters = max(0, min(overlapCharacters, max(0, maxCharacters / 2)))
        self.version = version
    }

    public func chunks(
        text: String,
        paperID: String,
        attachmentID: String,
        sourceKind: PaperTextSourceKind = .paperPDF,
        now: Date = Date()
    ) -> [PaperTextChunk] {
        chunks(
            pages: [PaperTextPage(pageIndex: 0, text: text)],
            paperID: paperID,
            attachmentID: attachmentID,
            sourceKind: sourceKind,
            now: now
        )
    }

    public func chunks(
        pages: [PaperTextPage],
        paperID: String,
        attachmentID: String,
        sourceKind: PaperTextSourceKind = .paperPDF,
        now: Date = Date()
    ) -> [PaperTextChunk] {
        let document = normalizedDocument(from: pages)
        guard !document.text.isEmpty else {
            return []
        }

        var chunks: [PaperTextChunk] = []
        var offset = document.text.startIndex
        var chunkIndex = 0
        var offsetPosition = 0
        var firstSegment = 0

        while offset < document.text.endIndex {
            let end = chunkEnd(in: document.text, from: offset)
            if let bodyRange = trimmedBodyRange(in: document.text, range: offset..<end) {
                let body = String(document.text[bodyRange])
                // 游标只向前移动，避免每个分块从文档开头重新统计字符和遍历所有页面。
                let documentCharStart = offsetPosition + document.text.distance(from: offset, to: bodyRange.lowerBound)
                let documentCharEnd = documentCharStart + body.count
                while firstSegment + 1 < document.segments.count && document.segments[firstSegment].end <= documentCharStart {
                    firstSegment += 1
                }
                var lastSegment = firstSegment
                while lastSegment + 1 < document.segments.count && document.segments[lastSegment + 1].start < documentCharEnd {
                    lastSegment += 1
                }
                chunks.append(PaperTextChunk(
                    id: UUID().uuidString,
                    paperID: paperID,
                    attachmentID: attachmentID,
                    sourceKind: sourceKind,
                    chunkIndex: chunkIndex,
                    text: body,
                    searchableText: Self.searchableText(body),
                    pageStart: document.segments[firstSegment].pageIndex,
                    pageEnd: document.segments[lastSegment].pageIndex,
                    documentCharStart: documentCharStart,
                    documentCharEnd: documentCharEnd,
                    tokenEstimate: Self.estimatedTokens(for: body),
                    createdAt: now,
                    updatedAt: now
                ))
                chunkIndex += 1
            }

            guard end < document.text.endIndex else {
                break
            }
            let nextOffset = overlapStart(in: document.text, before: end)
            let next = nextOffset > offset ? nextOffset : end
            offsetPosition += document.text.distance(from: offset, to: next)
            offset = next
        }

        return chunks
    }

    public static func searchableText(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
            .lowercased()
    }

    public static func estimatedTokens(for text: String) -> Int {
        max(1, (text.count + 3) / 4)
    }

    private func normalizeBody(_ text: String) -> String {
        text
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .joined(separator: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func chunkEnd(in text: String, from start: String.Index) -> String.Index {
        let hardEnd = text.index(start, offsetBy: maxCharacters, limitedBy: text.endIndex) ?? text.endIndex
        guard hardEnd < text.endIndex else {
            return text.endIndex
        }

        let minOffset = max(1, maxCharacters / 4)
        let minimumParagraphBreak = text.index(start, offsetBy: minOffset, limitedBy: hardEnd) ?? start
        if let paragraphRange = text.range(
            of: "\n\n",
            options: [.backwards],
            range: minimumParagraphBreak..<hardEnd
        ) {
            return paragraphRange.upperBound
        }

        var candidate = hardEnd
        while candidate > start {
            let previous = text.index(before: candidate)
            let character = text[previous]
            if character == "\n" || character == "." || character == "。" || character == "!" || character == "！" || character == "?" || character == "？" {
                return candidate
            }
            candidate = previous
        }
        return hardEnd
    }

    private func overlapStart(in text: String, before end: String.Index) -> String.Index {
        guard overlapCharacters > 0 else {
            return end
        }
        return text.index(end, offsetBy: -overlapCharacters, limitedBy: text.startIndex) ?? text.startIndex
    }

    private func normalizedDocument(from pages: [PaperTextPage]) -> NormalizedDocument {
        var text = ""
        var segments: [PageSegment] = []

        for page in pages.sorted(by: { $0.pageIndex < $1.pageIndex }) {
            let pageText = normalizeBody(page.text)
            guard !pageText.isEmpty else {
                continue
            }
            if !text.isEmpty {
                text += "\n\n"
            }
            let start = segments.last.map { $0.end + 2 } ?? 0
            text += pageText
            segments.append(PageSegment(pageIndex: page.pageIndex, start: start, end: start + pageText.count))
        }

        return NormalizedDocument(text: text, segments: segments)
    }

    private func trimmedBodyRange(in text: String, range: Range<String.Index>) -> Range<String.Index>? {
        var start = range.lowerBound
        while start < range.upperBound, text[start].isWhitespace {
            start = text.index(after: start)
        }

        var end = range.upperBound
        while end > start {
            let previous = text.index(before: end)
            guard text[previous].isWhitespace else {
                break
            }
            end = previous
        }

        guard start < end else {
            return nil
        }
        return start..<end
    }
}

private struct NormalizedDocument {
    let text: String
    let segments: [PageSegment]
}

private struct PageSegment {
    let pageIndex: Int
    let start: Int
    let end: Int
}

public struct EnsurePaperTextIndexUseCase: Sendable {
    private let attachmentRepository: AttachmentRepository
    private let fileStorageService: FileStorageService
    private let textExtractionService: PDFTextExtractionService
    private let pageTextExtractionService: PDFPageTextExtractionService?
    private let sourceTextExtractionService: TextExtractionService?
    private let indexRepository: PaperTextIndexRepository
    private let chunker: PaperTextChunker
    private let sectionParser: PaperSectionParser

    public init(
        attachmentRepository: AttachmentRepository,
        fileStorageService: FileStorageService,
        textExtractionService: PDFTextExtractionService,
        pageTextExtractionService: PDFPageTextExtractionService? = nil,
        sourceTextExtractionService: TextExtractionService? = nil,
        indexRepository: PaperTextIndexRepository,
        chunker: PaperTextChunker = PaperTextChunker(),
        sectionParser: PaperSectionParser = PaperSectionParser()
    ) {
        self.attachmentRepository = attachmentRepository
        self.fileStorageService = fileStorageService
        self.textExtractionService = textExtractionService
        self.pageTextExtractionService = pageTextExtractionService
        self.sourceTextExtractionService = sourceTextExtractionService
        self.indexRepository = indexRepository
        self.chunker = chunker
        self.sectionParser = sectionParser
    }

    @discardableResult
    public func execute(paper: Paper, forceRebuild: Bool = false) async throws -> PaperTextIndex? {
        guard let attachment = try await attachmentRepository.mainAttachment(for: paper) else {
            return nil
        }
        return try await execute(paper: paper, attachment: attachment, forceRebuild: forceRebuild)
    }

    @discardableResult
    public func execute(paper: Paper, attachment: Attachment, forceRebuild: Bool = false) async throws -> PaperTextIndex? {
        let descriptor = extractionDescriptor(for: attachment)
        guard descriptor.isIndexable else {
            return nil
        }

        let fileURL = try fileStorageService.resolve(relativePath: attachment.relativePath)
        let source = try fileStorageService.signature(
            relativePath: attachment.relativePath,
            knownFileSize: attachment.fileSize,
            checksum: attachment.checksum
        )
        let extractorVersion = descriptor.extractorVersion

        if !forceRebuild,
           let existing = try await indexRepository.index(paperID: paper.id, attachmentID: attachment.id),
           existing.state == .ready,
           existing.sourceKind == descriptor.sourceKind,
           existing.sourceFileSize == source.fileSize,
           existing.sourceSignature == source.signature,
           existing.extractorVersion == extractorVersion,
           existing.chunkerVersion == chunker.version {
            return existing
        }

        let now = Date()
        do {
            try Task.checkCancellation()
            let pages = try await extractedPages(from: fileURL, attachment: attachment, descriptor: descriptor)
            try Task.checkCancellation()
            let chunks = chunker.chunks(
                pages: pages,
                paperID: paper.id,
                attachmentID: attachment.id,
                sourceKind: descriptor.sourceKind,
                now: now
            )
            let parsed = sectionParser.assignSections(chunks: chunks, now: now)
            let index = PaperTextIndex(
                paperID: paper.id,
                attachmentID: attachment.id,
                sourceKind: descriptor.sourceKind,
                sourceFileSize: source.fileSize,
                sourceSignature: source.signature,
                extractorVersion: extractorVersion,
                chunkerVersion: chunker.version,
                chunkCount: parsed.chunks.count,
                createdAt: now,
                updatedAt: now
            )
            try await indexRepository.replaceIndex(index, chunks: parsed.chunks, sections: parsed.sections)
            return index
        } catch let error as CancellationError {
            throw error
        } catch {
            let failedAt = Date()
            try? await indexRepository.markIndexFailed(PaperTextIndexFailure(
                paperID: paper.id,
                attachmentID: attachment.id,
                sourceKind: descriptor.sourceKind,
                sourceFileSize: source.fileSize,
                sourceSignature: source.signature,
                extractorVersion: extractorVersion,
                chunkerVersion: chunker.version,
                errorMessage: Self.shortErrorMessage(from: error),
                createdAt: now,
                updatedAt: failedAt
            ))
            throw error
        }
    }

    @discardableResult
    public func executeAllIndexableAttachments(paper: Paper, forceRebuild: Bool = false) async throws -> [PaperTextIndex] {
        let attachments = try await indexableAttachments(for: paper)
        var indexes: [PaperTextIndex] = []
        for attachment in attachments {
            try Task.checkCancellation()
            if let index = try await execute(paper: paper, attachment: attachment, forceRebuild: forceRebuild) {
                indexes.append(index)
            }
        }
        return indexes
    }

    public func indexableAttachments(for paper: Paper) async throws -> [Attachment] {
        let attachments = try await attachmentRepository.attachments(for: paper.id)
        return sortedSourceAttachments(attachments, paper: paper).filter { extractionDescriptor(for: $0).isIndexable }
    }

    public func descriptor(for attachment: Attachment) -> TextExtractionDescriptor {
        extractionDescriptor(for: attachment)
    }

    private func extractedPages(
        from fileURL: URL,
        attachment: Attachment,
        descriptor _: TextExtractionDescriptor
    ) async throws -> [PaperTextPage] {
        if let sourceTextExtractionService {
            return try await sourceTextExtractionService.pages(from: fileURL, attachment: attachment)
        }
        if let pageTextExtractionService {
            return try await pageTextExtractionService.pages(from: fileURL)
        }
        let extracted = try await textExtractionService.text(from: fileURL, pageRange: nil, maxCharacters: Int.max)
        return [PaperTextPage(pageIndex: 0, text: extracted)]
    }

    private func extractionDescriptor(for attachment: Attachment) -> TextExtractionDescriptor {
        if let sourceTextExtractionService {
            return sourceTextExtractionService.descriptor(for: attachment)
        }
        let sourceKind = PaperTextSourceKind.classify(attachment: attachment)
        guard sourceKind == .paperPDF || sourceKind == .supplementaryPDF else {
            return TextExtractionDescriptor(
                sourceKind: sourceKind,
                extractorVersion: "unsupported.v1",
                isIndexable: false,
                unsupportedReason: "当前文件类型不可索引。"
            )
        }
        return TextExtractionDescriptor(
            sourceKind: sourceKind,
            extractorVersion: pageTextExtractionService?.extractorVersion ?? "full-document-text.v1",
            isIndexable: true
        )
    }

    private func sortedSourceAttachments(_ attachments: [Attachment], paper: Paper) -> [Attachment] {
        attachments.sorted { lhs, rhs in
            let lhsRank = sourceRank(lhs, paper: paper)
            let rhsRank = sourceRank(rhs, paper: paper)
            if lhsRank == rhsRank {
                return lhs.createdAt < rhs.createdAt
            }
            return lhsRank < rhsRank
        }
    }

    private func sourceRank(_ attachment: Attachment, paper: Paper) -> Int {
        if attachment.id == paper.mainAttachmentID || attachment.role == .paper {
            return 0
        }
        return 1
    }

    private static func shortErrorMessage(from error: Error) -> String {
        let message = error.localizedDescription.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !message.isEmpty else {
            return "索引构建失败。"
        }
        return String(message.prefix(300))
    }
}

public struct ListProjectSourceIndexStatusUseCase: Sendable {
    private let projectRepository: ProjectRepository
    private let attachmentRepository: AttachmentRepository
    private let fileStorageService: FileStorageService
    private let indexRepository: PaperTextIndexRepository
    private let sourcePreferenceRepository: ProjectSourcePreferenceRepository?
    private let pageTextExtractionService: PDFPageTextExtractionService?
    private let sourceTextExtractionService: TextExtractionService?
    private let chunker: PaperTextChunker

    public init(
        projectRepository: ProjectRepository,
        attachmentRepository: AttachmentRepository,
        fileStorageService: FileStorageService,
        indexRepository: PaperTextIndexRepository,
        sourcePreferenceRepository: ProjectSourcePreferenceRepository? = nil,
        pageTextExtractionService: PDFPageTextExtractionService? = nil,
        sourceTextExtractionService: TextExtractionService? = nil,
        chunker: PaperTextChunker = PaperTextChunker()
    ) {
        self.projectRepository = projectRepository
        self.attachmentRepository = attachmentRepository
        self.fileStorageService = fileStorageService
        self.indexRepository = indexRepository
        self.sourcePreferenceRepository = sourcePreferenceRepository
        self.pageTextExtractionService = pageTextExtractionService
        self.sourceTextExtractionService = sourceTextExtractionService
        self.chunker = chunker
    }

    public func execute(projectID: String) async throws -> [ProjectSourceIndexStatus] {
        guard try await projectRepository.find(id: projectID) != nil else {
            throw AppError.notFound("未找到指定项目。")
        }

        let refs = try await projectRepository.paperRefs(projectID: projectID)
        let papersByID = Dictionary(uniqueKeysWithValues: (try await projectRepository.papers(projectID: projectID)).map { ($0.id, $0) })

        let excludedScopes = try await excludedSourceScopes(projectID: projectID)
        var projectStatuses: [ProjectSourceIndexStatus] = []
        for ref in refs {
            guard let paper = papersByID[ref.paperID] else {
                continue
            }
            projectStatuses.append(contentsOf: try await statuses(for: paper, ref: ref, excludedScopes: excludedScopes))
        }
        return projectStatuses
    }

    private func statuses(
        for paper: Paper,
        ref: ProjectPaperRef,
        excludedScopes: Set<PaperTextSearchScope>
    ) async throws -> [ProjectSourceIndexStatus] {
        let attachments = sortedSourceAttachments(try await attachmentRepository.attachments(for: paper.id), paper: paper)
        guard !attachments.filter({ $0.role == .paper }).isEmpty else {
            return [ProjectSourceIndexStatus(
                paper: paper,
                ref: ref,
                attachmentID: nil,
                attachmentFileName: nil,
                sourceKind: .paperPDF,
                sourceTitle: "论文区 PDF",
                isIndexable: false,
                state: .failed,
                errorMessage: "没有可索引的论文区 PDF 文件。"
            )]
        }

        var statuses: [ProjectSourceIndexStatus] = []
        for attachment in attachments {
            statuses.append(try await status(
                for: paper,
                ref: ref,
                attachment: attachment,
                isExcluded: excludedScopes.contains(PaperTextSearchScope(paperID: paper.id, attachmentID: attachment.id))
            ))
        }
        return statuses
    }

    private func status(
        for paper: Paper,
        ref: ProjectPaperRef,
        attachment: Attachment,
        isExcluded: Bool
    ) async throws -> ProjectSourceIndexStatus {
        let descriptor = extractionDescriptor(for: attachment)
        guard descriptor.isIndexable else {
            return ProjectSourceIndexStatus(
                paper: paper,
                ref: ref,
                attachmentID: attachment.id,
                attachmentFileName: attachment.fileName,
                sourceKind: descriptor.sourceKind,
                sourceTitle: sourceTitle(for: attachment, descriptor: descriptor),
                isIndexable: false,
                state: .failed,
                errorMessage: descriptor.unsupportedReason ?? "当前文件类型不可索引。",
                isExcluded: isExcluded
            )
        }
        let existing = try await indexRepository.index(paperID: paper.id, attachmentID: attachment.id)
        guard let existing else {
            return ProjectSourceIndexStatus(
                paper: paper,
                ref: ref,
                attachmentID: attachment.id,
                attachmentFileName: attachment.fileName,
                sourceKind: descriptor.sourceKind,
                sourceTitle: sourceTitle(for: attachment, descriptor: descriptor),
                isIndexable: true,
                state: .notIndexed,
                isExcluded: isExcluded
            )
        }

        let extractorVersion = descriptor.extractorVersion
        do {
            let source = try fileStorageService.signature(
                relativePath: attachment.relativePath,
                knownFileSize: attachment.fileSize,
                checksum: attachment.checksum
            )
            let isCurrent = existing.sourceFileSize == source.fileSize
                && existing.sourceSignature == source.signature
                && existing.extractorVersion == extractorVersion
                && existing.chunkerVersion == chunker.version
                && existing.sourceKind == descriptor.sourceKind
            let state: PaperTextIndexState = isCurrent ? existing.state : .stale
            let message = state == .stale ? "来源文件或索引版本已变化，需要重建。" : existing.errorMessage
            return ProjectSourceIndexStatus(
                paper: paper,
                ref: ref,
                attachmentID: attachment.id,
                attachmentFileName: attachment.fileName,
                sourceKind: descriptor.sourceKind,
                sourceTitle: sourceTitle(for: attachment, descriptor: descriptor),
                isIndexable: true,
                state: state,
                chunkCount: existing.chunkCount,
                errorMessage: message,
                updatedAt: existing.updatedAt,
                isExcluded: isExcluded
            )
        } catch {
            return ProjectSourceIndexStatus(
                paper: paper,
                ref: ref,
                attachmentID: attachment.id,
                attachmentFileName: attachment.fileName,
                sourceKind: descriptor.sourceKind,
                sourceTitle: sourceTitle(for: attachment, descriptor: descriptor),
                isIndexable: true,
                state: .failed,
                chunkCount: existing.chunkCount,
                errorMessage: error.localizedDescription,
                updatedAt: existing.updatedAt,
                isExcluded: isExcluded
            )
        }
    }

    private func excludedSourceScopes(projectID: String) async throws -> Set<PaperTextSearchScope> {
        guard let sourcePreferenceRepository else {
            return []
        }
        let preferences = try await sourcePreferenceRepository.preferences(projectID: projectID)
        return Set(preferences.filter(\.isExcluded).map(\.searchScope))
    }

    private func extractionDescriptor(for attachment: Attachment) -> TextExtractionDescriptor {
        if let sourceTextExtractionService {
            return sourceTextExtractionService.descriptor(for: attachment)
        }
        let sourceKind = PaperTextSourceKind.classify(attachment: attachment)
        guard sourceKind == .paperPDF || sourceKind == .supplementaryPDF else {
            return TextExtractionDescriptor(
                sourceKind: sourceKind,
                extractorVersion: "unsupported.v1",
                isIndexable: false,
                unsupportedReason: "当前文件类型不可索引。"
            )
        }
        return TextExtractionDescriptor(
            sourceKind: sourceKind,
            extractorVersion: pageTextExtractionService?.extractorVersion ?? "full-document-text.v1",
            isIndexable: true
        )
    }

    private func sourceTitle(for attachment: Attachment, descriptor: TextExtractionDescriptor) -> String {
        "\(descriptor.sourceKind.displayName)：\(attachment.fileName)"
    }

    private func sortedSourceAttachments(_ attachments: [Attachment], paper: Paper) -> [Attachment] {
        attachments.sorted { lhs, rhs in
            let lhsRank = sourceRank(lhs, paper: paper)
            let rhsRank = sourceRank(rhs, paper: paper)
            if lhsRank == rhsRank {
                return lhs.createdAt < rhs.createdAt
            }
            return lhsRank < rhsRank
        }
    }

    private func sourceRank(_ attachment: Attachment, paper: Paper) -> Int {
        if attachment.id == paper.mainAttachmentID || attachment.role == .paper {
            return 0
        }
        return 1
    }
}

public struct RebuildPaperTextIndexUseCase: Sendable {
    private let paperRepository: PaperRepository
    private let ensureIndexUseCase: EnsurePaperTextIndexUseCase
    private let ragIndexUseCase: EnsurePaperRAGIndexUseCase?

    public init(
        paperRepository: PaperRepository,
        ensureIndexUseCase: EnsurePaperTextIndexUseCase,
        ragIndexUseCase: EnsurePaperRAGIndexUseCase? = nil
    ) {
        self.paperRepository = paperRepository
        self.ensureIndexUseCase = ensureIndexUseCase
        self.ragIndexUseCase = ragIndexUseCase
    }

    @discardableResult
    public func execute(paperID: String, attachmentIDs: Set<String>? = nil) async throws -> PaperTextIndex? {
        guard let paper = try await paperRepository.find(id: paperID) else {
            throw AppError.notFound("未找到指定论文。")
        }
        return try await ensureIndexUseCase.indexSources(
            of: paper, attachmentIDs: attachmentIDs, forceRebuild: true, rag: ragIndexUseCase
        )
    }
}

private extension EnsurePaperTextIndexUseCase {
    /// 按附件分别处理。坏附件仍会报告错误，同时允许后续来源完成索引。
    @discardableResult
    func indexSources(
        of paper: Paper, attachmentIDs: Set<String>? = nil, forceRebuild: Bool = false,
        rag: EnsurePaperRAGIndexUseCase?
    ) async throws -> PaperTextIndex? {
        let sources = try await indexableAttachments(for: paper)
        var first: PaperTextIndex?
        var firstError: Error?
        for file in sources where attachmentIDs?.contains(file.id) ?? true {
            try Task.checkCancellation()
            do {
                let index = try await execute(paper: paper, attachment: file, forceRebuild: forceRebuild)
                if first == nil { first = index }
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                if firstError == nil { firstError = error }
                continue
            }
            if let rag, file.previewKind != .image {
                do {
                    _ = try await rag.execute(paper: paper, attachment: file, forceRebuild: forceRebuild, rebuildTextIndex: false)
                } catch is CancellationError {
                    throw CancellationError()
                } catch {
                    // 词法索引仍可用，向量索引的错误已由执行器记录。
                    continue
                }
            }
        }
        try Task.checkCancellation()
        if let firstError { throw firstError }
        return first
    }
}

public struct SetProjectSourceExclusionUseCase: Sendable {
    private let projectRepository: ProjectRepository
    private let sourcePreferenceRepository: ProjectSourcePreferenceRepository

    public init(
        projectRepository: ProjectRepository,
        sourcePreferenceRepository: ProjectSourcePreferenceRepository
    ) {
        self.projectRepository = projectRepository
        self.sourcePreferenceRepository = sourcePreferenceRepository
    }

    public func execute(
        projectID: String,
        paperID: String,
        attachmentID: String,
        sourceKind: PaperTextSourceKind,
        isExcluded: Bool
    ) async throws {
        guard try await projectRepository.find(id: projectID) != nil else {
            throw AppError.notFound("未找到指定项目。")
        }
        try await sourcePreferenceRepository.setSourceExcluded(
            projectID: projectID,
            paperID: paperID,
            attachmentID: attachmentID,
            sourceKind: sourceKind,
            isExcluded: isExcluded
        )
    }
}

public struct WarmPaperTextIndexUseCase: Sendable {
    private let paperRepository: PaperRepository
    private let ensureIndexUseCase: EnsurePaperTextIndexUseCase
    private let ragIndexUseCase: EnsurePaperRAGIndexUseCase?

    public init(
        paperRepository: PaperRepository,
        ensureIndexUseCase: EnsurePaperTextIndexUseCase,
        ragIndexUseCase: EnsurePaperRAGIndexUseCase? = nil
    ) {
        self.paperRepository = paperRepository
        self.ensureIndexUseCase = ensureIndexUseCase
        self.ragIndexUseCase = ragIndexUseCase
    }

    @discardableResult
    public func execute(paperID: String) async throws -> PaperTextIndex? {
        guard let paper = try await paperRepository.find(id: paperID) else {
            throw AppError.notFound("未找到指定论文。")
        }
        return try await ensureIndexUseCase.indexSources(of: paper, rag: ragIndexUseCase)
    }

    func warmSources(of paper: Paper, attachmentIDs: Set<String>) async throws {
        try await ensureIndexUseCase.indexSources(of: paper, attachmentIDs: attachmentIDs, rag: ragIndexUseCase)
    }

    public func executeBestEffort(paperIDs: [String]) async throws {
        for paperID in paperIDs {
            try Task.checkCancellation()
            do {
                _ = try await execute(paperID: paperID)
            } catch let error as CancellationError {
                throw error
            } catch {
                continue
            }
        }
    }
}

public struct EnsurePaperRAGIndexUseCase: Sendable {
    private enum Limits {
        static let embeddingBatchSize = 24
    }

    private let ensureTextIndexUseCase: EnsurePaperTextIndexUseCase
    private let indexRepository: PaperTextIndexRepository
    private let embeddingProvider: TextEmbeddingProvider

    public init(
        ensureTextIndexUseCase: EnsurePaperTextIndexUseCase,
        indexRepository: PaperTextIndexRepository,
        embeddingProvider: TextEmbeddingProvider
    ) {
        self.ensureTextIndexUseCase = ensureTextIndexUseCase
        self.indexRepository = indexRepository
        self.embeddingProvider = embeddingProvider
    }

    @discardableResult
    public func execute(
        paper: Paper,
        forceRebuild: Bool = false,
        rebuildTextIndex: Bool = true
    ) async throws -> [PaperTextEmbeddingIndex] {
        let attachments = try await ensureTextIndexUseCase.indexableAttachments(for: paper)
        var indexes: [PaperTextEmbeddingIndex] = []
        for attachment in attachments {
            try Task.checkCancellation()
            if let index = try await execute(
                paper: paper,
                attachment: attachment,
                forceRebuild: forceRebuild,
                rebuildTextIndex: rebuildTextIndex
            ) {
                indexes.append(index)
            }
        }
        return indexes
    }

    @discardableResult
    public func execute(
        paper: Paper,
        attachment: Attachment,
        forceRebuild: Bool = false,
        rebuildTextIndex: Bool = true
    ) async throws -> PaperTextEmbeddingIndex? {
        guard let textIndex = try await ensureTextIndexUseCase.execute(
            paper: paper,
            attachment: attachment,
            forceRebuild: forceRebuild && rebuildTextIndex
        ), textIndex.chunkCount > 0 else {
            return nil
        }
        // 图片识别结果只在本机建立词法索引，导入图片不触发向量服务上传。
        guard attachment.previewKind != .image else { return nil }
        let expectedIdentity = await embeddingProvider.activeIdentity()
        if !forceRebuild,
           let existing = try await indexRepository.embeddingIndex(
                paperID: paper.id,
                attachmentID: attachment.id,
                providerID: expectedIdentity.providerID,
                modelID: expectedIdentity.modelID,
                modelVersion: expectedIdentity.version
           ),
           existing.state == .ready,
           existing.chunkCount == textIndex.chunkCount {
            return existing
        }

        try Task.checkCancellation()
        let chunks = try await indexRepository.chunks(paperID: paper.id, attachmentID: attachment.id)
        guard !chunks.isEmpty else { return nil }
        let now = Date()
        var resolvedIdentity = expectedIdentity
        do {
            var records: [PaperTextEmbeddingRecord] = []
            var batchIdentity: TextEmbeddingIdentity?
            var dimensions = 0
            var start = 0
            while start < chunks.count {
                try Task.checkCancellation()
                let end = min(chunks.count, start + Limits.embeddingBatchSize)
                let batch = Array(chunks[start..<end])
                let result = try await embeddingProvider.embeddingsWithIdentity(for: batch.map(\.text))
                try Task.checkCancellation()
                let embeddings = result.embeddings
                guard embeddings.count == batch.count else {
                    throw AppError.validation("嵌入服务返回数量与 chunk 数量不一致。")
                }
                if let established = batchIdentity {
                    guard established == result.identity else {
                        throw AppError.validation("嵌入服务在批次间发生回退或模型身份切换，已终止写入索引。")
                    }
                } else {
                    batchIdentity = result.identity
                    resolvedIdentity = result.identity
                    if !forceRebuild,
                       result.identity != expectedIdentity,
                       let existingFallback = try await indexRepository.embeddingIndex(
                            paperID: paper.id,
                            attachmentID: attachment.id,
                            providerID: result.identity.providerID,
                            modelID: result.identity.modelID,
                            modelVersion: result.identity.version
                       ),
                       existingFallback.state == .ready,
                       existingFallback.chunkCount == chunks.count {
                        return existingFallback
                    }
                }
                for (chunk, embedding) in zip(batch, embeddings) {
                    let normalized = embedding.normalized
                    if dimensions == 0 {
                        dimensions = normalized.values.count
                    }
                    guard normalized.values.count == dimensions else {
                        throw AppError.validation("嵌入服务返回的向量维度不一致。")
                    }
                    records.append(PaperTextEmbeddingRecord(
                        id: UUID().uuidString,
                        chunkID: chunk.id,
                        paperID: chunk.paperID,
                        attachmentID: chunk.attachmentID,
                        providerID: resolvedIdentity.providerID,
                        modelID: resolvedIdentity.modelID,
                        modelVersion: resolvedIdentity.version,
                        dimensions: dimensions,
                        embedding: normalized,
                        createdAt: now,
                        updatedAt: now
                    ))
                }
                start = end
            }

            let index = PaperTextEmbeddingIndex(
                paperID: paper.id,
                attachmentID: attachment.id,
                providerID: resolvedIdentity.providerID,
                modelID: resolvedIdentity.modelID,
                modelVersion: resolvedIdentity.version,
                dimensions: dimensions,
                chunkCount: records.count,
                createdAt: now,
                updatedAt: now
            )
            try Task.checkCancellation()
            try await indexRepository.replaceEmbeddingIndex(index, records: records)
            return index
        } catch let error as CancellationError {
            throw error
        } catch {
            let failedIndex = PaperTextEmbeddingIndex(
                paperID: paper.id,
                attachmentID: attachment.id,
                providerID: resolvedIdentity.providerID,
                modelID: resolvedIdentity.modelID,
                modelVersion: resolvedIdentity.version,
                dimensions: 0,
                chunkCount: chunks.count,
                state: .failed,
                errorMessage: Self.shortErrorMessage(from: error),
                createdAt: now,
                updatedAt: Date()
            )
            try? await indexRepository.markEmbeddingIndexFailed(failedIndex)
            throw error
        }
    }

    private static func shortErrorMessage(from error: Error) -> String {
        let message = error.localizedDescription.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !message.isEmpty else {
            return "embedding 索引构建失败。"
        }
        return String(message.prefix(300))
    }
}

public struct WarmProjectTextIndexesUseCase: Sendable {
    private let projectRepository: ProjectRepository
    private let listStatusUseCase: ListProjectSourceIndexStatusUseCase
    private let warmIndexUseCase: WarmPaperTextIndexUseCase

    public init(
        projectRepository: ProjectRepository,
        listStatusUseCase: ListProjectSourceIndexStatusUseCase,
        warmIndexUseCase: WarmPaperTextIndexUseCase
    ) {
        self.projectRepository = projectRepository
        self.listStatusUseCase = listStatusUseCase
        self.warmIndexUseCase = warmIndexUseCase
    }

    @discardableResult
    public func execute(projectID: String, retryFailed: Bool = false) async throws -> [ProjectSourceIndexStatus] {
        guard try await projectRepository.find(id: projectID) != nil else {
            throw AppError.notFound("未找到指定项目。")
        }

        let statuses = try await listStatusUseCase.execute(projectID: projectID)
        let pending = statuses.filter { $0.isIndexable && !$0.isExcluded && shouldWarm($0.state, retryFailed: retryFailed) }
        let grouped = Dictionary(grouping: pending, by: { $0.paper.id })
        for sources in grouped.values {
            guard let paper = sources.first?.paper else { continue }
            try Task.checkCancellation()
            do {
                try await warmIndexUseCase.warmSources(of: paper, attachmentIDs: Set(sources.compactMap(\.attachmentID)))
            } catch let error as CancellationError {
                throw error
            } catch {
                continue
            }
        }
        try Task.checkCancellation()
        return try await listStatusUseCase.execute(projectID: projectID)
    }

    private func shouldWarm(_ state: PaperTextIndexState, retryFailed: Bool) -> Bool {
        switch state {
        case .notIndexed, .stale:
            return true
        case .failed:
            return retryFailed
        case .indexing, .ready:
            return false
        }
    }
}

public struct RetrievePaperTextChunksUseCase: Sendable {
    private let paperRepository: PaperRepository
    private let attachmentRepository: AttachmentRepository
    private let indexRepository: PaperTextIndexRepository
    private let ensureIndexUseCase: EnsurePaperTextIndexUseCase
    private let ragIndexUseCase: EnsurePaperRAGIndexUseCase?
    private let sourcePreferenceRepository: ProjectSourcePreferenceRepository?
    private let embeddingProvider: TextEmbeddingProvider?
    private let embeddingCache: TextEmbeddingCache?

    public init(
        paperRepository: PaperRepository,
        attachmentRepository: AttachmentRepository,
        indexRepository: PaperTextIndexRepository,
        ensureIndexUseCase: EnsurePaperTextIndexUseCase,
        ragIndexUseCase: EnsurePaperRAGIndexUseCase? = nil,
        sourcePreferenceRepository: ProjectSourcePreferenceRepository? = nil,
        embeddingProvider: TextEmbeddingProvider? = nil,
        embeddingCache: TextEmbeddingCache? = nil
    ) {
        self.paperRepository = paperRepository
        self.attachmentRepository = attachmentRepository
        self.indexRepository = indexRepository
        self.ensureIndexUseCase = ensureIndexUseCase
        self.ragIndexUseCase = ragIndexUseCase
        self.sourcePreferenceRepository = sourcePreferenceRepository
        self.embeddingProvider = embeddingProvider
        self.embeddingCache = embeddingCache
    }

    public func execute(
        paperIDs: [String],
        query: String,
        limit: Int = 6,
        projectID: String? = nil,
        requestedPageIndex: Int? = nil
    ) async throws -> [RetrievedPaperTextChunk] {
        let uniquePaperIDs = Array(NSOrderedSet(array: paperIDs).compactMap { $0 as? String })
        let queryPlan = retrievalQueryPlan(from: query, requestedPageIndex: requestedPageIndex)
        guard !uniquePaperIDs.isEmpty, (!queryPlan.terms.isEmpty || queryPlan.requestedPageIndex != nil), limit > 0 else {
            return []
        }

        var papersByID: [String: Paper] = [:]
        var attachmentsByID: [String: Attachment] = [:]
        var scopes: [PaperTextSearchScope] = []
        for paperID in uniquePaperIDs {
            guard let paper = try await paperRepository.find(id: paperID) else {
                continue
            }
            papersByID[paper.id] = paper
            let attachments = try await ensureIndexUseCase.indexableAttachments(for: paper)
            for attachment in attachments {
                attachmentsByID[attachment.id] = attachment
                scopes.append(PaperTextSearchScope(paperID: paper.id, attachmentID: attachment.id))
            }
        }

        scopes = try await filteringExcludedScopes(scopes, projectID: projectID)
        guard !scopes.isEmpty else {
            return []
        }

        for scope in scopes {
            try Task.checkCancellation()
            guard let paper = papersByID[scope.paperID], let attachment = attachmentsByID[scope.attachmentID] else { continue }
            try await ensureSearchIndexIfNeeded(paper: paper, attachment: attachment)
        }
        try Task.checkCancellation()
        let initialHits = try await retrieveInitialHits(
            scopes: scopes,
            queryPlan: queryPlan,
            limit: max(limit * 4, 12)
        )
        let pageHits = try await pageExactHits(
            scopes: scopes,
            pageIndex: queryPlan.requestedPageIndex,
            limit: max(limit * 4, 12)
        )
        let sectionHits = try await sectionExactHits(
            scopes: scopes,
            sectionKey: queryPlan.requestedSectionKey,
            limit: max(limit * 4, 12)
        )
        try Task.checkCancellation()
        let queryEmbeddingResult = await resolveQueryEmbedding(query: query)
        try Task.checkCancellation()
        let semanticCandidates = try await semanticCandidatePoolIfNeeded(
            scopes: scopes,
            queryEmbeddingResult: queryEmbeddingResult,
            existingHits: initialHits,
            limit: max(limit * 8, 48)
        )
        let lexicalHits = pageHits + sectionHits + initialHits
        var lexicalScoreByID: [String: Double] = [:]
        for hit in lexicalHits where hit.score > 0.011 {
            lexicalScoreByID[hit.chunk.id] = max(lexicalScoreByID[hit.chunk.id] ?? 0, hit.score)
        }
        let lexicalHitIDs = Set(lexicalScoreByID.keys)
        let directHits = lexicalHits + semanticCandidates
        let directHitIDs = lexicalHitIDs.union(
            semanticCandidates.filter { $0.score > 0.011 }.map(\.chunk.id)
        )
        let expansion = try await neighborExpandedHits(
            hits: directHits,
            directHitIDs: directHitIDs,
            scopes: scopes,
            limit: max(limit * 6, 24)
        )
        let rankedHits = await rerankedHits(
            expansion.hits,
            directHitIDs: directHitIDs,
            lexicalScoreByID: lexicalScoreByID,
            neighborSeedByChunkID: expansion.neighborSeedByChunkID,
            queryEmbeddingResult: queryEmbeddingResult,
            queryPlan: queryPlan,
            scopes: scopes,
            papersByID: papersByID,
            limit: limit
        )

        return rankedHits.compactMap { hit in
            guard let paper = papersByID[hit.chunk.paperID] else {
                return nil
            }
            let attachment = attachmentsByID[hit.chunk.attachmentID]
            return RetrievedPaperTextChunk(
                paper: paper,
                chunk: hit.chunk,
                sourceKind: hit.chunk.sourceKind,
                sourceFileName: attachment?.fileName,
                score: hit.score
            )
        }
    }

    private func ensureSearchIndexIfNeeded(paper: Paper, attachment: Attachment) async throws {
        if let ragIndexUseCase {
            do {
                _ = try await ragIndexUseCase.execute(paper: paper, attachment: attachment)
                return
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                // Embedding is best-effort; keep local text/FTS retrieval available.
            }
        }
        _ = try? await ensureIndexUseCase.execute(paper: paper, attachment: attachment)
    }

    private func filteringExcludedScopes(
        _ scopes: [PaperTextSearchScope],
        projectID: String?
    ) async throws -> [PaperTextSearchScope] {
        guard let projectID, let sourcePreferenceRepository else {
            return scopes
        }
        let excludedScopes = Set(
            try await sourcePreferenceRepository
                .preferences(projectID: projectID)
                .filter(\.isExcluded)
                .map(\.searchScope)
        )
        guard !excludedScopes.isEmpty else {
            return scopes
        }
        return scopes.filter { !excludedScopes.contains($0) }
    }

    private func retrieveInitialHits(
        scopes: [PaperTextSearchScope],
        queryPlan: RetrievalQueryPlan,
        limit: Int
    ) async throws -> [PaperTextChunkSearchHit] {
        var hitsByChunkID: [String: PaperTextChunkSearchHit] = [:]
        for variant in queryPlan.variants {
            let terms = queryTerms(from: variant)
            guard !terms.isEmpty else {
                continue
            }
            let variantHits = try await indexRepository.searchChunks(
                scopes: scopes,
                query: variant,
                terms: terms,
                limit: limit
            )
            let variantBoost = variant == queryPlan.originalQuery ? 1.0 : 0.92
            for hit in variantHits {
                merge(
                    PaperTextChunkSearchHit(chunk: hit.chunk, score: hit.score * variantBoost),
                    into: &hitsByChunkID
                )
            }
        }
        return Array(hitsByChunkID.values)
    }

    private func semanticCandidatePoolIfNeeded(
        scopes: [PaperTextSearchScope],
        queryEmbeddingResult: (identity: TextEmbeddingIdentity, embedding: TextEmbedding)?,
        existingHits: [PaperTextChunkSearchHit],
        limit: Int
    ) async throws -> [PaperTextChunkSearchHit] {
        guard let queryEmbeddingResult else {
            return []
        }
        let stored: [(chunk: PaperTextChunk, record: PaperTextEmbeddingRecord)]
        do {
            stored = try await indexRepository.embeddings(
                scopes: scopes,
                providerID: queryEmbeddingResult.identity.providerID,
                modelID: queryEmbeddingResult.identity.modelID,
                modelVersion: queryEmbeddingResult.identity.version
            )
        } catch {
            return []
        }
        var existingIDs = Set(existingHits.map(\.chunk.id))
        return Array(stored.compactMap { item -> PaperTextChunkSearchHit? in
            guard !existingIDs.contains(item.chunk.id) else {
                return nil
            }
            existingIDs.insert(item.chunk.id)
            let score = max(0, queryEmbeddingResult.embedding.cosineSimilarity(to: item.record.embedding))
            guard score > 0 else {
                return nil
            }
            return PaperTextChunkSearchHit(chunk: item.chunk, score: score)
        }
        .sorted { $0.score > $1.score }
        .prefix(limit))
    }

    private func sectionExactHits(
        scopes: [PaperTextSearchScope],
        sectionKey: String?,
        limit: Int
    ) async throws -> [PaperTextChunkSearchHit] {
        guard let sectionKey, !sectionKey.isEmpty, limit > 0 else {
            return []
        }
        var hits: [PaperTextChunkSearchHit] = []
        for scope in scopes {
            guard hits.count < limit else {
                break
            }
            let chunks = try await indexRepository.chunks(paperID: scope.paperID, attachmentID: scope.attachmentID)
            for chunk in chunks where chunk.matches(sectionKey: sectionKey) {
                hits.append(PaperTextChunkSearchHit(
                    chunk: chunk,
                    score: 50.0 - Double(min(chunk.chunkIndex, 40)) * 0.01
                ))
                if hits.count >= limit {
                    break
                }
            }
        }
        return hits
    }

    private func pageExactHits(
        scopes: [PaperTextSearchScope],
        pageIndex: Int?,
        limit: Int
    ) async throws -> [PaperTextChunkSearchHit] {
        guard let pageIndex, pageIndex >= 0, limit > 0 else {
            return []
        }
        var hits: [PaperTextChunkSearchHit] = []
        for scope in scopes {
            guard hits.count < limit else {
                break
            }
            let chunks = try await indexRepository.chunks(paperID: scope.paperID, attachmentID: scope.attachmentID)
            for chunk in chunks where chunk.overlaps(pageIndex: pageIndex) {
                hits.append(PaperTextChunkSearchHit(
                    chunk: chunk,
                    score: 80.0 - Double(min(chunk.chunkIndex, 80)) * 0.01
                ))
                if hits.count >= limit {
                    break
                }
            }
        }
        return hits
    }

    private func neighborExpandedHits(
        hits: [PaperTextChunkSearchHit],
        directHitIDs: Set<String>,
        scopes: [PaperTextSearchScope],
        limit: Int
    ) async throws -> (hits: [PaperTextChunkSearchHit], neighborSeedByChunkID: [String: String]) {
        var hitsByChunkID: [String: PaperTextChunkSearchHit] = [:]
        for hit in hits {
            merge(hit, into: &hitsByChunkID)
        }

        let scopeSet = Set(scopes)
        let seeds = hits
            .filter { $0.score > 0.011 }
            .sorted { $0.score > $1.score }
            .prefix(max(4, limit / 3))
        var chunksByScope: [PaperTextSearchScope: [PaperTextChunk]] = [:]
        var neighborSeedByChunkID: [String: String] = [:]
        var bestSeedScoreByNeighborID: [String: Double] = [:]

        for seed in seeds {
            let scope = PaperTextSearchScope(paperID: seed.chunk.paperID, attachmentID: seed.chunk.attachmentID)
            guard scopeSet.contains(scope) else {
                continue
            }
            let chunks: [PaperTextChunk]
            if let cached = chunksByScope[scope] {
                chunks = cached
            } else {
                let loaded = try await indexRepository.chunks(paperID: scope.paperID, attachmentID: scope.attachmentID)
                chunksByScope[scope] = loaded
                chunks = loaded
            }
            for neighborIndex in [seed.chunk.chunkIndex - 1, seed.chunk.chunkIndex + 1] where neighborIndex >= 0 {
                guard let neighbor = chunks.first(where: { $0.chunkIndex == neighborIndex }) else {
                    continue
                }
                let neighborScore = max(0.02, seed.score * 0.72)
                if !directHitIDs.contains(neighbor.id),
                   seed.score > (bestSeedScoreByNeighborID[neighbor.id] ?? -1) {
                    bestSeedScoreByNeighborID[neighbor.id] = seed.score
                    neighborSeedByChunkID[neighbor.id] = seed.chunk.id
                }
                merge(
                    PaperTextChunkSearchHit(chunk: neighbor, score: neighborScore),
                    into: &hitsByChunkID
                )
            }
        }

        return (Array(hitsByChunkID.values), neighborSeedByChunkID)
    }

    public static func reciprocalRankFusion(ftsRank: Int?, vectorRank: Int?, k: Double = 60.0) -> Double {
        let ftsScore = ftsRank.map { 1.0 / (k + Double($0)) } ?? 0.0
        let vecScore = vectorRank.map { 1.0 / (k + Double($0)) } ?? 0.0
        return ftsScore + vecScore
    }

    private func rerankedHits(
        _ hits: [PaperTextChunkSearchHit],
        directHitIDs: Set<String>,
        lexicalScoreByID: [String: Double],
        neighborSeedByChunkID: [String: String],
        queryEmbeddingResult: (identity: TextEmbeddingIdentity, embedding: TextEmbedding)?,
        queryPlan: RetrievalQueryPlan,
        scopes: [PaperTextSearchScope],
        papersByID: [String: Paper],
        limit: Int
    ) async -> [PaperTextChunkSearchHit] {
        let semanticScores = await semanticScores(queryEmbeddingResult: queryEmbeddingResult, hits: hits, scopes: scopes)
        let scopeOrder = scopeOrderByFirstOccurrence(scopes)

        let lexicalRankedIDs = lexicalScoreByID
            .sorted { lhs, rhs in
                if lhs.value != rhs.value {
                    return lhs.value > rhs.value
                }
                return lhs.key < rhs.key
            }
            .enumerated()
            .reduce(into: [String: Int]()) { partial, entry in
                partial[entry.element.key] = entry.offset
            }

        let vectorRankedIDs = semanticScores
            .filter { $0.value > 0.05 }
            .sorted { lhs, rhs in
                if lhs.value != rhs.value {
                    return lhs.value > rhs.value
                }
                return lhs.key < rhs.key
            }
            .enumerated()
            .reduce(into: [String: Int]()) { partial, entry in
                partial[entry.element.key] = entry.offset
            }

        var primaryReranked: [PaperTextChunkSearchHit] = []
        var pureNeighborHits: [PaperTextChunkSearchHit] = []
        var rerankedScoreByID: [String: Double] = [:]

        for hit in hits {
            let ftsRank = lexicalRankedIDs[hit.chunk.id]
            let vecRank = vectorRankedIDs[hit.chunk.id]
            if ftsRank == nil && vecRank == nil {
                if hit.score <= 0.011 {
                    primaryReranked.append(hit)
                    rerankedScoreByID[hit.chunk.id] = hit.score
                    continue
                }
                if !directHitIDs.contains(hit.chunk.id) {
                    pureNeighborHits.append(hit)
                    continue
                }
            }

            let rrfScore = Self.reciprocalRankFusion(ftsRank: ftsRank, vectorRank: vecRank)
            let boost = ftsRank != nil
                ? lexicalBoost(
                    hit: hit,
                    queryPlan: queryPlan,
                    scopeOrder: scopeOrder,
                    paper: papersByID[hit.chunk.paperID]
                )
                : 1.0
            let exactAnchorBonus: Double
            if let pageIndex = queryPlan.requestedPageIndex, hit.chunk.overlaps(pageIndex: pageIndex) {
                exactAnchorBonus = 3.0
            } else if let sectionKey = queryPlan.requestedSectionKey, hit.chunk.matches(sectionKey: sectionKey) {
                exactAnchorBonus = 2.0
            } else {
                exactAnchorBonus = 0.0
            }
            let cosine = semanticScores[hit.chunk.id] ?? 0.0
            let combinedScore = max(0.012, (rrfScore * 60.0) * boost + cosine * 0.4 + exactAnchorBonus)
            rerankedScoreByID[hit.chunk.id] = combinedScore
            primaryReranked.append(PaperTextChunkSearchHit(chunk: hit.chunk, score: combinedScore))
        }

        var reranked = primaryReranked
        for hit in pureNeighborHits {
            let seedID = neighborSeedByChunkID[hit.chunk.id]
            let seedScore = seedID.flatMap { rerankedScoreByID[$0] } ?? 0.5
            let neighborScore = max(0.012, seedScore * 0.55)
            reranked.append(PaperTextChunkSearchHit(chunk: hit.chunk, score: neighborScore))
        }

        return diversified(
            reranked.sorted { hitPrecedes($0, $1, scopeOrder: scopeOrder) },
            limit: limit,
            scopeOrder: scopeOrder
        )
    }

    private func resolveQueryEmbedding(query: String) async -> (identity: TextEmbeddingIdentity, embedding: TextEmbedding)? {
        guard let embeddingProvider else {
            return nil
        }
        do {
            return try await cachedEmbeddingWithIdentity(for: query, provider: embeddingProvider)
        } catch {
            return nil
        }
    }

    private func semanticScores(
        queryEmbeddingResult: (identity: TextEmbeddingIdentity, embedding: TextEmbedding)?,
        hits: [PaperTextChunkSearchHit],
        scopes: [PaperTextSearchScope]
    ) async -> [String: Double] {
        guard let queryEmbeddingResult, !hits.isEmpty else {
            return [:]
        }
        do {
            let wantedIDs = Set(hits.map(\.chunk.id))
            let stored = try await indexRepository.embeddings(
                scopes: scopes,
                providerID: queryEmbeddingResult.identity.providerID,
                modelID: queryEmbeddingResult.identity.modelID,
                modelVersion: queryEmbeddingResult.identity.version
            )
            var scores: [String: Double] = [:]
            for item in stored where wantedIDs.contains(item.chunk.id) {
                scores[item.chunk.id] = max(0, queryEmbeddingResult.embedding.cosineSimilarity(to: item.record.embedding))
            }
            return scores
        } catch {
            return [:]
        }
    }

    private func cachedEmbeddingWithIdentity(
        for text: String,
        provider: TextEmbeddingProvider
    ) async throws -> (identity: TextEmbeddingIdentity, embedding: TextEmbedding) {
        let expectedIdentity = await provider.activeIdentity()
        let fingerprint = textFingerprint(text)
        let expectedKey = TextEmbeddingCacheKey(
            providerID: expectedIdentity.providerID,
            modelID: expectedIdentity.modelID,
            version: expectedIdentity.version,
            textFingerprint: fingerprint
        )
        if let cached = await embeddingCache?.embedding(for: expectedKey) {
            return (expectedIdentity, cached)
        }
        let result = try await provider.embeddingsWithIdentity(for: [text])
        guard let embedding = result.embeddings.first else {
            throw AppError.validation("嵌入服务未返回向量结果。")
        }
        let actualKey = TextEmbeddingCacheKey(
            providerID: result.identity.providerID,
            modelID: result.identity.modelID,
            version: result.identity.version,
            textFingerprint: fingerprint
        )
        await embeddingCache?.store(embedding, for: actualKey)
        return (result.identity, embedding)
    }

    private func lexicalBoost(
        hit: PaperTextChunkSearchHit,
        queryPlan: RetrievalQueryPlan,
        scopeOrder: [PaperTextSearchScope: Int],
        paper: Paper?
    ) -> Double {
        var boost = 1.0
        if (scopeOrder[PaperTextSearchScope(paperID: hit.chunk.paperID, attachmentID: hit.chunk.attachmentID)] ?? 999) == 0 {
            boost += 0.008
        }
        if let paper, queryPlan.terms.contains(where: { paper.title.lowercased().contains($0) }) {
            boost += 0.012
        }
        if isLikelyChapterQuery(queryPlan.originalQuery), queryPlan.terms.contains(where: { hit.chunk.searchableText.contains($0) }) {
            boost += 0.012
        }
        if let sectionKey = queryPlan.requestedSectionKey, hit.chunk.matches(sectionKey: sectionKey) {
            boost += 0.5
        }
        if let pageIndex = queryPlan.requestedPageIndex, hit.chunk.overlaps(pageIndex: pageIndex) {
            boost += 0.5
        }
        if hit.chunk.sourceKind == .paperPDF {
            boost += 0.003
        }
        return boost
    }

    private func diversified(
        _ sortedHits: [PaperTextChunkSearchHit],
        limit: Int,
        scopeOrder: [PaperTextSearchScope: Int]
    ) -> [PaperTextChunkSearchHit] {
        guard limit > 1 else {
            return Array(sortedHits.prefix(limit))
        }
        var selected: [PaperTextChunkSearchHit] = []
        var selectedIDs = Set<String>()
        var selectedPaperIDs = Set<String>()
        var selectedPageKeys = Set<String>()
        let candidatePaperIDs = Set(sortedHits.map { $0.chunk.paperID })
        let paperCoverageTarget = min(limit, candidatePaperIDs.count)

        for hit in sortedHits where selected.count < paperCoverageTarget {
            guard !selectedPaperIDs.contains(hit.chunk.paperID) else {
                continue
            }
            selected.append(hit)
            selectedIDs.insert(hit.chunk.id)
            selectedPaperIDs.insert(hit.chunk.paperID)
            selectedPageKeys.insert(pageKey(hit.chunk))
        }

        for hit in sortedHits where selected.count < limit && !selectedIDs.contains(hit.chunk.id) {
            let key = pageKey(hit.chunk)
            guard !selectedPageKeys.contains(key) else {
                continue
            }
            selected.append(hit)
            selectedIDs.insert(hit.chunk.id)
            selectedPageKeys.insert(key)
        }

        for hit in sortedHits where selected.count < limit && !selectedIDs.contains(hit.chunk.id) {
            selected.append(hit)
            selectedIDs.insert(hit.chunk.id)
        }

        return selected.sorted { hitPrecedes($0, $1, scopeOrder: scopeOrder) }
    }

    private func queryTerms(from query: String) -> [String] {
        let normalized = PaperTextChunker.searchableText(query)
        let rawTerms = normalized.split { character in
            character.isWhitespace || character.isPunctuation || character.isSymbol
        }
        .map(String.init)

        var seen = Set<String>()
        var terms: [String] = []
        for rawTerm in rawTerms {
            for term in expandedTerms(from: rawTerm) where !seen.contains(term) {
                seen.insert(term)
                terms.append(term)
            }
        }
        return terms
    }

    private func retrievalQueryPlan(from query: String, requestedPageIndex explicitPageIndex: Int? = nil) -> RetrievalQueryPlan {
        var seenVariants = Set<String>()
        var variants: [String] = []
        func appendVariant(_ variant: String) {
            let trimmed = variant.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, !seenVariants.contains(trimmed) else {
                return
            }
            seenVariants.insert(trimmed)
            variants.append(trimmed)
        }

        appendVariant(query)
        let normalized = query
            .replacingOccurrences(of: "讲了什么", with: "")
            .replacingOccurrences(of: "是什么", with: "")
            .replacingOccurrences(of: "请", with: "")
            .replacingOccurrences(of: "？", with: " ")
            .replacingOccurrences(of: "?", with: " ")
        appendVariant(normalized)

        let searchable = PaperTextChunker.searchableText(query)
        let requestedSectionKey = PaperSectionParser.requestedSectionKey(from: query)
        let requestedPageIndex = explicitPageIndex.map { max(0, $0) } ?? Self.requestedPageIndex(from: query)
        if let requestedSectionKey {
            appendVariant("\(query) 第\(requestedSectionKey)章 chapter \(requestedSectionKey) section \(requestedSectionKey) \(requestedSectionKey)")
        }
        if let requestedPageIndex {
            let pageNumber = requestedPageIndex + 1
            appendVariant("\(query) 第\(pageNumber)页 page \(pageNumber) p\(pageNumber)")
        }
        if searchable.contains("冲突") || searchable.contains("矛盾") || searchable.contains("conflict") {
            appendVariant("\(query) 冲突点 矛盾 分歧 contradiction conflict disagreement")
        }
        if searchable.contains("关系") || searchable.contains("联系") || searchable.contains("relation") {
            appendVariant("\(query) 关系 联系 relation connection interaction")
        }
        if searchable.contains("算法") && searchable.contains("实验") {
            appendVariant("\(query) 算法 实验 方法 评测 ablation evaluation")
        }
        if searchable.contains("跨论文") || searchable.contains("项目主论文") || searchable.contains("相关论文") {
            appendVariant("\(query) 跨论文 项目主论文 相关论文 多来源 证据 project related evidence")
        }

        var seenTerms = Set<String>()
        let terms = variants.flatMap(queryTerms).filter { term in
            guard !seenTerms.contains(term) else {
                return false
            }
            seenTerms.insert(term)
            return true
        }
        return RetrievalQueryPlan(
            originalQuery: query,
            variants: variants,
            terms: terms,
            requestedSectionKey: requestedSectionKey,
            requestedPageIndex: requestedPageIndex
        )
    }

    private static func requestedPageIndex(from query: String) -> Int? {
        let patterns = [
            #"第\s*([0-9０-９]+)\s*[页頁]"#,
            #"([0-9０-９]+)\s*[页頁]"#,
            #"第\s*([零〇一二两三四五六七八九十百]+)\s*[页頁]"#,
            #"([零〇一二两三四五六七八九十百]+)\s*[页頁]"#,
            #"(?:page|p\.?)\s*([0-9]+)"#
        ]
        for pattern in patterns {
            guard let token = firstCapture(in: query.lowercased(), pattern: pattern),
                  let pageNumber = pageNumber(from: token),
                  pageNumber > 0 else {
                continue
            }
            return pageNumber - 1
        }
        return nil
    }

    private static func firstCapture(in text: String, pattern: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else {
            return nil
        }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        guard let match = regex.firstMatch(in: text, options: [], range: range),
              match.numberOfRanges > 1,
              let captureRange = Range(match.range(at: 1), in: text) else {
            return nil
        }
        return String(text[captureRange])
    }

    private static func pageNumber(from token: String) -> Int? {
        let normalizedDigits = token.unicodeScalars.map { scalar -> Character in
            if (0xFF10...0xFF19).contains(scalar.value),
               let ascii = UnicodeScalar(scalar.value - 0xFF10 + 48) {
                return Character(ascii)
            }
            return Character(scalar)
        }
        let normalized = String(normalizedDigits)
        if let number = Int(normalized) {
            return number
        }
        return chineseNumber(from: normalized)
    }

    private static func chineseNumber(from text: String) -> Int? {
        let digitValues: [Character: Int] = [
            "零": 0, "〇": 0, "一": 1, "二": 2, "两": 2, "三": 3, "四": 4,
            "五": 5, "六": 6, "七": 7, "八": 8, "九": 9
        ]
        var total = 0
        var currentDigit: Int?
        var hasValue = false

        for character in text {
            if let digit = digitValues[character] {
                currentDigit = digit
                hasValue = true
                continue
            }
            switch character {
            case "百":
                total += (currentDigit ?? 1) * 100
                currentDigit = nil
                hasValue = true
            case "十":
                total += (currentDigit ?? 1) * 10
                currentDigit = nil
                hasValue = true
            default:
                return nil
            }
        }

        if let currentDigit {
            total += currentDigit
        }
        return hasValue ? total : nil
    }

    private static let bilingualAcademicSynonyms: [String: [String]] = [
        "摘要": ["abstract", "summary"],
        "引言": ["introduction", "background"],
        "方法": ["method", "methodology", "approach"],
        "实验": ["experiment", "evaluation", "empirical"],
        "消融": ["ablation"],
        "数据集": ["dataset", "benchmark"],
        "局限": ["limitation", "future work"],
        "结论": ["conclusion", "summary"],
        "公式": ["equation", "formula", "derivation"],
        "架构": ["architecture", "framework"],
        "损失": ["loss", "objective"],
        "复杂度": ["complexity"],
        "基线": ["baseline"],
        "对比": ["baseline", "comparison"],
        "指标": ["metric", "metrics"],
        "训练": ["training"],
        "推理": ["inference"],
        "参考文献": ["reference", "bibliography"],
        "abstract": ["摘要"],
        "introduction": ["引言"],
        "method": ["方法"],
        "methodology": ["方法"],
        "experiment": ["实验"],
        "evaluation": ["实验", "评估"],
        "ablation": ["消融"],
        "dataset": ["数据集"],
        "benchmark": ["数据集", "基准"],
        "limitation": ["局限"],
        "conclusion": ["结论"],
        "equation": ["公式"],
        "formula": ["公式"],
        "architecture": ["架构"],
        "loss": ["损失"],
        "complexity": ["复杂度"],
        "baseline": ["基线", "对比"],
        "metric": ["指标"],
        "training": ["训练"],
        "inference": ["推理"]
    ]

    public static func bilingualExpandedTerms(for normalizedQuery: String) -> [String] {
        var extra: [String] = []
        for (key, synonyms) in bilingualAcademicSynonyms where normalizedQuery.contains(key) {
            extra.append(contentsOf: synonyms)
        }
        return extra
    }

    private func expandedTerms(from term: String) -> [String] {
        guard term.count >= 2 else {
            return []
        }
        let lower = term.lowercased()
        var terms = [term]
        terms.append(contentsOf: Self.bilingualExpandedTerms(for: lower))
        guard containsCJK(term) else {
            return terms
        }

        let characters = Array(term)
        for width in 2...min(4, characters.count) {
            guard characters.count >= width else {
                continue
            }
            for offset in 0...(characters.count - width) {
                let slice = String(characters[offset..<(offset + width)])
                terms.append(slice)
                terms.append(contentsOf: Self.bilingualExpandedTerms(for: slice))
            }
        }
        return terms
    }

    private func containsCJK(_ text: String) -> Bool {
        text.unicodeScalars.contains { scalar in
            switch scalar.value {
            case 0x3400...0x4DBF, 0x4E00...0x9FFF, 0xF900...0xFAFF:
                return true
            default:
                return false
            }
        }
    }

    private func isLikelyChapterQuery(_ query: String) -> Bool {
        let searchable = PaperTextChunker.searchableText(query)
        return searchable.contains("章") || searchable.contains("chapter") || searchable.contains("section")
    }

    private func merge(_ hit: PaperTextChunkSearchHit, into hitsByChunkID: inout [String: PaperTextChunkSearchHit]) {
        if let existing = hitsByChunkID[hit.chunk.id], existing.score >= hit.score {
            return
        }
        hitsByChunkID[hit.chunk.id] = hit
    }

    private func scopeOrderByFirstOccurrence(_ scopes: [PaperTextSearchScope]) -> [PaperTextSearchScope: Int] {
        var scopeOrder: [PaperTextSearchScope: Int] = [:]
        for (offset, scope) in scopes.enumerated() where scopeOrder[scope] == nil {
            scopeOrder[scope] = offset
        }
        return scopeOrder
    }

    private func hitPrecedes(
        _ lhs: PaperTextChunkSearchHit,
        _ rhs: PaperTextChunkSearchHit,
        scopeOrder: [PaperTextSearchScope: Int]
    ) -> Bool {
        if lhs.score != rhs.score {
            return lhs.score > rhs.score
        }
        let lhsScope = PaperTextSearchScope(paperID: lhs.chunk.paperID, attachmentID: lhs.chunk.attachmentID)
        let rhsScope = PaperTextSearchScope(paperID: rhs.chunk.paperID, attachmentID: rhs.chunk.attachmentID)
        let lhsOrder = scopeOrder[lhsScope] ?? 999
        let rhsOrder = scopeOrder[rhsScope] ?? 999
        if lhsOrder != rhsOrder {
            return lhsOrder < rhsOrder
        }
        if lhs.chunk.paperID != rhs.chunk.paperID {
            return lhs.chunk.paperID < rhs.chunk.paperID
        }
        if lhs.chunk.attachmentID != rhs.chunk.attachmentID {
            return lhs.chunk.attachmentID < rhs.chunk.attachmentID
        }
        if lhs.chunk.pageStart != rhs.chunk.pageStart {
            return lhs.chunk.pageStart < rhs.chunk.pageStart
        }
        if lhs.chunk.chunkIndex != rhs.chunk.chunkIndex {
            return lhs.chunk.chunkIndex < rhs.chunk.chunkIndex
        }
        return lhs.chunk.id < rhs.chunk.id
    }

    private func textFingerprint(_ text: String) -> String {
        var hash: UInt64 = 14_695_981_039_346_656_037
        for byte in text.utf8 {
            hash ^= UInt64(byte)
            hash &*= 1_099_511_628_211
        }
        return String(hash, radix: 16)
    }

    private func pageKey(_ chunk: PaperTextChunk) -> String {
        "\(chunk.paperID)|\(chunk.attachmentID)|\(chunk.pageStart)-\(chunk.pageEnd)"
    }

}

private struct RetrievalQueryPlan: Sendable {
    let originalQuery: String
    let variants: [String]
    let terms: [String]
    let requestedSectionKey: String?
    let requestedPageIndex: Int?
}

private extension PaperTextChunk {
    func matches(sectionKey requestedKey: String) -> Bool {
        if sectionKey == requestedKey || sectionKey?.hasPrefix("\(requestedKey).") == true {
            return true
        }
        return headingPath.contains { heading in
            let searchable = PaperTextChunker.searchableText(heading)
            return searchable.hasPrefix(requestedKey) || searchable.contains(" \(requestedKey) ")
        }
    }

    func overlaps(pageIndex: Int) -> Bool {
        pageStart <= pageIndex && pageEnd >= pageIndex
    }
}
