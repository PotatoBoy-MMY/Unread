//
//  SearchLibraryUseCase.swift
//  PaperReaderCore
//
//  作用：提供论文库检索、阅读状态/标签筛选与多维度排序（支持元数据检索与全库 FTS5 正文检索切换）。
//  运行：由 LibraryViewModel 在用户输入检索词或切换筛选/排序条件时调用。
//  输入：完整 PaperLibraryItem 列表与 LibraryFilterCriteria。
//  输出：过滤排序后的展示列表及正文命中片段映射（paperID -> 匹配摘录）。
//  注意事项：FTS5 全文检索利用已有 paper_text_chunks_fts 索引，不触发额外模型请求。
//

import Foundation

public enum LibrarySortOrder: String, CaseIterable, Sendable {
    case updatedDesc
    case lastOpenedDesc
    case yearDesc
    case titleAsc

    public var displayName: String {
        switch self {
        case .updatedDesc: return "最近更新"
        case .lastOpenedDesc: return "最近阅读"
        case .yearDesc: return "发表年份"
        case .titleAsc: return "标题 A-Z"
        }
    }
}

public struct LibraryFilterCriteria: Equatable, Sendable {
    public var searchQuery: String
    public var includeFullTextSearch: Bool
    public var readingStatusFilter: PaperReadingStatus?
    public var selectedTag: String?
    public var sortOrder: LibrarySortOrder

    public init(
        searchQuery: String = "",
        includeFullTextSearch: Bool = false,
        readingStatusFilter: PaperReadingStatus? = nil,
        selectedTag: String? = nil,
        sortOrder: LibrarySortOrder = .updatedDesc
    ) {
        self.searchQuery = searchQuery
        self.includeFullTextSearch = includeFullTextSearch
        self.readingStatusFilter = readingStatusFilter
        self.selectedTag = selectedTag
        self.sortOrder = sortOrder
    }
}

public struct LibrarySearchResult: Sendable {
    public let items: [PaperLibraryItem]
    public let fullTextSnippetsByPaperID: [String: String]

    public init(items: [PaperLibraryItem], fullTextSnippetsByPaperID: [String: String] = [:]) {
        self.items = items
        self.fullTextSnippetsByPaperID = fullTextSnippetsByPaperID
    }
}

public struct SearchLibraryUseCase: Sendable {
    private let textIndexRepository: PaperTextIndexRepository

    public init(textIndexRepository: PaperTextIndexRepository) {
        self.textIndexRepository = textIndexRepository
    }

    public func execute(items: [PaperLibraryItem], criteria: LibraryFilterCriteria) async throws -> LibrarySearchResult {
        let trimmedQuery = criteria.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        var snippetsByPaperID: [String: String] = [:]

        if criteria.includeFullTextSearch && !trimmedQuery.isEmpty {
            let scopes = items.compactMap { item -> PaperTextSearchScope? in
                guard let attachment = item.paperAttachment else { return nil }
                return PaperTextSearchScope(paperID: item.paper.id, attachmentID: attachment.id)
            }
            if !scopes.isEmpty {
                let terms = trimmedQuery
                    .components(separatedBy: .whitespacesAndNewlines)
                    .map { $0.trimmingCharacters(in: .punctuationCharacters) }
                    .filter { !$0.isEmpty }
                let hits = (try? await textIndexRepository.searchChunks(
                    scopes: scopes,
                    query: trimmedQuery,
                    terms: terms,
                    limit: 80
                )) ?? []
                for hit in hits where snippetsByPaperID[hit.chunk.paperID] == nil {
                    let preview = String(hit.chunk.text.prefix(140))
                        .replacingOccurrences(of: "\n", with: " ")
                    snippetsByPaperID[hit.chunk.paperID] = "p.\(hit.chunk.pageStart + 1): \(preview)…"
                }
            }
        }

        let loweredQuery = trimmedQuery.lowercased()
        let filtered = items.filter { item in
            let paper = item.paper
            if let statusFilter = criteria.readingStatusFilter, paper.readingStatus != statusFilter {
                return false
            }
            if let tag = criteria.selectedTag,
               !paper.tags.contains(where: { $0.caseInsensitiveCompare(tag) == .orderedSame }) {
                return false
            }
            if !loweredQuery.isEmpty {
                let matchedMetadata = paper.title.lowercased().contains(loweredQuery)
                    || paper.authors.contains(where: { $0.lowercased().contains(loweredQuery) })
                    || (paper.venue?.lowercased().contains(loweredQuery) ?? false)
                    || (paper.doi?.lowercased().contains(loweredQuery) ?? false)
                    || (paper.abstract?.lowercased().contains(loweredQuery) ?? false)
                    || paper.tags.contains(where: { $0.lowercased().contains(loweredQuery) })
                    || (paper.year.map(String.init)?.contains(loweredQuery) ?? false)
                let matchedFullText = snippetsByPaperID[paper.id] != nil
                if !matchedMetadata && !matchedFullText {
                    return false
                }
            }
            return true
        }

        let sorted = filtered.sorted { lhs, rhs in
            switch criteria.sortOrder {
            case .updatedDesc:
                return lhs.paper.updatedAt > rhs.paper.updatedAt
            case .lastOpenedDesc:
                let leftDate = lhs.paper.lastOpenedAt ?? lhs.paper.createdAt
                let rightDate = rhs.paper.lastOpenedAt ?? rhs.paper.createdAt
                return leftDate > rightDate
            case .yearDesc:
                let leftYear = lhs.paper.year ?? 0
                let rightYear = rhs.paper.year ?? 0
                if leftYear != rightYear {
                    return leftYear > rightYear
                }
                return lhs.paper.updatedAt > rhs.paper.updatedAt
            case .titleAsc:
                return lhs.paper.title.localizedCaseInsensitiveCompare(rhs.paper.title) == .orderedAscending
            }
        }

        return LibrarySearchResult(items: sorted, fullTextSnippetsByPaperID: snippetsByPaperID)
    }
}
