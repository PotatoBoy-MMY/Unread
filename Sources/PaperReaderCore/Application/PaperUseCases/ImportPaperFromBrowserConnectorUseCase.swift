//
//  ImportPaperFromBrowserConnectorUseCase.swift
//  PaperReaderCore
//
//  作用：下载浏览器抓取的 PDF 并传递可信题录和来源标识。
//  运行：由本地浏览器连接器接收抓取请求后调用。
//  输入：PDF 地址、网页地址和页面元数据。
//  输出：导入本地论文库的 Paper。
//  注意事项：下载服务负责管理和清理临时文件。
//

import Foundation

public struct ImportPaperFromBrowserConnectorUseCase: Sendable {
    private let downloadService: PaperAssetDownloadService
    private let importPaperUseCase: ImportPaperUseCase

    public init(
        downloadService: PaperAssetDownloadService,
        importPaperUseCase: ImportPaperUseCase
    ) {
        self.downloadService = downloadService
        self.importPaperUseCase = importPaperUseCase
    }

    public func execute(capture: BrowserConnectorCapture) async throws -> Paper {
        guard let scheme = capture.pdfURL.scheme?.lowercased(),
              scheme == "http" || scheme == "https" else {
            throw AppError.validation("浏览器抓取只支持 http 或 https PDF 地址。")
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
            metadataOverride: metadata(for: capture)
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
