//
//  PDFKitPaperMetadataExtractionService.swift
//  PaperReaderCore
//
//  作用：基于 PDFKit 解析论文 PDF 的基础题录元数据（标题、作者、DOI、arXiv ID 提示、发表年份、期刊会议与关键词）。
//  运行：在导入本地 PDF 论文时由 ImportPaperUseCase 异步调用。
//  输入：本地 PDF 文件 URL。
//  输出：PaperMetadata 值对象。
//  注意事项：使用 XMP、前两页版面与纯文本判断标题，从内嵌元数据、文件名和前三页文本提取标识。
//

import AppKit
import CoreGraphics
import Foundation
import PDFKit

public struct PDFKitPaperMetadataExtractionService: PaperMetadataExtractionService {
    public init() {}

    public func metadata(from url: URL) async throws -> PaperMetadata {
        try await Task.detached(priority: .utility) {
            guard let document = PDFDocument(url: url), !document.isLocked, document.pageCount > 0 else {
                throw AppError.invalidPDF
            }

            let attributes = document.documentAttributes ?? [:]
            let authorText = textAttribute(.authorAttribute, in: attributes)
            let subject = textAttribute(.subjectAttribute, in: attributes)
            let keywords = keywordsAttribute(in: attributes)
            let fileStem = url.deletingPathExtension().lastPathComponent
            let xmp = Self.xmpData(from: document).map(Self.parseXMP) ?? XMPMetadata()
            let pages = (0..<min(3, document.pageCount)).compactMap { document.page(at: $0) }
            let pageTexts = pages.compactMap(\.string)
            let firstPageText = pages.first?.string

            let infoTitle = PaperTitleResolver.sanitizedDocumentTitle(
                textAttribute(.titleAttribute, in: attributes),
                fileStem: fileStem
            )
            let xmpTitle = PaperTitleResolver.sanitizedDocumentTitle(xmp.title, fileStem: fileStem)
            let firstPageLayoutTitle = pages.first.flatMap { Self.inferTitleFromLayout($0) }
            var title: String?
            if let xmpTitle, let firstPageLayoutTitle,
               PaperTitleResolver.preservesPrefix(candidate: firstPageLayoutTitle, over: xmpTitle) {
                title = firstPageLayoutTitle
            } else {
                title = xmpTitle ?? firstPageLayoutTitle ?? infoTitle
            }
            if title == nil, pages.count > 1 {
                title = Self.inferTitleFromLayout(pages[1])
            }
            if title == nil {
                title = pages.prefix(2).lazy.compactMap { $0.string.flatMap(Self.inferTitle(from:)) }.first
            }

            let infoValues = attributes.keys.sorted { String(describing: $0) < String(describing: $1) }
                .flatMap { key -> [String] in
                    if let value = attributes[key] as? String { return [value] }
                    return attributes[key] as? [String] ?? []
                }
            let metadataValues = xmp.identifierValues + Self.identifierValues(from: document) + infoValues
            let extractedDOI = metadataValues.lazy.compactMap(Self.extractDOI(from:)).first
                ?? ScholarlyIdentifier.doi(inFileStem: fileStem)
                ?? pageTexts.lazy.compactMap(Self.extractDOI(from:)).first
            let arXivID = (metadataValues + [fileStem]).lazy.compactMap { ScholarlyIdentifier.arXivID(in: $0) }.first
                ?? pageTexts.lazy.compactMap { ScholarlyIdentifier.arXivID(in: $0, allowBare: false) }.first

            let extractedYear = Self.extractYear(from: firstPageText, creationDate: attributes[PDFDocumentAttribute.creationDateAttribute] as? Date)

            return PaperMetadata(
                title: title,
                authors: xmp.authors.isEmpty ? Self.parseAuthors(authorText) : xmp.authors,
                year: extractedYear,
                venue: xmp.venue ?? subject?.nilIfBlank,
                doi: extractedDOI,
                tags: keywords
            ).fillingMissingFields(from: PaperMetadata(tags: arXivID.map { ["arXiv:\($0)"] } ?? []))
        }.value
    }

