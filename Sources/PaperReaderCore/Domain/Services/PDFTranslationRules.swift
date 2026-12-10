//
//  PDFTranslationRules.swift
//  PaperReaderCore
//
//  作用：提供全文翻译的纯函数领域规则（行合并成段、分栏探测、页眉页脚与水印过滤及请求分批规划）。
//  运行：由 PDFKitLayoutExtractionService 与 TranslatePaperFullTextUseCase 调用。
//  输入：每页提取的 PDFLayoutLine 数组及块文本长度上限。
//  输出：过滤后可翻译段落块与按配额切分的批次索引范围。
//  注意事项：纯 Swift 算法不依赖 PDFKit，便于冒烟测试和单元测试直接验证。
//

import Foundation

/// 行级文本 → 段落级文本块的合并规则（纯函数，不依赖 PDFKit，便于测试）。
public enum PDFLayoutBlockGrouper {
    public static func groupLines(lines: [PDFLayoutLine], pageIndex: Int) -> [PDFLayoutBlock] {
        let cleanLines = lines.filter { !$0.text.isEmpty && !$0.rect.isDegenerate }
        guard !cleanLines.isEmpty else {
            return []
        }

        let medianHeight = median(cleanLines.map(\.rect.height))
        let columns = detectColumns(in: cleanLines, tolerance: medianHeight * 2)

        var unassignedBlocks: [PendingBlock] = []
        for (columnIndex, columnLines) in columns.columns.enumerated() {
            let columnOrder = columnIndex + 1
            for var block in groupColumn(columnLines, medianHeight: medianHeight) {
                block.columnOrder = columnOrder
                unassignedBlocks.append(block)
            }
        }
        // 横跨分栏的行（大标题、通栏图注）各自成块
        for line in columns.spanningLines {
            unassignedBlocks.append(
                PendingBlock(
                    rect: line.rect,
                    approximateLineHeight: line.rect.height,
                    lines: [line],
                    columnOrder: 0
                )
            )
        }

        // 阅读顺序：跨栏块在前（按自上而下），其次左栏/单栏自上而下，最后右栏自上而下
        let orderedBlocks = unassignedBlocks.sorted { left, right in
            if left.columnOrder != right.columnOrder {
                return left.columnOrder < right.columnOrder
            }
            if abs(left.rect.minY - right.rect.minY) > 0.5 {
                return left.rect.minY > right.rect.minY
            }
            return left.rect.minX < right.rect.minX
        }

        return orderedBlocks.enumerated().map { index, pending in
            PDFLayoutBlock(
                id: "p\(pageIndex)b\(index)",
                pageIndex: pageIndex,
                rect: pending.rect,
                approximateLineHeight: pending.approximateLineHeight,
                text: joinedText(of: pending.lines)
            )
        }
    }

    // MARK: - 分栏检测

    private struct ColumnDetectionResult {
        let columns: [[PDFLayoutLine]]
        let spanningLines: [PDFLayoutLine]
    }

    /// 尝试寻找一条垂直装订线：两侧各有足大行数，且允许少量横跨两栏的行。
    private static func detectColumns(in lines: [PDFLayoutLine], tolerance: Double) -> ColumnDetectionResult {
        let minSideCount = max(3, lines.count / 4)
        let candidateSplits = lines
            .map(\.rect.maxX)
            .sorted()
            .uniqued()

        for split in candidateSplits.reversed() {
            var left: [PDFLayoutLine] = []
            var right: [PDFLayoutLine] = []
            var spanning: [PDFLayoutLine] = []
            for line in lines {
                if line.rect.maxX <= split + tolerance {
                    left.append(line)
                } else if line.rect.minX >= split - tolerance {
                    right.append(line)
                } else {
                    spanning.append(line)
                }
            }
            let sideCount = min(left.count, right.count)
            if sideCount >= minSideCount, spanning.count <= lines.count / 4 {
                return ColumnDetectionResult(
                    columns: [left, right],
                    spanningLines: spanning
                )
            }
        }
        return ColumnDetectionResult(columns: [lines], spanningLines: [])
    }

    // MARK: - 栏内合并

    private struct PendingBlock {
        var rect: PDFLayoutRect
        var approximateLineHeight: Double
        var lines: [PDFLayoutLine]
        var columnOrder: Int = 1
    }

    private static func groupColumn(_ lines: [PDFLayoutLine], medianHeight: Double) -> [PendingBlock] {
        let sorted = lines.sorted { left, right in
            if abs(left.rect.minY - right.rect.minY) > 0.01 {
                return left.rect.minY > right.rect.minY
            }
            return left.rect.minX < right.rect.minX
        }

        var blocks: [PendingBlock] = []
        for line in sorted {
            if var current = blocks.last, shouldMerge(current: current, line: line, medianHeight: medianHeight) {
                current.rect = current.rect.union(line.rect)
                current.approximateLineHeight = median(current.lines.map(\.rect.height) + [line.rect.height])
                current.lines.append(line)
                blocks[blocks.count - 1] = current
            } else {
                blocks.append(
                    PendingBlock(
                        rect: line.rect,
                        approximateLineHeight: line.rect.height,
                        lines: [line]
                    )
                )
            }
        }
        return blocks
    }

