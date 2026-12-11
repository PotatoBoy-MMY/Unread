//
//  PaperSectionParser.swift
//  PaperReaderCore
//
//  作用：从论文分块文本中识别中英文章节标题（Chapter / Section / 数字标题 / 中文第X章），并为分块标注所属章节与标题层级路径。
//  运行：由 EnsurePaperTextIndexUseCase 在索引构建阶段调用，也由 RetrievePaperTextChunksUseCase 用于解析查询中的目标章节编号。
//  输入：按顺序排列的 PaperTextChunk 列表或用户检索查询字符串。
//  输出：包含提取章节列表与章节富化分块的 PaperSectionParseResult，或规范化的章节编号字符串。
//  注意事项：对中文长正文句（超过 60 字符、以句末标点结尾或无章节分隔符）不误判为章节标题。
//

import Foundation

public struct PaperSectionParseResult: Sendable {
    public let sections: [PaperTextSection]
    public let chunks: [PaperTextChunk]
}

public struct PaperSectionParser: Sendable {
    public init() {}

    public func assignSections(chunks inputChunks: [PaperTextChunk], now: Date = Date()) -> PaperSectionParseResult {
        let chunks = inputChunks.sorted { $0.chunkIndex < $1.chunkIndex }
        guard !chunks.isEmpty else {
            return PaperSectionParseResult(sections: [], chunks: inputChunks)
        }

        let headings = chunks.compactMap { chunk -> DetectedHeading? in
            detectHeading(in: chunk)
        }
        guard !headings.isEmpty else {
            return PaperSectionParseResult(sections: [], chunks: inputChunks)
        }

        let sections = headings.enumerated().map { offset, heading in
            let nextBoundary = nextBoundary(after: offset, headings: headings, lastChunkIndex: chunks.last?.chunkIndex ?? heading.chunkIndex)
            let coveredChunks = chunks.filter { $0.chunkIndex >= heading.chunkIndex && $0.chunkIndex <= nextBoundary }
            let firstChunk = coveredChunks.first ?? heading.chunk
            let lastChunk = coveredChunks.last ?? heading.chunk
            return PaperTextSection(
                id: UUID().uuidString,
                paperID: heading.chunk.paperID,
                attachmentID: heading.chunk.attachmentID,
                sourceKind: heading.chunk.sourceKind,
                sectionKey: heading.key,
                title: heading.title,
                level: heading.level,
                pageStart: firstChunk.pageStart,
                pageEnd: lastChunk.pageEnd,
                documentCharStart: firstChunk.documentCharStart,
                documentCharEnd: lastChunk.documentCharEnd,
                chunkStartIndex: firstChunk.chunkIndex,
                chunkEndIndex: lastChunk.chunkIndex,
                createdAt: now,
                updatedAt: now
            )
        }

        var activeStack: [PaperTextSection] = []
        let sectionsByStart = Dictionary(grouping: sections, by: \.chunkStartIndex)
        let enrichedChunks = chunks.map { chunk in
            if let started = sectionsByStart[chunk.chunkIndex]?.sorted(by: { $0.level < $1.level }) {
                for section in started {
                    activeStack.removeAll { $0.level >= section.level }
                    activeStack.append(section)
                }
            }
            activeStack.removeAll { $0.chunkEndIndex < chunk.chunkIndex }
            let currentSection = activeStack.last
            let headingPath = activeStack.map { section in
                "\(section.sectionKey) \(section.title)".trimmingCharacters(in: .whitespacesAndNewlines)
            }
            return chunk.withSection(currentSection, headingPath: headingPath)
        }

        let enrichedByID = Dictionary(uniqueKeysWithValues: enrichedChunks.map { ($0.id, $0) })
        return PaperSectionParseResult(
            sections: sections,
            chunks: inputChunks.map { enrichedByID[$0.id] ?? $0 }
        )
    }

    public static func requestedSectionKey(from query: String) -> String? {
        let normalized = query
            .folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
            .lowercased()
        if let key = firstMatch(in: normalized, pattern: #"第\s*([0-9一二三四五六七八九十百]+)\s*[章节]"#) {
            return normalizeSectionNumber(key)
        }
        if let key = firstMatch(in: normalized, pattern: #"(?:chapter|section)\s+([0-9]+(?:\.[0-9]+)*|one|two|three|four|five|six|seven|eight|nine|ten)"#) {
            return normalizeSectionNumber(key)
        }
        if let key = firstMatch(in: normalized, pattern: #"(^|\s)([0-9]+(?:\.[0-9]+)*)\s*(?:章|节|section|chapter)"#, captureGroup: 2) {
            return normalizeSectionNumber(key)
        }
        return nil
    }

    private func nextBoundary(after offset: Int, headings: [DetectedHeading], lastChunkIndex: Int) -> Int {
        let current = headings[offset]
        for next in headings.dropFirst(offset + 1) where next.level <= current.level {
            return max(current.chunkIndex, next.chunkIndex - 1)
        }
        return lastChunkIndex
    }

    private func detectHeading(in chunk: PaperTextChunk) -> DetectedHeading? {
        let lines = chunk.text
            .components(separatedBy: .newlines)
            .prefix(24)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }

