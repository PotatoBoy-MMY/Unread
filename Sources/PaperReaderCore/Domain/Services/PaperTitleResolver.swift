//
//  PaperTitleResolver.swift
//  PaperReaderCore
//
//  作用：提供纯 Swift 论文标题候选清洗、噪声模板过滤与优先级裁决逻辑，避免首页页眉或版权行误判为标题。
//  运行：由 PDFKitPaperMetadataExtractionService 与 ImportPaperUseCase 在入库元数据提取阶段调用。
//  输入：PDF 提取标题、用户覆盖标题与源文件名主干。
//  输出：净化后的最佳候选论文标题字符串。
//  注意事项：保留合理学术符号与短中英文标题，过滤标识和出版商样板。
//

import Foundation

public enum PaperTitleResolver {
    public static func resolveTitle(
        authoritative: String?,
        extractedTitle: String?,
        overrideTitle: String?,
        fileStem: String?
    ) -> String? {
        if let auth = authoritativeCandidate(authoritative) {
            let candidates = [trustedCandidate(overrideTitle), trustedCandidate(extractedTitle)].compactMap { $0 }
            for candidate in candidates {
                if let merged = mergedTitlePreservingPrefix(candidate: candidate, base: auth) {
                    return String(merged.prefix(220))
                }
            }
            return auth
        }
        return preferredTitle(
            extractedTitle: extractedTitle,
            overrideTitle: overrideTitle,
            fileStem: fileStem
        )
    }

    public static func preferredTitle(
        extractedTitle: String?,
        overrideTitle: String?,
        fileStem: String?
    ) -> String? {
        trustedCandidate(overrideTitle) ?? trustedCandidate(extractedTitle) ?? cleanedFilenameTitle(fileStem)
    }

    public static func trustedCandidate(_ value: String?) -> String? {
        guard let value else {
            return nil
        }

        let title = normalizedTitlePunctuation(value)
        let minimumLength = title.unicodeScalars.filter(isCJK).count >= 4 ? 4 : 5
        guard title.count >= minimumLength, title.count <= 260 else {
            return nil
        }
        guard title.rangeOfCharacter(from: .letters) != nil else {
            return nil
        }
        guard !looksLikeTitleBoundary(title), !looksLikeAuthorLine(title), !looksLikeMetadataNoise(title) else {
            return nil
        }
        guard !looksLikeProseSentence(title) else {
            return nil
        }
        if title.hasPrefix("/") || title.contains("\\") {
            return nil
        }
        if title.contains("/"), !title.contains(" "),
           title.range(of: #"^[A-Z]{2,}/[A-Z]{2,}$"#, options: .regularExpression) == nil {
            return nil
        }

        guard !title.contains("_") else {
            return nil
        }

        let letters = title.unicodeScalars.filter { CharacterSet.letters.contains($0) }.count
        let digits = title.unicodeScalars.filter { CharacterSet.decimalDigits.contains($0) }.count
        guard digits < max(8, letters) else {
            return nil
        }

        return String(title.prefix(220))
    }

    public static func looksGeneratedOrNoisyTitle(_ value: String?, fileStem: String? = nil) -> Bool {
        guard let title = trustedCandidate(value) else { return true }
        guard let fileStem, let filenameTitle = cleanedFilenameTitle(fileStem) else { return false }
        return title.caseInsensitiveCompare(filenameTitle) == .orderedSame
    }

    static func authoritativeCandidate(_ value: String?) -> String? {
        guard let value, !looksLikeMetadataNoise(value) else { return nil }
        return looseCandidate(value)
    }

    private static func cleanedFilenameTitle(_ value: String?) -> String? {
        guard let value else { return nil }
        let stem = normalizedWhitespace(value)
        guard !looksLikeMetadataNoise(stem), ScholarlyIdentifier.doi(inFileStem: stem) == nil else { return nil }
        let cleaned = normalizedWhitespace(stem.replacingOccurrences(of: "_", with: " "))
        if let title = trustedCandidate(cleaned) { return title }
        guard cleaned.count < 5, cleaned.rangeOfCharacter(from: .letters) != nil,
              !looksLikeMetadataNoise(cleaned) else { return nil }
        return looseCandidate(cleaned)
    }

