//
//  PaperMetadata.swift
//  PaperReaderCore
//
//  作用：保存可选的论文题录字段，并按来源优先级补齐缺失值。
//  运行：由本地 PDF、浏览器抓取、在线题录服务及导入用例使用。
//  输入：标题、作者、年份、出版物、标识、摘要和标签。
//  输出：可跨任务传递的 PaperMetadata 值对象。
//  注意事项：合并标签时保留来源顺序并忽略大小写去重。
//

import Foundation

public struct PaperMetadata: Equatable, Sendable {
    public let title: String?
    public let authors: [String]
    public let year: Int?
    public let venue: String?
    public let doi: String?
    public let abstract: String?
    public let tags: [String]

    public init(
        title: String? = nil,
        authors: [String] = [],
        year: Int? = nil,
        venue: String? = nil,
        doi: String? = nil,
        abstract: String? = nil,
        tags: [String] = []
    ) {
        self.title = title
        self.authors = authors
        self.year = year
        self.venue = venue
        self.doi = doi
        self.abstract = abstract
        self.tags = tags
    }

    public static let empty = PaperMetadata()

    func fillingMissingFields(from fallback: PaperMetadata) -> PaperMetadata {
        func nonblank(_ value: String?) -> String? {
            let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed?.isEmpty == false ? trimmed : nil
        }

        var seenTags: Set<String> = []
        return PaperMetadata(
            title: nonblank(title) ?? fallback.title,
            authors: authors.isEmpty ? fallback.authors : authors,
            year: year ?? fallback.year,
            venue: nonblank(venue) ?? fallback.venue,
            doi: nonblank(doi) ?? fallback.doi,
            abstract: nonblank(abstract) ?? fallback.abstract,
            tags: (tags + fallback.tags).filter { seenTags.insert($0.lowercased()).inserted }
        )
    }
}
