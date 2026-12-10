//
//  ScholarlyIdentifier.swift
//  PaperReaderCore
//
//  作用：规范化 DOI 与 arXiv 编号，按标识可信度生成题录查询。
//  运行：由 PDF 提取、浏览器抓取与题录补全共同调用。
//  输入：标识字符串、来源文件名或论文元数据。
//  输出：规范化标识或去重后的查询序列。
//  注意事项：PDF 正文必须有显式 arXiv 标记，避免把普通小数识别为编号。
//

import Foundation

enum ScholarlyIdentifier {
    private static let modernArXiv = #"(?:0[7-9]|[12][0-9]|3[0-9])(?:0[1-9]|1[0-2])\.[0-9]{4,5}"#
    private static let legacyArXiv = #"[a-z][a-z0-9-]*(?:\.[a-z]{2})?[/_](?:9[1-9]|0[0-7])(?:0[1-9]|1[0-2])[0-9]{3}"#
    private static let arXivID = "(?:\(modernArXiv)|\(legacyArXiv))(?:v[0-9]+)?"
    private static let arXivPrefix = #"(?<![\p{L}\p{N}.])(?:arxiv\s*:\s*|arxiv\.org[/_](?:abs|pdf|html)[/_]|10\.48550/arxiv\.)"#
    private static let prefixedArXiv = try! NSRegularExpression(
        pattern: arXivPrefix + "(" + arXivID + #")(?![\p{L}\p{N}]|\.[0-9])"#,
        options: .caseInsensitive
    )
    private static let bareArXiv = try! NSRegularExpression(
        pattern: "^(" + arXivID + #")(?:\.pdf)?$"#, options: .caseInsensitive
    )
    private static let spacedArXiv = try! NSRegularExpression(
        pattern: #"(?<!\w)a\s*r\s*x\s*i\s*v\s*:\s*((?:[0-9]\s*){4}\.\s*(?:[0-9]\s*){3,4}[0-9](?:\s*v\s*[0-9](?:\s*[0-9])*)?)(?![\p{L}\p{N}]|\s*\.[0-9])"#,
        options: .caseInsensitive
    )
    private static let doiPattern = try! NSRegularExpression(
        pattern: #"(?<![\p{L}\p{N}.])10\.[0-9]{4,9}/[-._;()/:A-Z0-9]+"#, options: .caseInsensitive
    )

    static func arXivID(in input: String, allowBare: Bool = true) -> String? {
        let value = (input.removingPercentEncoding ?? input).trimmingCharacters(in: .whitespacesAndNewlines)
        if let id = firstMatch(of: prefixedArXiv, in: value, group: 1) {
            return id.lowercased().replacingOccurrences(of: "_", with: "/")
        }
        if let spaced = firstMatch(of: spacedArXiv, in: value, group: 1) {
            let compact = spaced.filter { !$0.isWhitespace }
            if compact != spaced, let id = firstMatch(of: bareArXiv, in: compact, group: 1) {
                return id.lowercased()
            }
        }
        guard allowBare, let id = firstMatch(of: bareArXiv, in: value, group: 1) else {
            return nil
        }
        return id.lowercased().replacingOccurrences(of: "_", with: "/")
    }

    static func doi(in input: String) -> String? {
        let value = input.removingPercentEncoding ?? input
        guard var doi = firstMatch(of: doiPattern, in: value) else { return nil }
        let trailingPunctuation = CharacterSet(charactersIn: ".,;:")
        doi = doi.trimmingCharacters(in: trailingPunctuation)
        while doi.hasSuffix(")"), doi.filter({ $0 == ")" }).count > doi.filter({ $0 == "(" }).count {
            doi.removeLast()
            doi = doi.trimmingCharacters(in: trailingPunctuation)
        }
        guard let separator = doi.firstIndex(of: "/"), doi.index(after: separator) < doi.endIndex else { return nil }
        return doi
    }

    static func doi(inFileStem stem: String) -> String? {
        let restored = stem.replacingOccurrences(
            of: #"^(10\.[0-9]{4,9})_"#, with: "$1/", options: .regularExpression
        )
        return doi(in: restored)
    }

    static func metadata(fromFileStem stem: String) -> PaperMetadata {
        PaperMetadata(doi: doi(inFileStem: stem), tags: arXivID(in: stem).map { ["arXiv:\($0)"] } ?? [])
    }

    static func lookupQueries(metadata: [PaperMetadata], titles: [String?]) -> [String] {
        let dois = metadata.compactMap { $0.doi.flatMap { doi(in: $0) } }
        let arXivIDs = (metadata.flatMap(\.tags) + dois).compactMap { arXivID(in: $0, allowBare: false) }
        var seen: Set<String> = []
        let queries = dois + arXivIDs.map { "arXiv:\($0)" } + titles.compactMap(PaperTitleResolver.trustedCandidate)
        return queries.filter { seen.insert($0.lowercased()).inserted }
    }

    private static func firstMatch(of regex: NSRegularExpression, in value: String, group: Int = 0) -> String? {
        let range = NSRange(value.startIndex..., in: value)
        guard let match = regex.firstMatch(in: value, range: range),
              let captured = Range(match.range(at: group), in: value) else { return nil }
        return String(value[captured])
    }
}