    /// 内嵌元数据标题净化：剥掉 Word 导出前缀与文档后缀，拒绝与文件名同名的占位值。
    public static func sanitizedDocumentTitle(_ value: String?, fileStem: String? = nil) -> String? {
        guard let value else {
            return nil
        }

        var title = normalizedTitlePunctuation(value)
        guard !title.isEmpty else {
            return nil
        }

        // 常见的 "Microsoft Word - 标题.docx"
        if let range = title.range(
            of: #"^microsoft\s+word\s*-\s*"#,
            options: [.regularExpression, .caseInsensitive]
        ) {
            title = String(title[range.upperBound...])
        }
        title = title.replacingOccurrences(
            of: #"\.(docx?|pdf|tex|pages|rtf|wps)$"#,
            with: "",
            options: [.regularExpression, .caseInsensitive]
        )
        title = normalizedTitlePunctuation(title)

        guard let title = trustedCandidate(title) else { return nil }
        if let fileStem, cleanedFilenameTitle(fileStem)?.caseInsensitiveCompare(title) == .orderedSame {
            return nil
        }
        return title
    }

    /// 判断一段文字是否更像正文句子（摘要首句、版权声明），而非标题。
    public static func looksLikeProseSentence(_ value: String) -> Bool {
        let title = normalizedWhitespace(value)
        guard !title.isEmpty else {
            return false
        }

        let wordCount = title.split(separator: " ").count
        if title.contains(". "), wordCount >= 8 {
            return true
        }
        if title.hasSuffix("."), wordCount >= 10 {
            return true
        }

        let lowercased = title.lowercased()
        let proseOpeners = [
            "we ",
            "our ",
            "this paper",
            "in this work",
            "in this paper",
            "however,",
            "these results",
            "here we",
            "although ",
            "provided proper attribution"
        ]
        if wordCount >= 10, proseOpeners.contains(where: { lowercased.hasPrefix($0) }) {
            return true
        }

        return false
    }

    public static func looseCandidate(_ value: String?) -> String? {
        guard let value else {
            return nil
        }

        let title = normalizedWhitespace(value)
        guard !title.isEmpty else {
            return nil
        }
        return String(title.prefix(220))
    }

