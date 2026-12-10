//
//  PaperAnnotation.swift
//  PaperReaderCore
//
//  作用：定义 PDF 阅读标注（高亮、批注、书签）与归一化页面矩形区域的值对象、清洗合并规则及领域实体。
//  运行：由 PaperAnnotationRepository 持久化至 SQLite paper_annotations 表，并在 PDFKit / PDF.js 渲染与 AI 上下文中使用。
//  输入：论文 ID、附件 ID、页码索引、归一化坐标矩形列表、摘录文本与批注内容。
//  输出：可编码、Equatable 且 Sendable 的 PaperAnnotation 领域实体及选区重合匹配结果。
//  注意事项：NormalizedPDFRect 采用与 PDFKit 页面坐标系一致的左下角原点归一化坐标 [0, 1]，PDF.js 写入时需做 Y 轴翻转转换。
//

import Foundation

public struct NormalizedPDFRect: Codable, Equatable, Hashable, Sendable {
    public var x: Double
    public var y: Double
    public var width: Double
    public var height: Double

    public init(x: Double, y: Double, width: Double, height: Double) {
        guard x.isFinite, y.isFinite, width.isFinite, height.isFinite else {
            self.x = 0
            self.y = 0
            self.width = 0
            self.height = 0
            return
        }
        let clampedX = max(0, min(1, x))
        let clampedY = max(0, min(1, y))
        self.x = clampedX
        self.y = clampedY
        self.width = max(0, min(1 - clampedX, width))
        self.height = max(0, min(1 - clampedY, height))
    }

    public var isEmpty: Bool {
        width <= 0.0001 || height <= 0.0001
    }

    public var area: Double {
        width * height
    }

    /// 过滤疑似容器层/整页遮罩的异常矩形，同时保留单行正文、大字号标题和纵向页边文字（如 arXiv 标识）。
    public var isOversizedForTextHighlight: Bool {
        (width > 0.65 && height > 0.45) || area > 0.35
    }

    public func contains(x px: Double, y py: Double, padding: Double = 0.004) -> Bool {
        px >= x - padding
            && px <= x + width + padding
            && py >= y - padding
            && py <= y + height + padding
    }

    public func overlapsHighlight(_ other: NormalizedPDFRect) -> Bool {
        let overlapX = min(x + width, other.x + other.width) - max(x, other.x)
        let overlapY = min(y + height, other.y + other.height) - max(y, other.y)
        return overlapX > max(0.004, min(width, other.width) * 0.15)
            && overlapY > min(height, other.height) * 0.35
    }

    /// 过滤空矩形及整页异常矩形，并将同一行内相邻或重叠的文本片段矩形合并为整行高亮框。
    public static func sanitizedHighlightRects(
        _ rects: [NormalizedPDFRect],
        maxCount: Int = 256
    ) -> [NormalizedPDFRect] {
        guard maxCount > 0 else {
            return []
        }

        var working = rects.filter { !$0.isEmpty && !$0.isOversizedForTextHighlight }
        guard !working.isEmpty else {
            return []
        }

        // 按自顶向下（归一化 y 越大越靠上）再从左到右排序，稳定合并同行片段
        working.sort { lhs, rhs in
            let lhsMidY = lhs.y + lhs.height * 0.5
            let rhsMidY = rhs.y + rhs.height * 0.5
            let tolerance = max(min(lhs.height, rhs.height) * 0.35, 0.002)
            if abs(lhsMidY - rhsMidY) > tolerance {
                return lhsMidY > rhsMidY
            }
            if lhs.x != rhs.x {
                return lhs.x < rhs.x
            }
            return lhs.width > rhs.width
        }

        var didMerge = true
        while didMerge {
            didMerge = false
            var nextPass: [NormalizedPDFRect] = []
            for candidate in working {
                if let matchIndex = nextPass.indices.reversed().first(where: { index in
                    canMergeSameLineHighlight(nextPass[index], candidate)
                }) {
                    nextPass[matchIndex] = unionRect(nextPass[matchIndex], candidate)
                    didMerge = true
                } else {
                    nextPass.append(candidate)
                }
            }
            working = nextPass
        }

        var deduplicated: [NormalizedPDFRect] = []
        for rect in working {
            let isDuplicate = deduplicated.contains { existing in
                abs(existing.x - rect.x) < 0.001
                    && abs(existing.y - rect.y) < 0.001
                    && abs(existing.width - rect.width) < 0.001
                    && abs(existing.height - rect.height) < 0.001
            }
            if !isDuplicate {
                deduplicated.append(rect)
                if deduplicated.count >= maxCount {
                    break
                }
            }
        }
        return deduplicated
    }

    private static func canMergeSameLineHighlight(
        _ lhs: NormalizedPDFRect,
        _ rhs: NormalizedPDFRect
    ) -> Bool {
        let minHeight = min(lhs.height, rhs.height)
        let maxHeight = max(lhs.height, rhs.height)
        guard minHeight > 0, maxHeight <= minHeight * 1.85 else {
            return false
        }

        let verticalOverlap = min(lhs.y + lhs.height, rhs.y + rhs.height) - max(lhs.y, rhs.y)
        guard verticalOverlap >= minHeight * 0.55 else {
            return false
        }

        let horizontalGap = max(lhs.x, rhs.x) - min(lhs.x + lhs.width, rhs.x + rhs.width)
        guard horizontalGap <= 0.015 else {
            return false
        }

        let union = unionRect(lhs, rhs)
        return !union.isOversizedForTextHighlight
    }

