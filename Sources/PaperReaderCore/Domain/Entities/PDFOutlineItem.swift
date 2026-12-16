//
//  PDFOutlineItem.swift
//  PaperReaderCore
//
//  作用：定义 PDF 目录大纲条目与 PDF 页内查找状态的值对象。
//  运行：由 PDFKit / Dark PDF.js 渲染器或章节索引回退逻辑产出，供 ReaderView 左侧导航抽屉与查找栏使用。
//  输入：目录标题、0 基页码索引、层级与子项；查找词、当前匹配序号与总匹配数。
//  输出：可树形/扁平化展示的目录结构及查找状态描述。
//  注意事项：页码统一使用 0-based index；部分无内嵌书签的论文由 ReaderViewModel 回退至 PaperTextSection。
//

import Foundation

public struct PDFOutlineItem: Identifiable, Equatable, Hashable, Sendable {
    public let id: String
    public let title: String
    public let pageIndex: Int
    public let level: Int
    public let children: [PDFOutlineItem]

    public init(
        id: String = UUID().uuidString,
        title: String,
        pageIndex: Int,
        level: Int = 0,
        children: [PDFOutlineItem] = []
    ) {
        self.id = id
        self.title = title
        self.pageIndex = max(0, pageIndex)
        self.level = max(0, level)
        self.children = children
    }

    public func flattened() -> [PDFOutlineItem] {
        [self] + children.flatMap { $0.flattened() }
    }
}

public struct PDFSearchState: Equatable, Sendable {
    public var query: String {
        didSet {
            let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
            guard term != oldValue.trimmingCharacters(in: .whitespacesAndNewlines) else { return }
            currentMatchIndex = 0
            totalMatches = 0
            isSearching = !term.isEmpty
        }
    }
    public private(set) var isSearching = false
    public var currentMatchIndex: Int
    public var totalMatches: Int
    public var isVisible: Bool

    public init(
        query: String = "",
        currentMatchIndex: Int = 0,
        totalMatches: Int = 0,
        isVisible: Bool = false
    ) {
        self.query = query
        self.currentMatchIndex = max(0, currentMatchIndex)
        self.totalMatches = max(0, totalMatches)
        self.isVisible = isVisible
    }

    public var matchStatusText: String {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return ""
        }
        if isSearching { return "查找中…" }
        guard totalMatches > 0 else {
            return "无匹配"
        }
        return "\(currentMatchIndex + 1) / \(totalMatches)"
    }
}