    public static func normalizedWhitespace(_ value: String) -> String {
        value
            .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public static func normalizedTitlePunctuation(_ value: String) -> String {
        normalizedWhitespace(value)
            .replacingOccurrences(
                of: #"([\p{L}\p{N}])\s+:\s+(?=\p{L})"#,
                with: "$1: ",
                options: .regularExpression
            )
    }

    public static func titleSimilarity(_ lhs: String, _ rhs: String) -> Double {
        let left = normalizedAlphaNumerics(lhs)
        let right = normalizedAlphaNumerics(rhs)
        guard !left.isEmpty, !right.isEmpty else { return 0 }
        var previous = Array(0...right.count)
        var current = previous
        for (row, leftCharacter) in left.enumerated() {
            current[0] = row + 1
            for (column, rightCharacter) in right.enumerated() {
                let replacement = previous[column] + (leftCharacter == rightCharacter ? 0 : 1)
                current[column + 1] = min(replacement, previous[column + 1] + 1, current[column] + 1)
            }
            swap(&previous, &current)
        }
        return 1 - Double(previous[right.count]) / Double(max(left.count, right.count))
    }

    public static func preservesPrefix(candidate: String, over base: String) -> Bool {
        mergedTitlePreservingPrefix(candidate: candidate, base: base) != nil
    }

    public static func mergedTitlePreservingPrefix(candidate: String, base: String) -> String? {
        let normalizedCandidate = normalizedTitlePunctuation(candidate)
        guard let (rawPrefix, outputSeparator, rawSuffix) = splitTitlePrefix(normalizedCandidate) else {
            return nil
        }

        let prefix = normalizedWhitespace(rawPrefix)
        let suffix = normalizedWhitespace(rawSuffix)
        guard (2...45).contains(prefix.count),
              prefix.rangeOfCharacter(from: .letters) != nil,
              prefix.split(separator: " ").count <= 5,
              !looksLikeMetadataNoise(prefix),
              !looksLikeTitleBoundary(prefix),
              !genericSectionPrefixes.contains(prefix.lowercased()) else {
            return nil
        }
        guard suffix.count >= 12 else {
            return nil
        }

        let prefixAlphaNum = normalizedAlphaNumericString(prefix)
        let suffixAlphaNum = normalizedAlphaNumericString(suffix)
        let baseAlphaNum = normalizedAlphaNumericString(base)
        guard !prefixAlphaNum.isEmpty, !suffixAlphaNum.isEmpty, !baseAlphaNum.isEmpty else {
            return nil
        }
        guard !baseAlphaNum.hasPrefix(prefixAlphaNum) else {
            return nil
        }

        let similarity = titleSimilarity(suffix, base)
        guard similarity >= 0.90 else {
            return nil
        }
        if suffixAlphaNum == baseAlphaNum {
            return normalizedCandidate
        }
        return "\(prefix)\(outputSeparator)\(normalizedTitlePunctuation(base))"
    }

    private static let genericSectionPrefixes: Set<String> = [
        "article",
        "research",
        "research article",
        "letter",
        "review",
        "brief communication",
        "technical report",
        "paper",
        "preprint",
        "chapter",
        "section",
        "figure",
        "table",
        "perspective",
        "comment",
        "editorial",
        "correspondence",
        "communication"
    ]

    private static func splitTitlePrefix(_ title: String) -> (prefix: String, outputSeparator: String, suffix: String)? {
        let colonRanges = [title.range(of: ":"), title.range(of: "：")].compactMap { $0 }
        if let firstColon = colonRanges.min(by: { $0.lowerBound < $1.lowerBound }) {
            let prefix = String(title[..<firstColon.lowerBound])
            let suffix = String(title[firstColon.upperBound...])
            return (prefix, ": ", suffix)
        }

        let dashSeparators = [" — ", " – ", " - "]
        let dashMatches = dashSeparators.compactMap { sep -> (range: Range<String.Index>, sep: String)? in
            guard let range = title.range(of: sep) else { return nil }
            return (range, sep)
        }
        if let firstDash = dashMatches.min(by: { $0.range.lowerBound < $1.range.lowerBound }) {
            let prefix = String(title[..<firstDash.range.lowerBound])
            let suffix = String(title[firstDash.range.upperBound...])
            return (prefix, firstDash.sep, suffix)
        }

        return nil
    }

    private static func normalizedAlphaNumerics(_ title: String) -> [Unicode.Scalar] {
        let folded = title.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
        return Array(folded.unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) }.prefix(260))
    }

    private static func normalizedAlphaNumericString(_ title: String) -> String {
        String(String.UnicodeScalarView(normalizedAlphaNumerics(title)))
    }

    public static func looksLikeTitleBoundary(_ line: String) -> Bool {
        let lowercased = line.lowercased()
        let prefixes = [
            "abstract",
            "keywords",
            "key words",
            "introduction",
            "references",
            "doi:",
            "arxiv:",
            "preprint",
            "proceedings",
            "published as",
            "accepted as",
            "accepted to",
            "copyright",
            "journal of",
            "conference on",
            "transactions on",
            "摘要",
            "关键词",
            "参考文献"
        ]
        return prefixes.contains { lowercased.hasPrefix($0) }
    }

    public static func looksLikeAuthorLine(_ line: String) -> Bool {
        let lowercased = line.lowercased()
        if lowercased.contains("@") {
            return true
        }

        let affiliationWords = [
            "university",
            "institute",
            "department",
            "school of",
            "college",
            "laboratory",
            " lab",
            "centre",
            "center",
            "academy",
            "faculty of",
            "research lab"
        ]
        if affiliationWords.contains(where: { lowercased.contains($0) }) {
            return true
        }

        let separatorCount = line.filter { ",;".contains($0) }.count
        if separatorCount >= 1 && looksLikePersonalNameList(line) {
            return true
        }
        return separatorCount >= 2 && line.count < 180
    }

    public static func looksLikeMetadataNoise(_ line: String) -> Bool {
        let title = normalizedWhitespace(line)
        let lowercased = title.lowercased()
        guard !lowercased.isEmpty else {
            return true
        }

        let exactNoise = [
            "untitled",
            "document",
            "draft",
            "manuscript",
            "paper",
            "download",
            "full text",
            "full-text pdf",
            "view pdf",
            "pdf",
            "pdf viewer",
            "pdf.js viewer",
            "untitled paper",
            "unnamed paper",
            "untitled.pdf",
            "未命名",
            "未命名论文",
            "无标题",
            "下载",
            "论文",
            "nature",
            "science",
            "cell",
            "pre-proof",
            "journal pre-proof",
            "article in press"
        ]
        if exactNoise.contains(lowercased) {
            return true
        }

        let noisyFragments = [
            "microsoft word",
            "untitled document",
            "google chrome",
            "safari",
            "chrome-extension",
            "arxiv.org",
            "openreview.net",
            "researchgate",
            "sciencedirect",
            "springerlink",
            "wiley online library",
            "acm digital library",
            "ieee xplore",
            "pdf download",
            "accelerated article preview",
            "accepted manuscript",
            "version of record",
            "author manuscript",
            "provided proper attribution",
            "all rights reserved",
            "contents lists available",
            "journal homepage",
            "this article is licensed",
            "creative commons",
            "downloaded from"
        ]
        if noisyFragments.contains(where: { lowercased.contains($0) }) {
            return true
        }

        if ScholarlyIdentifier.arXivID(in: title) != nil || ScholarlyIdentifier.doi(in: title) != nil {
            return true
        }
        let noisePatterns = [
            #"\b(?:https?|ftp)://|\bwww\.|\b[a-z\d-]+\.(?:org|com|net|edu|io)(?:[/_?#]|\s|$)"#,
            #"\.(?:pdf|docx?|tex|pages|rtf|wps)(?:[?#].*)?$"#,
            #"^doi\s*:|^\d{4}\.\d{4,5}(?:v\d+)?(?:\b|_)|^\[[a-z-]+\.[a-z-]+\]"#,
            #"^(?:pii\b|[sb][(\s-]*\d{4}[-\d()x ]{6,}|[sb]\d{15}[\dx])"#
        ]
        return noisePatterns.contains { lowercased.range(of: $0, options: .regularExpression) != nil }
    }

    static func isCJK(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.value {
        case 0x3040...0x30FF, 0x3400...0x4DBF, 0x4E00...0x9FFF, 0xAC00...0xD7AF,
             0xF900...0xFAFF, 0x20000...0x323AF:
            return true
        default:
            return false
        }
    }

    private static func looksLikePersonalNameList(_ line: String) -> Bool {
        let parts = line
            .components(separatedBy: CharacterSet(charactersIn: ",;"))
            .flatMap { segment in
                segment.components(separatedBy: " and ")
            }
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        guard parts.count >= 2, line.count < 180 else {
            return false
        }

        return parts.allSatisfy { part in
            let words = part.split(separator: " ")
            guard (1...5).contains(words.count) else {
                return false
            }
            return words.allSatisfy { word in
                let letters = word.unicodeScalars.filter { CharacterSet.letters.contains($0) }
                guard let first = letters.first else {
                    return true
                }
                return CharacterSet.uppercaseLetters.contains(first)
            }
        }
    }
}
