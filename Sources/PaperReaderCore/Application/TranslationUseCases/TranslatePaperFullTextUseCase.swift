//
//  TranslatePaperFullTextUseCase.swift
//  PaperReaderCore
//
//  作用：编排 PDF 全文翻译用例，优先调度高质量 BabelDOC 排版引擎，未就绪时自动回退基础排版流水线。
//  运行：由 ReaderViewModel 在用户触发全文翻译时调用。
//  输入：论文 ID、附件 ID、可选目标语言、可选页码范围表达式（如 "1-5, 8"）以及进度回调。
//  输出：新导入的双语对照 / 纯译文 PDF 附件结果对象。
//  注意事项：页码范围解析保持纯 Swift 逻辑，不直接依赖 PDFKit。
//

import Foundation

/// 全文翻译用例。
///
/// 两条路径：
/// 1. 高质量排版引擎（BabelDOC / PDFMathTranslate-next 内核）：整份 PDF 交给引擎，
///    由引擎完成版面分析、段落重排、字体嵌入，输出「双语对照」与「纯译文」两份 PDF。
/// 2. 基础排版引擎（旧路径）：PDFKit 抽块 → 逐块翻译 → 覆盖原文位置。
///
/// 引擎未安装或不可用时自动回退到旧路径，保证功能始终可用。
public struct TranslatePaperFullTextUseCase: Sendable {
    private let paperRepository: PaperRepository
    private let attachmentRepository: AttachmentRepository
    private let fileStorageService: FileStorageService
    private let layoutExtractionService: PDFLayoutExtractionService
    private let translationEngine: DocumentTranslationEngine
    private let composer: TranslatedPDFComposer
    private let importSupplementaryAttachmentUseCase: ImportSupplementaryAttachmentUseCase
    private let highFidelityEngine: PDFFullTextTranslationEngineProviding?
    private let workspace: TranslationWorkspaceProviding
    private let translationSettingsRepository: TranslationSettingsRepository?

    public init(
        paperRepository: PaperRepository,
        attachmentRepository: AttachmentRepository,
        fileStorageService: FileStorageService,
        layoutExtractionService: PDFLayoutExtractionService,
        translationEngine: DocumentTranslationEngine,
        composer: TranslatedPDFComposer,
        importSupplementaryAttachmentUseCase: ImportSupplementaryAttachmentUseCase,
        highFidelityEngine: PDFFullTextTranslationEngineProviding? = nil,
        workspace: TranslationWorkspaceProviding,
        translationSettingsRepository: TranslationSettingsRepository? = nil
    ) {
        self.paperRepository = paperRepository
        self.attachmentRepository = attachmentRepository
        self.fileStorageService = fileStorageService
        self.layoutExtractionService = layoutExtractionService
        self.translationEngine = translationEngine
        self.composer = composer
        self.importSupplementaryAttachmentUseCase = importSupplementaryAttachmentUseCase
        self.highFidelityEngine = highFidelityEngine
        self.workspace = workspace
        self.translationSettingsRepository = translationSettingsRepository
    }

    public func execute(
        paperID: String,
        attachmentID: String,
        targetLanguage: String? = nil,
        pagesExpression: String? = nil,
        progress: @escaping @Sendable (PDFTranslationProgress) async -> Void = { _ in }
    ) async throws -> PDFTranslationOutcome {
        guard try await paperRepository.find(id: paperID) != nil else {
            throw AppError.notFound("未找到指定论文。")
        }
        guard let attachment = try await attachmentRepository.find(id: attachmentID, paperID: paperID) else {
            throw AppError.notFound("未找到指定附件。")
        }
        let normalizedPages = Self.normalizePagesExpression(pagesExpression)
        _ = try Self.parsePageIndices(normalizedPages, totalPages: nil)

        let sourceURL = try fileStorageService.resolve(relativePath: attachment.relativePath)
        let savedSettings = try? await translationSettingsRepository?.load()
        let configuredTargetLanguage = savedSettings?
            .targetLanguage
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .nilIfEmpty
        let resolvedTargetLanguage = targetLanguage?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
            ?? configuredTargetLanguage
            ?? "zh-Hans"

        if let highFidelityEngine, await highFidelityEngine.status().isReady {
            return try await executeWithHighFidelityEngine(
                paperID: paperID,
                sourceURL: sourceURL,
                targetLanguage: resolvedTargetLanguage,
                pagesExpression: normalizedPages,
                engine: highFidelityEngine,
                progress: progress
            )
        }

        return try await executeWithBlockPipeline(
            paperID: paperID,
            sourceURL: sourceURL,
            targetLanguage: resolvedTargetLanguage,
            pagesExpression: normalizedPages,
            enableOCRFallback: savedSettings?.enableOCRFallback ?? true,
            progress: progress
        )
    }

