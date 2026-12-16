//
//  SearchLibraryUseCase.swift
//  PaperReaderCore
//
//  作用：提供论文库检索、阅读状态/标签筛选与多维度排序（支持元数据检索与全库正文检索切换）。
//  运行：由 LibraryViewModel 在用户输入检索词或切换筛选/排序条件时调用。
//  输入：完整 PaperLibraryItem 列表与 LibraryFilterCriteria。
//  输出：过滤排序后的展示列表及正文命中片段映射（paperID -> 匹配摘录）。
//  注意事项：全文检索利用已有 paper_text_chunks_fts 索引，不触发额外模型请求。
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

public struct LibraryTextMatch: Equatable, Sendable {
    public let attachmentID: String?
    public let pageIndex: Int?
    public let snippet: String

    init(chunk: PaperTextChunk, attachment: Attachment, terms: [String]) {
        attachmentID = attachment.role == .paper ? nil : attachment.id
        let text = chunk.text
        let options: String.CompareOptions = [.caseInsensitive, .diacriticInsensitive, .widthInsensitive]
        let start = terms.compactMap { text.range(of: $0, options: options)?.lowerBound }.min() ?? text.startIndex
        let lower = text.index(start, offsetBy: -45, limitedBy: text.startIndex) ?? text.startIndex
        let upper = text.index(lower, offsetBy: 155, limitedBy: text.endIndex) ?? text.endIndex
        var preview = text[lower..<upper].split(whereSeparator: \.isWhitespace).joined(separator: " ")
        if lower > text.startIndex { preview = "…" + preview }
        if upper < text.endIndex { preview += "…" }

        // 分块器用双换行分隔非空页。跨过空白页时只能可靠确定区间和首尾页。
        var source = attachment.role == .paper ? "" : attachment.fileName + " · "
        if attachment.previewKind == .pdf {
            let breaks = text.components(separatedBy: "\n\n").count - 1
            let before = text[..<start].components(separatedBy: "\n\n").count - 1
            let contiguous = breaks == chunk.pageEnd - chunk.pageStart
            if contiguous || before == 0 || before == breaks {
                let page = contiguous ? chunk.pageStart + before : (before == 0 ? chunk.pageStart : chunk.pageEnd)
                pageIndex = page
                source += "p.\(page + 1) · "
            } else {
                pageIndex = chunk.pageStart
                source += "p.\(chunk.pageStart + 1)–\(chunk.pageEnd + 1) · "
            }
        } else {
            pageIndex = nil
        }
        snippet = source + preview
    }
}

public struct LibrarySearchResult: Sendable {
    public let items: [PaperLibraryItem]
    public let matches: [String: LibraryTextMatch]
    public let fullTextSnippetsByPaperID: [String: String]

    public init(items: [PaperLibraryItem], matches: [String: LibraryTextMatch]) {
        self.items = items
        self.matches = matches
        self.fullTextSnippetsByPaperID = matches.mapValues(\.snippet)
    }

    public init(items: [PaperLibraryItem], fullTextSnippetsByPaperID: [String: String] = [:]) {
        self.items = items
        self.matches = [:]
        self.fullTextSnippetsByPaperID = fullTextSnippetsByPaperID
    }
}

public struct SearchLibraryUseCase: Sendable {
    private let textIndexRepository: PaperTextIndexRepository

    public init(textIndexRepository: PaperTextIndexRepository) {
        self.textIndexRepository = textIndexRepository
    }

    public func execute(items: [PaperLibraryItem], criteria: LibraryFilterCriteria) async throws -> LibrarySearchResult {
        try Task.checkCancellation()
        let query = PaperTextChunker.searchableText(criteria.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines))
        let candidates = items.filter { item in
            if let status = criteria.readingStatusFilter, item.paper.readingStatus != status { return false }
            if let tag = criteria.selectedTag,
               !item.paper.tags.contains(where: { $0.caseInsensitiveCompare(tag) == .orderedSame }) { return false }
            return true
        }
        var matches: [String: LibraryTextMatch] = [:]
        if criteria.includeFullTextSearch && !query.isEmpty {
            let words = query.split(whereSeparator: \.isWhitespace).map(String.init)
            let terms = words.count > 32 ? [query] : words
            var attachments: [String: Attachment] = [:]
            var scopes: [PaperTextSearchScope] = []
            for item in candidates {
                let sources = [item.paperAttachment].compactMap { $0 } + item.supplementaryAttachments
                for file in sources where PaperTextSourceKind.classify(attachment: file).isIndexable {
                    scopes.append(PaperTextSearchScope(paperID: item.id, attachmentID: file.id))
                    attachments[file.id] = file
                }
            }
            let hits = try await textIndexRepository.libraryMatches(scopes: scopes, terms: terms)
            for hit in hits where matches[hit.paperID] == nil {
                guard let file = attachments[hit.attachmentID] else { continue }
                matches[hit.paperID] = LibraryTextMatch(chunk: hit, attachment: file, terms: terms)
            }
        }
        try Task.checkCancellation()
        let filtered = candidates.filter { item in
            if query.isEmpty || matches[item.id] != nil { return true }
            let paper = item.paper
            let fields = [paper.title, paper.venue, paper.doi, paper.abstract, paper.year.map(String.init)].compactMap { $0 }
            return (fields + paper.authors + paper.tags).contains { PaperTextChunker.searchableText($0).contains(query) }
        }

        let sorted = filtered.sorted { lhs, rhs in
            switch criteria.sortOrder {
            case .updatedDesc:
                return lhs.paper.updatedAt > rhs.paper.updatedAt
            case .lastOpenedDesc:
                switch (lhs.paper.lastOpenedAt, rhs.paper.lastOpenedAt) {
                case let (left?, right?):
                    if left != right {
                        return left > right
                    }
                    return lhs.paper.updatedAt > rhs.paper.updatedAt
                case (.some, .none):
                    return true
                case (.none, .some):
                    return false
                case (.none, .none):
                    if lhs.paper.createdAt != rhs.paper.createdAt {
                        return lhs.paper.createdAt > rhs.paper.createdAt
                    }
                    return lhs.paper.updatedAt > rhs.paper.updatedAt
                }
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

        return LibrarySearchResult(items: sorted, matches: matches)
    }
}
