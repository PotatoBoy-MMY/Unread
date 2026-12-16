//
//  CitationFormatter.swift
//  PaperReaderCore
//
//  作用：提供离线纯 Swift 学术引用格式化工具（支持 BibTeX、APA 第7版、GB/T 7714-2015）。
//  运行：由论文库右键复制引用、题录详情面板与文献库 BibTeX 导出用例调用。
//  输入：Paper 实体与目标 CitationFormat。
//  输出：规范化的引用文本或批量 BibTeX 文件内容。
//  注意事项：自动转义 BibTeX 花括号与特殊字符，并生成可读引用键（如 Vaswani2017Attention）。
//

import Foundation

public enum CitationFormat: String, CaseIterable, Sendable {
    case bibtex
    case apa
    case gbt7714

    public var displayName: String {
        switch self {
        case .bibtex: return "BibTeX"
        case .apa: return "APA"
        case .gbt7714: return "GB/T 7714"
        }
    }
}

public enum CitationFormatter {
    public static func format(_ paper: Paper, format: CitationFormat) -> String {
        switch format {
        case .bibtex:
            return formatBibTeX(paper)
        case .apa:
            return formatAPA(paper)
        case .gbt7714:
            return formatGBT7714(paper)
        }
    }

    public static func formatBibTeXLibrary(_ papers: [Paper]) -> String {
        zip(papers, citeKeys(for: papers)).map { formatBibTeX($0, key: $1) }.joined(separator: "\n\n")
    }

    /// BibTeX 与 Markdown 共用同一批次的键，重复键按论文 ID 稳定消歧。
    public static func citeKeys(for papers: [Paper]) -> [String] {
        var keys = papers.map(citeKey(for:))
        let groups = Dictionary(grouping: keys.indices, by: { keys[$0].lowercased() })
        for group in groups.values where group.count > 1 {
            for (offset, index) in group.sorted(by: { papers[$0].id < papers[$1].id }).enumerated() {
                keys[index] += "_\(offset + 1)"
            }
        }
        return keys
    }

    public static func citeKey(for paper: Paper) -> String {
        let firstAuthor = paper.authors.first?
            .components(separatedBy: .whitespacesAndNewlines)
            .last ?? "paper"
        let year = paper.year.map(String.init) ?? "nd"
        let firstWord = paper.title
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .first(where: { $0.count >= 3 }) ?? "work"
        let raw = "\(firstAuthor)\(year)\(firstWord)"
        let ascii = raw.filter { $0.isASCII && ($0.isLetter || $0.isNumber) }
        return ascii.isEmpty ? "paper_\(paper.id.prefix(8))" : ascii
    }

    private static func formatBibTeX(_ paper: Paper, key override: String? = nil) -> String {
        let key = override ?? citeKey(for: paper)
        let entryType: String
        if let venue = paper.venue?.lowercased() {
            if venue.contains("conference") || venue.contains("proceedings") || venue.contains("icml")
                || venue.contains("neurips") || venue.contains("iclr") || venue.contains("cvpr")
                || venue.contains("acl") || venue.contains("emnlp") || venue.contains("aaai") {
                entryType = "inproceedings"
            } else if venue.contains("arxiv") {
                entryType = "misc"
            } else {
                entryType = "article"
            }
        } else {
            entryType = "article"
        }

        var fields: [String] = []
        fields.append("  title = {\(escapeBibTeX(paper.title))}")
        if !paper.authors.isEmpty {
            fields.append("  author = {\(escapeBibTeX(paper.authors.joined(separator: " and ")))}")
        }
        if let year = paper.year {
            fields.append("  year = {\(year)}")
        }
        if let venue = paper.venue?.trimmingCharacters(in: .whitespacesAndNewlines), !venue.isEmpty {
            let fieldName = entryType == "inproceedings" ? "booktitle" : (entryType == "misc" ? "howpublished" : "journal")
            fields.append("  \(fieldName) = {\(escapeBibTeX(venue))}")
        }
        if let doi = paper.doi?.trimmingCharacters(in: .whitespacesAndNewlines), !doi.isEmpty {
            fields.append("  doi = {\(escapeBibTeX(doi))}")
        }
        if let abstract = paper.abstract?.trimmingCharacters(in: .whitespacesAndNewlines), !abstract.isEmpty {
            fields.append("  abstract = {\(escapeBibTeX(abstract))}")
        }
        return "@\(entryType){\(key),\n\(fields.joined(separator: ",\n"))\n}"
    }

    private static func formatAPA(_ paper: Paper) -> String {
        let authorsPart: String
        if paper.authors.isEmpty {
            authorsPart = ""
        } else if paper.authors.count == 1 {
            authorsPart = paper.authors[0]
        } else if paper.authors.count <= 20 {
            let head = paper.authors.dropLast().joined(separator: ", ")
            authorsPart = "\(head), & \(paper.authors.last!)"
        } else {
            let head = paper.authors.prefix(19).joined(separator: ", ")
            authorsPart = "\(head), ... \(paper.authors.last!)"
        }

        let yearPart = paper.year.map { "(\($0))." } ?? "(n.d.)."
        var parts: [String] = []
        if !authorsPart.isEmpty { parts.append("\(authorsPart).") }
        parts.append(yearPart)
        parts.append("\(paper.title).")
        if let venue = paper.venue?.trimmingCharacters(in: .whitespacesAndNewlines), !venue.isEmpty {
            parts.append("\(venue).")
        }
        if let doi = paper.doi?.trimmingCharacters(in: .whitespacesAndNewlines), !doi.isEmpty {
            parts.append("https://doi.org/\(doi)")
        }
        return parts.joined(separator: " ")
    }

    private static func formatGBT7714(_ paper: Paper) -> String {
        let authorsPart: String
        if paper.authors.isEmpty {
            authorsPart = "[Anon]"
        } else if paper.authors.count <= 3 {
            authorsPart = paper.authors.joined(separator: ", ")
        } else {
            authorsPart = paper.authors.prefix(3).joined(separator: ", ") + ", 等"
        }

        var result = "\(authorsPart). \(paper.title)[J]."
        let cleanVenue = paper.venue?.trimmingCharacters(in: .whitespacesAndNewlines)
        let hasVenue = cleanVenue.map { !$0.isEmpty } ?? false
        if hasVenue, let year = paper.year, let venue = cleanVenue {
            result += " \(venue), \(year)."
        } else if hasVenue, let venue = cleanVenue {
            result += " \(venue)."
        } else if let year = paper.year {
            result += " \(year)."
        }
        if let doi = paper.doi?.trimmingCharacters(in: .whitespacesAndNewlines), !doi.isEmpty {
            result += " DOI:\(doi)."
        }
        return result
    }

    private static func escapeBibTeX(_ input: String) -> String {
        input
            .replacingOccurrences(of: "{", with: "\\{")
            .replacingOccurrences(of: "}", with: "\\}")
    }
}