    private static func xmpData(from document: PDFDocument) -> Data? {
        var stream: CGPDFStreamRef?
        guard let catalog = document.documentRef?.catalog,
              CGPDFDictionaryGetStream(catalog, "Metadata", &stream), let stream else { return nil }
        var format = CGPDFDataFormat.raw
        guard let data = CGPDFStreamCopyData(stream, &format), format == .raw else { return nil }
        return data as Data
    }

    private static func identifierValues(from document: PDFDocument) -> [String] {
        guard let info = document.documentRef?.info else { return [] }
        return ["DOI", "doi", "arXiv", "ArXiv", "Identifier"].compactMap { key in
            var value: CGPDFStringRef?
            guard CGPDFDictionaryGetString(info, key, &value), let value,
                  let text = CGPDFStringCopyTextString(value) else { return nil }
            return text as String
        }
    }

    private struct XMPMetadata {
        var title: String?
        var authors: [String] = []
        var venue: String?
        var identifierValues: [String] = []
    }

    private static func parseXMP(_ data: Data) -> XMPMetadata {
        guard let xml = try? XMLDocument(data: data, options: [.nodeLoadExternalEntitiesNever]) else {
            return XMPMetadata()
        }
        let elements = ((try? xml.nodes(forXPath: "//*")) ?? []).compactMap { $0 as? XMLElement }

        func nodeLocalName(_ node: XMLNode) -> String? {
            if let local = node.localName?.lowercased(), !local.isEmpty {
                return local
            }
            guard let name = node.name?.lowercased() else { return nil }
            return name.split(separator: ":").last.map(String.init)
        }

        func isDublinCore(_ node: XMLNode, localName: String) -> Bool {
            nodeLocalName(node) == localName
                && (node.uri == "http://purl.org/dc/elements/1.1/" || node.name?.lowercased() == "dc:\(localName)")
        }

        func descendantListItems(in element: XMLElement) -> [XMLElement] {
            var items: [XMLElement] = []
            for child in element.children ?? [] {
                guard let childElement = child as? XMLElement else { continue }
                if nodeLocalName(childElement) == "li" {
                    items.append(childElement)
                }
                items.append(contentsOf: descendantListItems(in: childElement))
            }
            return items
        }

        func isDefaultLanguage(_ element: XMLElement) -> Bool {
            (element.attributes ?? []).contains { attr in
                (nodeLocalName(attr) == "lang" || attr.name?.lowercased() == "xml:lang")
                    && attr.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == "x-default"
            }
        }

        let allAttributes = elements.flatMap { $0.attributes ?? [] }
        let titleElements = elements.filter { isDublinCore($0, localName: "title") }
        let titleItems = titleElements.flatMap(descendantListItems)
        let titleValue = titleItems.first(where: { isDefaultLanguage($0) && $0.stringValue?.nilIfBlank != nil })?.stringValue?.nilIfBlank
            ?? titleItems.compactMap { $0.stringValue?.nilIfBlank }.first
            ?? titleElements.compactMap { $0.stringValue?.nilIfBlank }.first
            ?? allAttributes.first(where: { isDublinCore($0, localName: "title") && $0.stringValue?.nilIfBlank != nil })?.stringValue?.nilIfBlank

        let creatorElements = elements.filter { isDublinCore($0, localName: "creator") }
        let creatorItems = creatorElements.flatMap(descendantListItems).compactMap { $0.stringValue?.nilIfBlank }
        let authors: [String]
        if !creatorItems.isEmpty {
            authors = creatorItems
        } else {
            let directCreators = creatorElements.compactMap { $0.stringValue?.nilIfBlank }
                + allAttributes.filter { isDublinCore($0, localName: "creator") }.compactMap { $0.stringValue?.nilIfBlank }
            authors = directCreators.flatMap { parseAuthors($0) }
        }

        let venue = elements.first(where: { nodeLocalName($0) == "publicationname" && $0.stringValue?.nilIfBlank != nil })?.stringValue?.nilIfBlank
            ?? allAttributes.first(where: { nodeLocalName($0) == "publicationname" && $0.stringValue?.nilIfBlank != nil })?.stringValue?.nilIfBlank

        let doiValues = elements.filter { nodeLocalName($0) == "doi" }.compactMap { $0.stringValue?.nilIfBlank }
            + allAttributes.filter { nodeLocalName($0) == "doi" }.compactMap { $0.stringValue?.nilIfBlank }
        let textNodeValues = elements
            .flatMap { $0.children ?? [] }
            .filter { $0.kind == .text }
            .compactMap { $0.stringValue?.nilIfBlank }
        let otherValues = textNodeValues + allAttributes.compactMap { $0.stringValue?.nilIfBlank }
        return XMPMetadata(title: titleValue, authors: authors, venue: venue, identifierValues: doiValues + otherValues)
    }