    public static func normalizePagesExpression(_ expression: String?) -> String? {
        guard let raw = expression?.trimmingCharacters(in: .whitespacesAndNewlines),
              !raw.isEmpty else {
            return nil
        }

        let commaNormalized = raw.replacingOccurrences(of: "，", with: ",")
        let normalizedTokens = commaNormalized
            .split(separator: ",", omittingEmptySubsequences: false)
            .map { rawToken -> String in
                let token = rawToken.trimmingCharacters(in: .whitespacesAndNewlines)
                guard token.contains("-") else {
                    return token
                }
                let bounds = token.split(separator: "-", omittingEmptySubsequences: false)
                guard bounds.count == 2 else {
                    return token
                }
                let start = bounds[0].trimmingCharacters(in: .whitespacesAndNewlines)
                let end = bounds[1].trimmingCharacters(in: .whitespacesAndNewlines)
                return "\(start)-\(end)"
            }
        return normalizedTokens.joined(separator: ",")
    }

    public static func parsePageIndices(_ expression: String?, totalPages: Int? = nil) throws -> Set<Int>? {
        guard let raw = expression?.trimmingCharacters(in: .whitespacesAndNewlines),
              !raw.isEmpty else {
            return nil
        }

        let normalized = raw.replacingOccurrences(of: "，", with: ",")
        let tokens = normalized.split(separator: ",", omittingEmptySubsequences: false)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }

        guard !tokens.isEmpty, tokens.allSatisfy({ !$0.isEmpty }) else {
            throw AppError.validation("页码范围格式无效，请使用类似 \"1-5, 8\" 的格式。")
        }