    private static func shouldMerge(current: PendingBlock, line: PDFLayoutLine, medianHeight: Double) -> Bool {
        // 行高异常大的行（图注、公式片段）不与正文粘连
        guard line.rect.height <= medianHeight * 2.2 else {
            return false
        }
        // 纵向间距：下一行的顶部距块底部不超过约一个行高
        let verticalGap = current.rect.minY - line.rect.maxY
        guard verticalGap <= medianHeight * 1.05, verticalGap >= -medianHeight * 0.6 else {
            return false
        }
        // 横向必须有实质重叠
        let overlap = current.rect.horizontalOverlapWidth(with: line.rect)
        let narrower = min(current.rect.width, line.rect.width)
        guard overlap >= narrower * 0.3 else {
            return false
        }
        // 左对齐、右对齐（两端对齐）或居中，三者之一成立才视为同一段
        let leftAligned = abs(line.rect.minX - current.rect.minX) <= medianHeight * 0.8
        let rightAligned = abs(line.rect.maxX - current.rect.maxX) <= medianHeight * 0.8
        let centered = abs(line.rect.midX - current.rect.midX) <= medianHeight
        return leftAligned || rightAligned || centered
    }

    private static func joinedText(of lines: [PDFLayoutLine]) -> String {
        var result = ""
        for line in lines {
            if result.isEmpty {
                result = line.text
            } else if result.hasSuffix("-") {
                // 英文行尾连字符：去连字符合并
                result = String(result.dropLast()) + line.text
            } else {
                result += " " + line.text
            }
        }
        return result
    }

    private static func median(_ values: [Double]) -> Double {
        let sorted = values.sorted()
        guard !sorted.isEmpty else {
            return 0
        }
        let middle = sorted.count / 2
        if sorted.count.isMultiple(of: 2) {
            return (sorted[middle - 1] + sorted[middle]) / 2
        }
        return sorted[middle]
    }
}

private extension Sequence where Element: Comparable {
    func uniqued() -> [Element] {
        var seen: [Element] = []
        for element in self where !seen.contains(element) {
            seen.append(element)
        }
        return seen
    }
}

/// 判定哪些文本块不需要翻译（纯函数规则）。
public enum PDFTranslationBlockFilter {
    /// 至少包含 4 个字母/数字字符；用于跳过页码、纯符号等噪声块。
    public static func isTranslatable(_ block: PDFLayoutBlock) -> Bool {
        let alphanumericCount = block.text.unicodeScalars
            .filter { CharacterSet.alphanumerics.contains($0) }
            .count
        return alphanumericCount >= 4
    }

    /// 纵向长条文本块（如 arXiv 侧边水印）。
    public static func isVerticalStamp(_ block: PDFLayoutBlock, pageWidth: Double, pageHeight: Double) -> Bool {
        guard pageWidth > 0, pageHeight > 0 else {
            return false
        }
        return block.rect.width < pageWidth * 0.12 && block.rect.height > pageHeight * 0.4
    }

    /// 跨页重复出现在页面顶部/底部条带内的文本块 ID（页眉、页脚、页码）。
    public static func repeatedHeaderFooterBlockIDs(in pages: [PDFTranslationPageLayout]) -> Set<String> {
        guard pages.count >= 3 else {
            return []
        }
        let threshold = max(3, (pages.count + 1) / 2)
        var occurrences: [String: [String]] = [:]
        for page in pages {
            for block in page.blocks {
                let inBand = block.rect.minY > page.pageHeight * 0.90 || block.rect.maxY < page.pageHeight * 0.08
                guard inBand else {
                    continue
                }
                let key = normalizedKey(block.text)
                occurrences[key, default: []].append(block.id)
            }
        }
        var result: Set<String> = []
        for (_, ids) in occurrences where ids.count >= threshold {
            result.formUnion(ids)
        }
        return result
    }

    private static func normalizedKey(_ text: String) -> String {
        text.components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
            .lowercased()
    }
}

/// 把待翻译文本块切成请求批次（纯函数规则）。
public enum PDFTranslationBatchPlanner {
    public static func planBatchRanges(
        blockTexts: [String],
        maxCharactersPerBatch: Int = 2_400,
        maxBlocksPerBatch: Int = 14
    ) -> [Range<Int>] {
        var ranges: [Range<Int>] = []
        var start = 0
        while start < blockTexts.count {
            var characterCount = 0
            var end = start
            while end < blockTexts.count {
                let textLength = blockTexts[end].count
                if end > start, (characterCount + textLength > maxCharactersPerBatch || end - start >= maxBlocksPerBatch) {
                    break
                }
                characterCount += textLength
                end += 1
            }
            ranges.append(start..<end)
            start = end
        }
        return ranges
    }
}