    // MARK: - 版面驱动（对应 Zotero recognizer 的输入信号）

    static func inferTitleFromLayout(_ document: PDFDocument) -> String? {
        document.page(at: 0).flatMap { inferTitleFromLayout($0) }
            ?? document.page(at: 1).flatMap { inferTitleFromLayout($0) }
    }

    private static func inferTitleFromLayout(_ page: PDFPage) -> String? {
        let pageBounds = page.bounds(for: .mediaBox)
        guard pageBounds.width > 0, pageBounds.height > 0,
              let pageSelection = page.selection(for: pageBounds) else {
            return nil
        }

        return inferTitleFromLayout(lines: layoutLines(in: pageSelection, page: page), pageBounds: pageBounds)
    }

    public static func inferTitleFromLayout(lines: [LayoutLine], pageBounds: CGRect) -> String? {
        let filteredRawLines = lines.filter { !isVerticalStrip($0) }
        let fontSizes = filteredRawLines.map(\.fontSize)
        let useLineHeight = fontSizes.contains(0) || (fontSizes.max() ?? 0) - (fontSizes.min() ?? 0) < 0.8
        let lines = mergeBaselineFragments(filteredRawLines.map { line in
            LayoutLine(text: line.text, rect: line.rect, fontSize: useLineHeight ? line.rect.height : line.fontSize, isBold: line.isBold)
        }).filter { line in
            line.rect.height > 0 && line.rect.width >= line.rect.height * 0.8
        }
        guard lines.count >= 2, let bodySize = bodyFontSize(of: lines), bodySize > 0 else {
            return nil
        }

        let topInset = pageBounds.height * 0.02
        let verticalLimit = pageBounds.minY + pageBounds.height * 0.35
        var candidates = lines.filter { line in
            guard line.fontSize >= bodySize * 1.12 else { return false }
            guard line.rect.maxY <= pageBounds.maxY - topInset,
                  line.rect.maxY >= verticalLimit else { return false }
            guard !PaperTitleResolver.looksLikeMetadataNoise(line.text),
                  !PaperTitleResolver.looksLikeTitleBoundary(line.text),
                  !PaperTitleResolver.looksLikeAuthorLine(line.text),
                  !looksLikeRunningHeader(line.text),
                  !PaperTitleResolver.looksLikeProseSentence(line.text) else { return false }
            return true
        }
        guard !candidates.isEmpty else {
            return nil
        }

        candidates.sort { $0.rect.minY > $1.rect.minY }

        var blocks: [[LayoutLine]] = []
        for candidate in candidates {
            if var last = blocks.last, let previous = last.last,
               last.count < 5, canMergeTitleLines(previous, candidate) {
                last.append(candidate)
                blocks[blocks.count - 1] = last
            } else {
                blocks.append([candidate])
            }
        }

        var best: (title: String, score: Double)?
        for block in blocks {
            guard let title = PaperTitleResolver.trustedCandidate(blockTitle(block)) else {
                continue
            }
            let fontRatio = Double(block[0].fontSize / bodySize)
            let topRatio = Double((pageBounds.maxY - block[0].rect.maxY) / pageBounds.height)
            var score = fontRatio * 100
            score += (1 - topRatio) * 45
            score += Double(block.count) * 6
            score += block[0].isBold ? 12 : 0
            score += min(Double(title.count), 120) * 0.12
            if title.hasSuffix("."), title.count > 80 {
                score -= 40
            }
            if let current = best, current.score >= score {
                continue
            }
            best = (title, score)
        }

        return best?.title
    }

