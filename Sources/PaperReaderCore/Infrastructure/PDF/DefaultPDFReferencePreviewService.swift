//
//  DefaultPDFReferencePreviewService.swift
//  PaperReaderCore
//
//  作用：基于本地 PaperTextIndexRepository 解析文内 [N] 文献编号与 Figure/Table 图表引用的预览服务实现。
//  运行：在阅读器中响应文内交叉引用预览触发，查询本地分段与章节索引后返回原文摘录与目标页码。
//  输入：选区/点击文本、paperID、attachmentID。
//  输出：匹配到的 PDFReferencePreview；未识别出引用模式或未找到对应段落时返回 nil。
//  注意事项：完全离线执行，优先在 References 章节定位文献编号，并在全篇 chunk 中检索图表题注行。
//

import Foundation

public struct DefaultPDFReferencePreviewService: PDFReferencePreviewService {
    private let textIndexRepository: PaperTextIndexRepository

    public init(textIndexRepository: PaperTextIndexRepository) {
        self.textIndexRepository = textIndexRepository
    }

    public func resolvePreview(for text: String, paperID: String, attachmentID: String) async -> PDFReferencePreview? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.count <= 240 else {
            return nil
        }

        let chunks = (try? await textIndexRepository.chunks(paperID: paperID, attachmentID: attachmentID)) ?? []
        let sections = (try? await textIndexRepository.sections(paperID: paperID, attachmentID: attachmentID)) ?? []
        guard !chunks.isEmpty else {
            return nil
        }

        if let figureMatch = matchFigureOrTable(in: trimmed, chunks: chunks) {
            return figureMatch
        }
        if let citationMatch = matchNumericCitation(in: trimmed, chunks: chunks, sections: sections) {
            return citationMatch
        }
        if let sectionMatch = matchSectionReference(in: trimmed, chunks: chunks, sections: sections) {
            return sectionMatch
        }
        return nil
    }

    private func matchFigureOrTable(in text: String, chunks: [PaperTextChunk]) -> PDFReferencePreview? {
        let patterns: [(regex: String, kind: PDFReferenceKind, captionPrefixes: [String])] = [
            (#"(?i)\b(?:Figure|Fig\.?)\s*(\d+[A-Za-z]?)\b"#, .figure, ["Figure ", "Fig. ", "Fig "]),
            (#"(?i)\bTable\s*(\d+[A-Za-z]?)\b"#, .table, ["Table "]),
            (#"图\s*(\d+[A-Za-z]?)"#, .figure, ["图"]),
            (#"表\s*(\d+[A-Za-z]?)"#, .table, ["表"])
        ]

        for entry in patterns {
            guard let number = firstCapture(pattern: entry.regex, in: text) else {
                continue
            }
            for chunk in chunks {
                let lines = chunk.text.components(separatedBy: .newlines)
                for (lineIndex, line) in lines.enumerated() {
                    let clean = line.trimmingCharacters(in: .whitespaces)
                    for prefix in entry.captionPrefixes {
                        let expected1 = "\(prefix)\(number)"
                        if clean.range(of: expected1 + ":", options: .caseInsensitive) != nil
                            || clean.range(of: expected1 + ".", options: .caseInsensitive) != nil
                            || clean.range(of: "^\(NSRegularExpression.escapedPattern(for: prefix))\\s*\(NSRegularExpression.escapedPattern(for: number))(?:\\b|：|:|\\.|\\s)", options: [.regularExpression, .caseInsensitive]) != nil {
                            let endIdx = min(lines.count, lineIndex + 4)
                            let snippet = lines[lineIndex..<endIdx].joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines)
                            return PDFReferencePreview(
                                label: "\(prefix.trimmingCharacters(in: .whitespaces)) \(number)",
                                kind: entry.kind,
                                snippet: String(snippet.prefix(480)),
                                targetPageIndex: chunk.pageStart
                            )
                        }
                    }
                }
            }
        }
        return nil
    }

    private func matchNumericCitation(
        in text: String,
        chunks: [PaperTextChunk],
        sections: [PaperTextSection]
    ) -> PDFReferencePreview? {
        guard let citationNum = firstCapture(pattern: #"\[(\d{1,3})(?:\s*[,\-–]\s*\d{1,3})*\]"#, in: text) else {
            return nil
        }
        let refSectionChunkRange: ClosedRange<Int>? = sections
            .first(where: { section in
                let lower = section.title.lowercased()
                return lower.contains("reference") || lower.contains("bibliography") || lower.contains("参考文献")
            })
            .map { $0.pageStart...$0.pageEnd }

        let candidateChunks = chunks.filter { chunk in
            if let refSectionChunkRange {
                return chunk.pageStart >= refSectionChunkRange.lowerBound
            }
            let lower = chunk.text.lowercased()
            return (chunk.sectionTitle?.lowercased().contains("reference") == true)
                || lower.contains("[\(citationNum)]")
                || lower.contains("\n\(citationNum).")
        }

        let escaped = NSRegularExpression.escapedPattern(for: citationNum)
        let entryPattern = #"(?:^|\n)\s*(?:\[\#(escaped)\]|\#(escaped)\.)\s+([^\n]+(?:\n(?![\[\d]).+){0,2})"#
            .replacingOccurrences(of: "#(escaped)", with: escaped)

        for chunk in candidateChunks {
            if let excerpt = firstMatch(pattern: entryPattern, in: chunk.text) {
                let normalized = excerpt
                    .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                return PDFReferencePreview(
                    label: "[\(citationNum)]",
                    kind: .citation,
                    snippet: String(normalized.prefix(520)),
                    targetPageIndex: chunk.pageStart
                )
            }
        }
        return nil
    }

    private func matchSectionReference(
        in text: String,
        chunks: [PaperTextChunk],
        sections: [PaperTextSection]
    ) -> PDFReferencePreview? {
        guard let secNum = firstCapture(pattern: #"(?i)\b(?:Section|Sec\.?)\s*(\d+(?:\.\d+)*)\b"#, in: text) else {
            return nil
        }
        if let section = sections.first(where: {
            $0.title.range(of: "^\(NSRegularExpression.escapedPattern(for: secNum))(?:\\b|\\.|\\s)", options: .regularExpression) != nil
        }) {
            let chunkText = chunks.first(where: { $0.pageStart == section.pageStart })?.text ?? section.title
            return PDFReferencePreview(
                label: "Section \(secNum)",
                kind: .section,
                snippet: String(chunkText.prefix(400)),
                targetPageIndex: section.pageStart
            )
        }
        return nil
    }

    private func firstCapture(pattern: String, in text: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: pattern) else {
            return nil
        }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        guard let match = regex.firstMatch(in: text, range: range),
              match.numberOfRanges >= 2,
              let captureRange = Range(match.range(at: 1), in: text) else {
            return nil
        }
        return String(text[captureRange])
    }

    private func firstMatch(pattern: String, in text: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.anchorsMatchLines]) else {
            return nil
        }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        guard let match = regex.firstMatch(in: text, range: range),
              let matchRange = Range(match.range, in: text) else {
            return nil
        }
        return String(text[matchRange])
    }
}
