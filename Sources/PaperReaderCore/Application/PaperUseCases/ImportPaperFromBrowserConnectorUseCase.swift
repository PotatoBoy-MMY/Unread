//
//  ImportPaperFromBrowserConnectorUseCase.swift
//  PaperReaderCore
//
//  作用：下载浏览器抓取的 PDF 并传递可信题录、来源标识及可选目标文件夹归属。
//  运行：由本地浏览器连接器接收抓取请求后调用。
//  输入：PDF 地址、网页地址、页面元数据与可选目标文件夹 ID。
//  输出：导入本地论文库的 Paper。
//  注意事项：若指定了目标文件夹且传入 folderRepository，会在下载 PDF 前先校验目标文件夹是否存在；下载服务负责管理和清理临时文件。
//

import Foundation

public struct ImportPaperFromBrowserConnectorUseCase: Sendable {
    private let downloadService: PaperAssetDownloadService
    private let importPaperUseCase: ImportPaperUseCase
    private let folderRepository: FolderRepository?

    public init(
        downloadService: PaperAssetDownloadService,
        importPaperUseCase: ImportPaperUseCase,
        folderRepository: FolderRepository? = nil
    ) {
        self.downloadService = downloadService
        self.importPaperUseCase = importPaperUseCase
        self.folderRepository = folderRepository
    }

    public func execute(capture: BrowserConnectorCapture) async throws -> Paper {
        guard let scheme = capture.pdfURL.scheme?.lowercased(),
              scheme == "http" || scheme == "https" else {
            throw AppError.validation("浏览器抓取只支持 http 或 https PDF 地址。")
        }

        let normalizedTargetFolderID: String?
        if let rawFolderID = capture.targetFolderID?.trimmingCharacters(in: .whitespacesAndNewlines),
           !rawFolderID.isEmpty {
            if let folderRepository,
               try await folderRepository.find(id: rawFolderID) == nil {
                throw AppError.notFound("所选文件夹不存在，请重新选择。")
            }
            normalizedTargetFolderID = rawFolderID
        } else {
            normalizedTargetFolderID = nil
        }

        let asset = try await downloadService.downloadPDF(
            from: capture.pdfURL,
            suggestedFileName: preferredFileName(for: capture)
        )
        defer {
            downloadService.removeTemporaryAsset(asset)
        }

        return try await importPaperUseCase.execute(
            sourceURL: asset.localURL,
            metadataOverride: metadata(for: capture),
            targetFolderID: normalizedTargetFolderID
        )
    }

    private func metadata(for capture: BrowserConnectorCapture) -> PaperMetadata {
        let urls = [capture.pageURL, capture.pdfURL].compactMap { $0 }
        let incoming = capture.metadata
        let doi = ([incoming.doi].compactMap { $0 } + urls.map(\.absoluteString))
            .lazy.compactMap { ScholarlyIdentifier.doi(in: $0) }.first
        let arXivID = urls.lazy.compactMap {
            ScholarlyIdentifier.arXivID(in: $0.absoluteString, allowBare: false)
        }.first
        return PaperMetadata(
            title: PaperTitleResolver.trustedCandidate(incoming.title),
            authors: incoming.authors,
            year: incoming.year,
            venue: incoming.venue,
            doi: doi,
            abstract: incoming.abstract,
            tags: incoming.tags
        ).fillingMissingFields(from: PaperMetadata(tags: arXivID.map { ["arXiv:\($0)"] } ?? []))
    }

    private func preferredFileName(for capture: BrowserConnectorCapture) -> String? {
        if let suggested = capture.suggestedFileName?.trimmingCharacters(in: .whitespacesAndNewlines),
           !suggested.isEmpty {
            return suggested
        }
        if let title = PaperTitleResolver.trustedCandidate(capture.metadata.title) {
            return title + ".pdf"
        }
        let lastPath = capture.pdfURL.lastPathComponent.trimmingCharacters(in: .whitespacesAndNewlines)
        return lastPath.isEmpty ? nil : lastPath
    }
}