    private static func isVerticalStrip(_ line: LayoutLine) -> Bool {
        guard line.rect.height > 0 else {
            return true
        }
        guard line.rect.height > line.rect.width * 2.2 else {
            return false
        }
        return line.text.count >= 4 || (line.fontSize > 0 && line.rect.height > line.fontSize * 2.4)
    }

    private static func canMergeTitleLines(_ previous: LayoutLine, _ next: LayoutLine) -> Bool {
        let size = max(previous.fontSize, next.fontSize)
        let verticalGap = previous.rect.minY - next.rect.maxY
        let horizontalOverlap = min(previous.rect.maxX, next.rect.maxX) - max(previous.rect.minX, next.rect.minX)
        let minWidth = min(previous.rect.width, next.rect.width)
        let aligned = abs(previous.rect.minX - next.rect.minX) <= size * 1.5
            || abs(previous.rect.midX - next.rect.midX) <= size * 2.5
            || (minWidth > 0 && horizontalOverlap >= minWidth * 0.55)
        return aligned && (-size * 0.45...size * 1.35).contains(verticalGap)
            && previous.rect.minY > next.rect.minY
            && abs(previous.fontSize - next.fontSize) <= size * 0.18
            && (cjkRatio(previous.text) >= 0.5) == (cjkRatio(next.text) >= 0.5)
    }

    public struct LayoutLine: Equatable, Sendable {
        public let text: String
        public let rect: CGRect
        public let fontSize: CGFloat
        public let isBold: Bool

        public init(text: String, rect: CGRect, fontSize: CGFloat, isBold: Bool = false) {
            self.text = text
            self.rect = rect
            self.fontSize = fontSize
            self.isBold = isBold
        }
    }

    /// 保留每个行级选区的坐标和字体信息。
    private static func layoutLines(in selection: PDFSelection, page: PDFPage) -> [LayoutLine] {
        var fragments: [LayoutLine] = []
        for lineSelection in selection.selectionsByLine() {
            guard let raw = lineSelection.string else {
                continue
            }
            let text = PaperTitleResolver.normalizedWhitespace(raw)
            guard !text.isEmpty else {
                continue
            }
            let rect = lineSelection.bounds(for: page)
            let (fontSize, isBold) = fontMetrics(of: lineSelection)
            fragments.append(LayoutLine(text: text, rect: rect, fontSize: fontSize, isBold: isBold))
        }

        return fragments
    }

