//
//  ExportLibraryUseCase.swift
//  PaperReaderCore
//
//  作用：将论文库题录与笔记导出为标准 BibTeX (.bib) 文件或兼容 Obsidian 的 Markdown + YAML Frontmatter 目录。
//  运行：由论文库工具栏“导出文献”功能调用。
//  输入：待导出论文集合与目标输出路径（.bib 文件或目录）。
//  输出：导出文件数量与路径结果。
//  注意事项：导出的 Markdown 含规范 YAML frontmatter 与该论文下的全部 PaperNote 正文，不移动或破坏原始沙盒附件。
//

import Foundation

public struct ExportLibraryUseCase: Sendable {
    private let paperNoteRepository: PaperNoteRepository
    private let paperNoteStorage: any PaperNoteStorage

    public init(paperNoteRepository: PaperNoteRepository, paperNoteStorage: any PaperNoteStorage) {
        self.paperNoteRepository = paperNoteRepository
        self.paperNoteStorage = paperNoteStorage
    }

    public func exportBibTeX(papers: [Paper], to destinationURL: URL) throws {
        guard !papers.isEmpty else {
            throw AppError.validation("当前没有可导出的论文。")
        }
        let content = CitationFormatter.formatBibTeXLibrary(papers)
        try content.write(to: destinationURL, atomically: true, encoding: .utf8)
    }

    public func exportObsidianVault(papers: [Paper], to directoryURL: URL) async throws -> Int {
        guard !papers.isEmpty else {
            throw AppError.validation("当前没有可导出的论文。")
        }
        try FileManager.default.createDirectory(at: directoryURL, withIntermediateDirectories: true)

        var exportedCount = 0
        for paper in papers {
            let safeName = sanitizedFileName(paper.title)
            let fileURL = directoryURL.appendingPathComponent("\(safeName) - \(paper.id.prefix(6)).md", isDirectory: false)
            var md = buildObsidianFrontmatter(for: paper)
            md += "\n# \(paper.title)\n\n"
            if let abstract = paper.abstract?.trimmingCharacters(in: .whitespacesAndNewlines), !abstract.isEmpty {
                md += "## 摘要\n\n\(abstract)\n\n"
            }

            let notes = (try? await paperNoteRepository.list(paperID: paper.id)) ?? []
            if !notes.isEmpty {
                md += "## 阅读笔记\n\n"
                for note in notes {
                    let body = (try? paperNoteStorage.read(relativePath: note.relativePath)) ?? ""
                    md += "### \(note.title)\n\n\(body.trimmingCharacters(in: .whitespacesAndNewlines))\n\n"
                }
            }

            try md.write(to: fileURL, atomically: true, encoding: .utf8)
            exportedCount += 1
        }
        return exportedCount
    }

    private func buildObsidianFrontmatter(for paper: Paper) -> String {
        var lines = ["---"]
        lines.append("title: \"\(Self.escapeYAML(paper.title))\"")
        lines.append("citekey: \(CitationFormatter.citeKey(for: paper))")
        lines.append("status: \(paper.readingStatus.rawValue)")
        if let year = paper.year {
            lines.append("year: \(year)")
        }
        if let venue = paper.venue, !venue.isEmpty {
            lines.append("venue: \"\(Self.escapeYAML(venue))\"")
        }
        if let doi = paper.doi, !doi.isEmpty {
            lines.append("doi: \"\(Self.escapeYAML(doi))\"")
        }
        if !paper.authors.isEmpty {
            lines.append("authors:")
            for author in paper.authors {
                lines.append("  - \"\(Self.escapeYAML(author))\"")
            }
        }
        if !paper.tags.isEmpty {
            lines.append("tags:")
            for tag in paper.tags {
                lines.append("  - \"\(Self.escapeYAML(tag))\"")
            }
        }
        lines.append("---")
        return lines.joined(separator: "\n") + "\n"
    }

    public static func escapeYAML(_ text: String) -> String {
        text.replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
            .replacingOccurrences(of: "\r\n", with: " ")
            .replacingOccurrences(of: "\r", with: " ")
            .replacingOccurrences(of: "\n", with: " ")
    }

    private func sanitizedFileName(_ title: String) -> String {
        let invalid = CharacterSet(charactersIn: "/\\:*?\"<>|")
        let cleaned = title.unicodeScalars.map { invalid.contains($0) ? "_" : Character($0) }
        let s = String(cleaned).trimmingCharacters(in: .whitespacesAndNewlines)
        return s.isEmpty ? "Untitled" : String(s.prefix(80))
    }
}