        for line in lines {
            if let heading = heading(from: line, chunk: chunk) {
                return heading
            }
        }
        return nil
    }

    private func heading(from line: String, chunk: PaperTextChunk) -> DetectedHeading? {
        guard line.count >= 2, line.count <= 160 else {
            return nil
        }
        let collapsed = line.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
        if let heading = prefixedHeading(from: collapsed, chunk: chunk) {
            return heading
        }
        if let heading = chineseHeading(from: collapsed, chunk: chunk) {
            return heading
        }
        return numericHeading(from: collapsed, chunk: chunk)
    }

    private func prefixedHeading(from line: String, chunk: PaperTextChunk) -> DetectedHeading? {
        let lower = line.lowercased()
        for prefix in ["chapter ", "section "] where lower.hasPrefix(prefix) {
            let rest = String(line.dropFirst(prefix.count)).trimmingCharacters(in: .whitespacesAndNewlines)
            guard let token = rest.split(separator: " ", maxSplits: 1).first else {
                continue
            }
            let rawKey = String(token).trimmingCharacters(in: CharacterSet(charactersIn: ":.- "))
            guard let key = Self.normalizeSectionNumber(rawKey) else {
                continue
            }
            let titleStart = rest.index(rest.startIndex, offsetBy: token.count)
            let title = rest[titleStart...]
                .trimmingCharacters(in: CharacterSet(charactersIn: " :.-"))
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard title.isEmpty || startsLikeHeadingTitle(title) else {
                continue
            }
            return DetectedHeading(
                key: key,
                title: title.isEmpty ? "\(prefix.capitalized.trimmingCharacters(in: .whitespaces)) \(key)" : title,
                level: max(1, key.split(separator: ".").count),
                chunkIndex: chunk.chunkIndex,
                chunk: chunk
            )
        }
        return nil
    }

    private func chineseHeading(from line: String, chunk: PaperTextChunk) -> DetectedHeading? {
        guard line.count <= 60 else {
            return nil
        }
        let sentenceEndingPunctuation = Set("。.！!？?；;")
        if let last = line.last, sentenceEndingPunctuation.contains(last) {
            return nil
        }
        let pattern = #"^第\s*([0-9一二三四五六七八九十百]+)\s*([章节])(?:$|[\s:：、.\-—]+(.+))$"#
        guard let match = Self.firstMatch(in: line, pattern: pattern, captureGroup: 1),
              let key = Self.normalizeSectionNumber(match) else {
            return nil
        }
        let title = Self.firstMatch(in: line, pattern: pattern, captureGroup: 3) ?? ""
        return DetectedHeading(
            key: key,
            title: title.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty ?? "第 \(key) 章",
            level: 1,
            chunkIndex: chunk.chunkIndex,
            chunk: chunk
        )
    }

    private func numericHeading(from line: String, chunk: PaperTextChunk) -> DetectedHeading? {
        guard let key = Self.firstMatch(in: line, pattern: #"^([0-9]+(?:\.[0-9]+)*)[.)]?\s+(.+)$"#, captureGroup: 1),
              let title = Self.firstMatch(in: line, pattern: #"^[0-9]+(?:\.[0-9]+)*[.)]?\s+(.+)$"#, captureGroup: 1)?.trimmingCharacters(in: .whitespacesAndNewlines),
              startsLikeHeadingTitle(title),
              let normalizedKey = Self.normalizeSectionNumber(key) else {
            return nil
        }
        return DetectedHeading(
            key: normalizedKey,
            title: title,
            level: max(1, normalizedKey.split(separator: ".").count),
            chunkIndex: chunk.chunkIndex,
            chunk: chunk
        )
    }

    private func startsLikeHeadingTitle(_ title: String) -> Bool {
        guard let first = title.unicodeScalars.first else {
            return false
        }
        if CharacterSet.uppercaseLetters.contains(first) || CharacterSet.decimalDigits.contains(first) {
            return true
        }
        switch first.value {
        case 0x3400...0x4DBF, 0x4E00...0x9FFF, 0xF900...0xFAFF:
            return true
        default:
            return false
        }
    }

    private static func firstMatch(in text: String, pattern: String, captureGroup: Int = 1) -> String? {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else {
            return nil
        }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        guard let match = regex.firstMatch(in: text, options: [], range: range),
              match.numberOfRanges > captureGroup,
              let captureRange = Range(match.range(at: captureGroup), in: text) else {
            return nil
        }
        return String(text[captureRange]).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func normalizeSectionNumber(_ raw: String) -> String? {
        let cleaned = raw.trimmingCharacters(in: CharacterSet(charactersIn: " .:-"))
        guard !cleaned.isEmpty else {
            return nil
        }
        let english: [String: String] = [
            "one": "1", "two": "2", "three": "3", "four": "4", "five": "5",
            "six": "6", "seven": "7", "eight": "8", "nine": "9", "ten": "10"
        ]
        if let number = english[cleaned.lowercased()] {
            return number
        }
        if cleaned.range(of: #"^[0-9]+(?:\.[0-9]+)*$"#, options: .regularExpression) != nil {
            return cleaned
        }
        return chineseNumber(cleaned).map(String.init)
    }

    private static func chineseNumber(_ text: String) -> Int? {
        if let direct = Int(text) {
            return direct
        }
        let values: [Character: Int] = [
            "零": 0, "一": 1, "二": 2, "两": 2, "三": 3, "四": 4,
            "五": 5, "六": 6, "七": 7, "八": 8, "九": 9
        ]
        if text == "十" {
            return 10
        }
        if text.contains("十") {
            let parts = text.split(separator: "十", omittingEmptySubsequences: false)
            let tens = parts.first.flatMap { $0.isEmpty ? 1 : values[$0.first ?? "零"] } ?? 1
            let ones = parts.count > 1 ? (parts[1].isEmpty ? 0 : (values[parts[1].first ?? "零"] ?? 0)) : 0
            return tens * 10 + ones
        }
        guard text.count == 1, let value = values[text.first ?? "零"] else {
            return nil
        }
        return value
    }
}

private struct DetectedHeading {
    let key: String
    let title: String
    let level: Int
    let chunkIndex: Int
    let chunk: PaperTextChunk
}

private extension String {
    var nilIfEmpty: String? {
        isEmpty ? nil : self
    }
}