    public static func mergeBaselineFragments(_ fragments: [LayoutLine]) -> [LayoutLine] {
        var groups: [[LayoutLine]] = []
        for fragment in fragments.sorted(by: { $0.rect.midY > $1.rect.midY }) {
            if let index = groups.firstIndex(where: { group in
                guard let anchor = group.first else { return false }
                let minHeight = max(1, min(anchor.rect.height, fragment.rect.height))
                let verticalOverlap = min(anchor.rect.maxY, fragment.rect.maxY) - max(anchor.rect.minY, fragment.rect.minY)
                let sameLine = abs(anchor.rect.minY - fragment.rect.minY) <= max(2.0, minHeight * 0.25)
                    || verticalOverlap >= minHeight * 0.50
                guard sameLine else { return false }
                return group.allSatisfy { isFontCompatibleForMerge($0, fragment) }
            }) {
                groups[index].append(fragment)
            } else {
                groups.append([fragment])
            }
        }

        var mergedLines: [LayoutLine] = []
        for group in groups {
            let sorted = group.sorted { lhs, rhs in
                if abs(lhs.rect.minX - rhs.rect.minX) > 0.5 {
                    return lhs.rect.minX < rhs.rect.minX
                }
                return lhs.rect.minY > rhs.rect.minY
            }
            guard let first = sorted.first else {
                continue
            }

            // 按横向间距拆分同基线上的多栏内容，避免把双栏论文左右两栏误拼成一行。
            var subgroups: [[LayoutLine]] = [[first]]
            for fragment in sorted.dropFirst() {
                if let previous = subgroups.last?.last {
                    let gap = fragment.rect.minX - previous.rect.maxX
                    let splitThreshold = max(previous.fontSize, fragment.fontSize, 10) * 2.2
                    if gap > splitThreshold {
                        subgroups.append([fragment])
                    } else {
                        subgroups[subgroups.count - 1].append(fragment)
                    }
                }
            }

            for subgroup in subgroups {
                guard let head = subgroup.first else { continue }
                var combinedText = head.text
                var previous = head
                for next in subgroup.dropFirst() {
                    let gap = next.rect.minX - previous.rect.maxX
                    let refSize = max(min(previous.fontSize, next.fontSize), 8)
                    let omitSpace = gap <= refSize * 0.14
                        || startsWithTightPunctuation(next.text)
                        || endsWithTightPrefix(previous.text, gap: gap, refSize: refSize)
                        || (isLastScalarCJK(previous.text) && isFirstScalarCJK(next.text))
                    combinedText += (omitSpace ? "" : " ") + next.text
                    previous = next
                }
                let rect = subgroup.dropFirst().reduce(head.rect) { $0.union($1.rect) }
                let fontSize = subgroup.map(\.fontSize).max() ?? head.fontSize
                mergedLines.append(LayoutLine(
                    text: combinedText,
                    rect: rect,
                    fontSize: fontSize,
                    isBold: subgroup.contains { $0.isBold }
                ))
            }
        }

        return mergedLines
    }

    private static func isFontCompatibleForMerge(_ lhs: LayoutLine, _ rhs: LayoutLine) -> Bool {
        if lhs.fontSize == 0 || rhs.fontSize == 0 {
            return lhs.fontSize == rhs.fontSize
        }
        let minSize = min(lhs.fontSize, rhs.fontSize)
        let maxSize = max(lhs.fontSize, rhs.fontSize)
        if isShortPunctuation(lhs.text) || isShortPunctuation(rhs.text) {
            return maxSize <= minSize * 1.6
        }
        return abs(lhs.fontSize - rhs.fontSize) <= 0.8 || maxSize <= minSize * 1.35
    }

    private static func isShortPunctuation(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return !trimmed.isEmpty && trimmed.count <= 2 && trimmed.rangeOfCharacter(from: .alphanumerics) == nil
    }

    private static func startsWithTightPunctuation(_ text: String) -> Bool {
        guard let first = text.unicodeScalars.first else { return false }
        return ":：,.;)]".unicodeScalars.contains(first)
    }

    private static func endsWithTightPrefix(_ text: String, gap: CGFloat, refSize: CGFloat) -> Bool {
        guard let last = text.unicodeScalars.last else { return false }
        if "([".unicodeScalars.contains(last) {
            return true
        }
        return last == "-" && gap <= refSize * 0.25
    }

    private static func isLastScalarCJK(_ text: String) -> Bool {
        guard let last = text.unicodeScalars.last else { return false }
        return PaperTitleResolver.isCJK(last)
    }

    private static func isFirstScalarCJK(_ text: String) -> Bool {
        guard let first = text.unicodeScalars.first else { return false }
        return PaperTitleResolver.isCJK(first)
    }

