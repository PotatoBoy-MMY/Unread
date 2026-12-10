//
//  ScholarlyMetadataLookupService.swift
//  PaperReaderCore
//
//  作用：定义学术题录在线检索与补全服务协议（支持 DOI、arXiv ID、URL 或标题查询）。
//  运行：由 EnrichPaperMetadataUseCase 与 ImportPaperFromIdentifierUseCase 调用。
//  输入：DOI、arXiv ID、学术页面 URL 或论文标题。
//  输出：包含 PaperMetadata、可选开放获取 PDF 下载地址与数据来源名称的匹配结果。
//  注意事项：仅直连公开学术数据库接口（arXiv / CrossRef / OpenAlex），不依赖私有后端。
//

import Foundation

public struct ScholarlyMetadataMatch: Equatable, Sendable {
    public let metadata: PaperMetadata
    public let pdfURL: URL?
    public let sourceName: String

    public init(metadata: PaperMetadata, pdfURL: URL? = nil, sourceName: String) {
        self.metadata = metadata
        self.pdfURL = pdfURL
        self.sourceName = sourceName
    }
}

public protocol ScholarlyMetadataLookupService: Sendable {
    func lookup(identifierOrTitle: String) async throws -> ScholarlyMetadataMatch?
}

extension ScholarlyMetadataLookupService {
    func firstMatch(for queries: [String]) async throws -> ScholarlyMetadataMatch? {
        for query in queries {
            try Task.checkCancellation()
            do {
                let match = try await lookup(identifierOrTitle: query)
                try Task.checkCancellation()
                if let match { return match }
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                try Task.checkCancellation()
            }
        }
        return nil
    }
}