        var indices: Set<Int> = []
        for token in tokens {
            if token.contains("-") {
                let bounds = token.split(separator: "-", omittingEmptySubsequences: false)
                    .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                guard bounds.count == 2,
                      let start = Int(bounds[0]),
                      let end = Int(bounds[1]),
                      start >= 1,
                      end >= start else {
                    throw AppError.validation("页码范围无效：\(token)。请使用 \"起始页-结束页\"。")
                }
                guard end - start <= 10_000 else {
                    throw AppError.validation("单次指定页码范围过大：\(token)。")
                }
                if let totalPages, totalPages > 0, end > totalPages {
                    throw AppError.validation("页码范围 \(token) 超出文档总页数（共 \(totalPages) 页）。")
                }
                for page in start...end {
                    indices.insert(page - 1)
                }
            } else {
                guard let page = Int(token), page >= 1 else {
                    throw AppError.validation("页码无效：\(token)。页码需为大于 0 的整数。")
                }
                if let totalPages, totalPages > 0, page > totalPages {
                    throw AppError.validation("页码 \(page) 超出文档总页数（共 \(totalPages) 页）。")
                }
                indices.insert(page - 1)
            }
        }
        return indices
    }

    // MARK: - 高质量排版引擎

    private func executeWithHighFidelityEngine(
        paperID: String,
        sourceURL: URL,
        targetLanguage: String,
        pagesExpression: String?,
        engine: PDFFullTextTranslationEngineProviding,
        progress: @escaping @Sendable (PDFTranslationProgress) async -> Void
    ) async throws -> PDFTranslationOutcome {
        await progress(PDFTranslationProgress(phase: .extracting, stageLabel: "准备翻译…", fraction: 0))
        let outputDirectory = workspace.makeTemporaryDirectory(prefix: "pdf-translation")
        defer { workspace.removeDirectory(at: outputDirectory) }

        let artifacts = try await engine.translate(
            PDFFullTextTranslationRequest(
                sourceURL: sourceURL,
                outputDirectory: outputDirectory,
                targetLanguage: targetLanguage,
                pages: pagesExpression
            ),
            progress: progress
        )

        await progress(PDFTranslationProgress(phase: .saving, stageLabel: "保存译文…", fraction: 0.98))
        var imported: [Attachment] = []
        if let dualURL = artifacts.dualPDFURL {
            imported.append(try await importSupplementaryAttachmentUseCase.execute(paperID: paperID, sourceURL: dualURL))
        }
        if let monoURL = artifacts.monoPDFURL {
            imported.append(try await importSupplementaryAttachmentUseCase.execute(paperID: paperID, sourceURL: monoURL))
        }
        guard let primary = imported.first else {
            throw AppError.validation("翻译引擎没有输出可用的 PDF 文件。")
        }

        return PDFTranslationOutcome(
            attachment: primary,
            extraAttachments: Array(imported.dropFirst()),
            pageCount: artifacts.pageCount,
            translatedBlockCount: 0,
            failedBlockCount: 0,
            skippedBlockCount: 0,
            engine: .babeldoc
        )
    }

    // MARK: - 基础排版引擎

    private func executeWithBlockPipeline(
        paperID: String,
        sourceURL: URL,
        targetLanguage: String,
        pagesExpression: String?,
        enableOCRFallback: Bool,
        progress: @escaping @Sendable (PDFTranslationProgress) async -> Void
    ) async throws -> PDFTranslationOutcome {
        await progress(.initial)
        let layouts: [PDFTranslationPageLayout]
        if let pdfKitExtractor = layoutExtractionService as? PDFKitLayoutExtractionService {
            let pageIndices = try Self.parsePageIndices(pagesExpression, totalPages: nil)
            layouts = try await pdfKitExtractor.extractPageLayouts(
                from: sourceURL,
                enableOCRFallback: enableOCRFallback,
                pageIndices: pageIndices
            )
            try Task.checkCancellation()
            guard !layouts.isEmpty else {
                if pagesExpression != nil {
                    throw AppError.validation("所选页码范围超出论文总页数，没有可翻译页面。")
                }
                throw AppError.invalidPDF
            }
        } else {
            let extracted = try await layoutExtractionService.extractPageLayouts(from: sourceURL)
            try Task.checkCancellation()
            guard !extracted.isEmpty else {
                throw AppError.invalidPDF
            }
            if let pageIndices = try Self.parsePageIndices(pagesExpression, totalPages: extracted.count) {
                layouts = extracted.filter { pageIndices.contains($0.pageIndex) }
            } else {
                layouts = extracted
            }
            guard !layouts.isEmpty else {
                throw AppError.validation("所选页码范围没有可翻译页面。")
            }
        }

        let repeatedHeaderFooterIDs = PDFTranslationBlockFilter.repeatedHeaderFooterBlockIDs(in: layouts)
        var translatedLayouts = layouts
        var eligibleBlockIDs: [String] = []
        var skippedCount = 0
        for layoutIndex in translatedLayouts.indices {
            let page = translatedLayouts[layoutIndex]
            for blockIndex in page.blocks.indices {
                let block = page.blocks[blockIndex]
                let isEligible = PDFTranslationBlockFilter.isTranslatable(block)
                    && !PDFTranslationBlockFilter.isVerticalStamp(block, pageWidth: page.pageWidth, pageHeight: page.pageHeight)
                    && !repeatedHeaderFooterIDs.contains(block.id)
                if isEligible {
                    eligibleBlockIDs.append(block.id)
                } else {
                    skippedCount += 1
                }
            }
        }

        guard !eligibleBlockIDs.isEmpty else {
            throw AppError.validation("该 PDF 没有可翻译的文本层（可能是扫描件或纯图片 PDF）。")
        }

        let totalBlocks = eligibleBlockIDs.count
        var blocksDone = 0
        var failedCount = 0
        await progress(PDFTranslationProgress(
            phase: .translating,
            pagesDone: layouts.count,
            totalPages: layouts.count,
            blocksDone: 0,
            totalBlocks: totalBlocks
        ))

        let blockTextsByID = Dictionary(
            uniqueKeysWithValues: translatedLayouts.flatMap { page in page.blocks.map { ($0.id, $0.text) } }
        )
        let batchRanges = PDFTranslationBatchPlanner.planBatchRanges(blockTexts: eligibleBlockIDs.map { blockTextsByID[$0] ?? "" })

        for (batchIndex, range) in batchRanges.enumerated() {
            try Task.checkCancellation()
            let batchIDs = Array(eligibleBlockIDs[range])
            let batchTexts = batchIDs.map { blockTextsByID[$0] ?? "" }
            do {
                let translations = try await translationEngine.translate(texts: batchTexts, targetLanguage: targetLanguage)
                apply(translations: translations, to: batchIDs, in: &translatedLayouts)
                failedCount += translations.filter { ($0 ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }.count
            } catch is CancellationError {
                throw CancellationError()
            } catch let error as AppError where batchIndex == 0 {
                // 首批失败通常是配置问题（未配置 API、密钥无效等），直接终止并提示。
                throw error
            } catch {
                failedCount += batchIDs.count
            }
            blocksDone += batchIDs.count
            await progress(PDFTranslationProgress(
                phase: .translating,
                pagesDone: layouts.count,
                totalPages: layouts.count,
                blocksDone: blocksDone,
                totalBlocks: totalBlocks,
                failedBlocks: failedCount
            ))
        }

        try Task.checkCancellation()
        await progress(PDFTranslationProgress(
            phase: .composing,
            pagesDone: layouts.count,
            totalPages: layouts.count,
            blocksDone: blocksDone,
            totalBlocks: totalBlocks,
            failedBlocks: failedCount
        ))
        let composedURL = try await composer.compose(sourceURL: sourceURL, pages: translatedLayouts)
        defer { composer.removeComposedDocument(at: composedURL) }

        await progress(PDFTranslationProgress(
            phase: .saving,
            pagesDone: layouts.count,
            totalPages: layouts.count,
            blocksDone: blocksDone,
            totalBlocks: totalBlocks,
            failedBlocks: failedCount
        ))
        let translatedAttachment = try await importSupplementaryAttachmentUseCase.execute(paperID: paperID, sourceURL: composedURL)

        return PDFTranslationOutcome(
            attachment: translatedAttachment,
            pageCount: layouts.count,
            translatedBlockCount: blocksDone - failedCount,
            failedBlockCount: failedCount,
            skippedBlockCount: skippedCount,
            engine: .legacy
        )
    }

    private func apply(
        translations: [String?],
        to blockIDs: [String],
        in layouts: inout [PDFTranslationPageLayout]
    ) {
        guard translations.count == blockIDs.count else {
            return
        }
        let translationByID = Dictionary(uniqueKeysWithValues: zip(blockIDs, translations))
        for layoutIndex in layouts.indices {
            for blockIndex in layouts[layoutIndex].blocks.indices {
                let blockID = layouts[layoutIndex].blocks[blockIndex].id
                guard let wrappedTranslation = translationByID[blockID], let stored = wrappedTranslation else {
                    continue
                }
                let translation = stored.trimmingCharacters(in: .whitespacesAndNewlines)
                if !translation.isEmpty {
                    layouts[layoutIndex].blocks[blockIndex].translatedText = translation
                }
            }
        }
    }
}

private extension String {
    var nilIfEmpty: String? {
        isEmpty ? nil : self
    }
}