    private static func fontMetrics(of selection: PDFSelection) -> (CGFloat, Bool) {
        guard let attributed = selection.attributedString, attributed.length > 0 else {
            return (0, false)
        }
        var maxSize: CGFloat = 0
        var boldLength = 0
        attributed.enumerateAttribute(
            .font,
            in: NSRange(location: 0, length: attributed.length)
        ) { value, range, _ in
            if let font = value as? NSFont {
                maxSize = max(maxSize, font.pointSize)
                if font.fontDescriptor.symbolicTraits.contains(.bold) {
                    boldLength += range.length
                }
            }
        }
        return (maxSize, boldLength * 2 >= attributed.length)
    }

    /// 正文字号取字符数加权的众数，避免被少量大字号页眉带偏。
    private static func bodyFontSize(of lines: [LayoutLine]) -> CGFloat? {
        var weights: [Int: Int] = [:]
        for line in lines {
            let key = Int((line.fontSize * 10).rounded())
            weights[key, default: 0] += line.text.count
        }
        guard let key = weights.max(by: { lhs, rhs in
            lhs.value == rhs.value ? lhs.key > rhs.key : lhs.value < rhs.value
        })?.key else {
            return nil
        }
        return CGFloat(key) / 10
    }

    private static func blockTitle(_ block: [LayoutLine]) -> String {
        let lines = block.map(\.text)
        let separator = lines.allSatisfy { cjkRatio($0) >= 0.5 } ? "" : " "
        return PaperTitleResolver.normalizedTitlePunctuation(lines.joined(separator: separator))
    }

    static func cjkRatio(_ text: String) -> Double {
        let scalars = text.unicodeScalars.filter { !CharacterSet.whitespacesAndNewlines.contains($0) }
        guard !scalars.isEmpty else {
            return 0
        }
        return Double(scalars.filter(PaperTitleResolver.isCJK).count) / Double(scalars.count)
    }

    // MARK: - 纯文本兜底

    /// 仅在 PDF 没有可用字号信息（如部分扫描件、合成文档）时使用。
    static func inferTitle(from text: String) -> String? {
        let lines = text
            .components(separatedBy: .newlines)
            .map(PaperTitleResolver.normalizedWhitespace)
            .filter { !$0.isEmpty }

        let searchLines = Array(lines.prefix(48).prefix { line in
            let heading = line.lowercased()
            return heading != "abstract" && heading != "introduction"
                && !heading.hasPrefix("abstract:") && !heading.hasPrefix("摘要")
        })
        var bestCandidate: InferredTitleCandidate?

        for startIndex in searchLines.indices {
            let line = searchLines[startIndex]
            guard shouldStartTitleBlock(line) else {
                continue
            }

            var titleLines = [line]
            bestCandidate = betterCandidate(
                current: bestCandidate,
                titleLines: titleLines,
                startIndex: startIndex
            )

            for nextLine in searchLines.dropFirst(startIndex + 1).prefix(4) {
                guard shouldContinueTitleBlock(with: nextLine) else {
                    break
                }
                titleLines.append(nextLine)
                bestCandidate = betterCandidate(
                    current: bestCandidate,
                    titleLines: titleLines,
                    startIndex: startIndex
                )
            }
        }

        return bestCandidate?.title
    }

    static func trustedTitleCandidate(_ value: String) -> String? {
        PaperTitleResolver.trustedCandidate(value)
    }

    private static func shouldStartTitleBlock(_ line: String) -> Bool {
        guard trustedTitleCandidate(line) != nil else {
            return false
        }
        return !looksLikeRunningHeader(line)
    }

    private static func shouldContinueTitleBlock(with line: String) -> Bool {
        guard !looksLikeTitleBoundary(line),
              !looksLikeAuthorLine(line),
              !PaperTitleResolver.looksLikeMetadataNoise(line),
              !looksLikeRunningHeader(line) else {
            return false
        }
        return trustedTitleCandidate(line) != nil
    }