    private static func unionRect(
        _ lhs: NormalizedPDFRect,
        _ rhs: NormalizedPDFRect
    ) -> NormalizedPDFRect {
        let unionX = min(lhs.x, rhs.x)
        let unionY = min(lhs.y, rhs.y)
        let unionMaxX = max(lhs.x + lhs.width, rhs.x + rhs.width)
        let unionMaxY = max(lhs.y + lhs.height, rhs.y + rhs.height)
        return NormalizedPDFRect(
            x: unionX,
            y: unionY,
            width: unionMaxX - unionX,
            height: unionMaxY - unionY
        )
    }
}

public enum PaperAnnotationKind: String, Codable, CaseIterable, Sendable {
    case highlight
    case note
    case bookmark

    public var displayName: String {
        switch self {
        case .highlight:
            return "高亮"
        case .note:
            return "批注"
        case .bookmark:
            return "书签"
        }
    }
}

public enum PaperHighlightColor: String, Codable, CaseIterable, Sendable {
    case yellow
    case green
    case blue
    case pink
    case purple

    public var displayName: String {
        switch self {
        case .yellow:
            return "琥珀黄"
        case .green:
            return "薄荷绿"
        case .blue:
            return "天青蓝"
        case .pink:
            return "珊瑚粉"
        case .purple:
            return "薰衣草紫"
        }
    }

    public var rgbComponents: (red: Double, green: Double, blue: Double) {
        switch self {
        case .yellow:
            return (0.98, 0.80, 0.22)
        case .green:
            return (0.34, 0.78, 0.48)
        case .blue:
            return (0.33, 0.65, 0.96)
        case .pink:
            return (0.95, 0.44, 0.63)
        case .purple:
            return (0.68, 0.49, 0.96)
        }
    }

    public var cssRGBA: String {
        let c = rgbComponents
        return "rgba(\(Int(c.red * 255)), \(Int(c.green * 255)), \(Int(c.blue * 255)), 0.34)"
    }
}

public struct PaperAnnotation: Identifiable, Codable, Equatable, Sendable {
    public let id: String
    public let paperID: String
    public let attachmentID: String
    public var kind: PaperAnnotationKind
    public var color: PaperHighlightColor
    public var pageIndex: Int
    public var rects: [NormalizedPDFRect]
    public var quote: String
    public var comment: String
    public let createdAt: Date
    public var updatedAt: Date

    public init(
        id: String = UUID().uuidString,
        paperID: String,
        attachmentID: String,
        kind: PaperAnnotationKind,
        color: PaperHighlightColor = .yellow,
        pageIndex: Int,
        rects: [NormalizedPDFRect] = [],
        quote: String = "",
        comment: String = "",
        createdAt: Date = Date(),
        updatedAt: Date = Date()
    ) {
        self.id = id
        self.paperID = paperID
        self.attachmentID = attachmentID
        self.kind = kind
        self.color = color
        self.pageIndex = max(0, pageIndex)
        self.rects = rects
        self.quote = quote
        self.comment = comment
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }

    /// 查找与当前 PDF 选区重合的已有高亮/批注（支持几何矩形重叠与历史损坏矩形的文本兜底匹配）。
    public static func matchingHighlights(
        for selection: PDFSelectionContext,
        in annotations: [PaperAnnotation],
        fallbackPageIndex: Int,
        fallbackAttachmentID: String?
    ) -> [PaperAnnotation] {
        let targetPage = selection.pageRange?.lowerBound ?? fallbackPageIndex
        let targetAttachment = selection.attachmentID ?? fallbackAttachmentID
        let selectionSanitized = NormalizedPDFRect.sanitizedHighlightRects(selection.selectionRects)
        let normalizedSelectedText = normalizedHighlightText(selection.selectedText)

        return annotations.filter { item in
            guard item.kind != .bookmark else {
                return false
            }
            if let targetAttachment, item.attachmentID != targetAttachment {
                return false
            }
            guard item.pageIndex == targetPage else {
                return false
            }

            let itemRects = NormalizedPDFRect.sanitizedHighlightRects(item.rects)
            if !selectionSanitized.isEmpty,
               !itemRects.isEmpty,
               selectionSanitized.contains(where: { selRect in
                   itemRects.contains(where: { selRect.overlapsHighlight($0) })
               }) {
                return true
            }

            let normalizedQuote = normalizedHighlightText(item.quote)
            guard !normalizedSelectedText.isEmpty, !normalizedQuote.isEmpty else {
                return false
            }
            if normalizedQuote == normalizedSelectedText {
                return true
            }
            if min(normalizedQuote.count, normalizedSelectedText.count) >= 12 {
                return normalizedQuote.contains(normalizedSelectedText)
                    || normalizedSelectedText.contains(normalizedQuote)
            }
            return false
        }
    }

    private static func normalizedHighlightText(_ text: String) -> String {
        text.components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
            .lowercased()
    }
}