    private static func betterCandidate(
        current: InferredTitleCandidate?,
        titleLines: [String],
        startIndex: Int
    ) -> InferredTitleCandidate? {
        let joined = titleLines.joined(separator: " ")
        guard let title = trustedTitleCandidate(joined) else {
            return current
        }

        let candidate = InferredTitleCandidate(
            title: title,
            score: score(title: title, lineCount: titleLines.count, startIndex: startIndex)
        )

        guard let current else {
            return candidate
        }
        return candidate.score > current.score ? candidate : current
    }

    private static func score(title: String, lineCount: Int, startIndex: Int) -> Int {
        let words = title.split(separator: " ")
        let wordCount = words.count
        let lowercased = title.lowercased()
        var score = min(title.count, 140) / 2
        score += min(wordCount, 24) * 4
        score += max(0, 18 - startIndex)

        if lineCount > 1 {
            score += 18
        }
        if title.contains(":") {
            score += 4
        }
        if lowercased.contains(" et al") {
            score -= 40
        }
        if lowercased.contains("conference") || lowercased.contains("workshop") || lowercased.contains("proceedings") {
            score -= 22
        }
        if title == title.uppercased(), wordCount > 3 {
            score -= 16
        }
        if PaperTitleResolver.looksLikeProseSentence(title) {
            score -= 60
        }
        if startIndex > 12 {
            score -= 30
        }

        return score
    }

    private static func looksLikeRunningHeader(_ line: String) -> Bool {
        let lowercased = line.lowercased()
        let fragments = [
            "published as",
            "accepted at",
            "accepted to",
            "under review",
            "to appear",
            "conference paper",
            "workshop paper",
            "proceedings of",
            "all rights reserved"
        ]
        if fragments.contains(where: { lowercased.contains($0) }) {
            return true
        }
        if lowercased.range(of: #"^\d+\s*$"#, options: .regularExpression) != nil {
            return true
        }
        if lowercased.range(of: #"^page\s+\d+"#, options: .regularExpression) != nil {
            return true
        }
        return false
    }

    private struct InferredTitleCandidate {
        let title: String
        let score: Int
    }

    private static func looksLikeAuthorLine(_ line: String) -> Bool {
        PaperTitleResolver.looksLikeAuthorLine(line)
    }

    private static func looksLikeTitleBoundary(_ line: String) -> Bool {
        PaperTitleResolver.looksLikeTitleBoundary(line)
    }

    private static func parseAuthors(_ value: String?) -> [String] {
        guard let value = value?.nilIfBlank else {
            return []
        }
        return value
            .components(separatedBy: CharacterSet(charactersIn: ",;"))
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }

    static func extractDOI(from text: String) -> String? {
        ScholarlyIdentifier.doi(in: text)
    }

    static func extractArXivID(from text: String) -> String? {
        ScholarlyIdentifier.arXivID(in: text)
    }

    private static func extractYear(from text: String?, creationDate: Date?) -> Int? {
        if let text, !text.isEmpty {
            let pattern = #"\b(19[89]\d|20[0-3]\d)\b"#
            if let regex = try? NSRegularExpression(pattern: pattern),
               let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
               let range = Range(match.range(at: 1), in: text),
               let year = Int(text[range]) {
                return year
            }
        }
        if let creationDate {
            let year = Calendar.current.component(.year, from: creationDate)
            if (1980...2040).contains(year) {
                return year
            }
        }
        return nil
    }
}

private func textAttribute(_ key: PDFDocumentAttribute, in attributes: [AnyHashable: Any]) -> String? {
    attributes[key] as? String
}

private func keywordsAttribute(in attributes: [AnyHashable: Any]) -> [String] {
    if let keywords = attributes[PDFDocumentAttribute.keywordsAttribute] as? [String] {
        return keywords.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
    }
    if let keywordText = attributes[PDFDocumentAttribute.keywordsAttribute] as? String {
        return keywordText
            .components(separatedBy: CharacterSet(charactersIn: ",;"))
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }
    return []
}

private extension String {
    var nilIfBlank: String? {
        let trimmed = trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}
