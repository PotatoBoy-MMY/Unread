import Foundation

/// 笔记链接只包含库内标识和人类可读页码。打开时由阅读器或项目核对论文及附件。
package enum ProjectSourceLink {
    static func pageMarkdown(paperID: String, attachmentID: String?, pageIndex: Int) -> String {
        let page = min(max(0, pageIndex), Int.max - 1)
        let location = ProjectReadingLocation(paperID: paperID, attachmentID: attachmentID, pageIndex: page)
        let label = "第 \(page + 1) 页"
        guard let url = make(location) else { return label }
        return "[\(label)](\(url))"
    }

    package static func make(_ location: ProjectReadingLocation) -> String? {
        guard validID(location.paperID), location.attachmentID.map(validID) ?? true,
              (location.pageIndex ?? 0) < Int.max else { return nil }
        let page = location.pageIndex.map { $0 + 1 } ?? 0
        return "paperreader-source://open/\(location.paperID)/\(location.attachmentID ?? "main")/\(page)"
    }

    package static func parse(_ raw: String) -> ProjectReadingLocation? {
        let prefix = "paperreader-source://open/"
        guard raw.hasPrefix(prefix) else { return nil }
        let parts = raw.dropFirst(prefix.count).split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        guard parts.count == 3, validID(parts[0]), validID(parts[1]),
              let page = Int(parts[2]), page >= 0, String(page) == parts[2] else { return nil }
        return ProjectReadingLocation(
            paperID: parts[0], attachmentID: parts[1] == "main" ? nil : parts[1],
            pageIndex: page > 0 ? page - 1 : nil
        )
    }

    private static func validID(_ value: String) -> Bool {
        !value.isEmpty && value.utf8.count <= 100 && value.utf8.allSatisfy {
            (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0) || $0 == 45 || $0 == 95
        }
    }
}

extension ChatContextTraceEntry {
    var location: ProjectReadingLocation? {
        guard let paperID else { return nil }
        return ProjectReadingLocation(paperID: paperID, attachmentID: attachmentID, pageIndex: pageStart)
    }

    var sourceLabel: String {
        var label = paperTitle ?? title
        if let pageStart {
            label += " · p.\(pageStart + 1)"
            if let pageEnd, pageEnd > pageStart { label += "–\(pageEnd + 1)" }
        }
        return label
    }
}

/// 回答正文链接必须能解析到这一轮实际提供给模型的来源。其他编号保持为普通文本。
package enum ProjectCitations {
    /// 内部链接只能由客户端依据实际来源生成，模型给出的 URL 不可直接变成笔记指令。
    private static func plainInternalLinks(_ text: String) -> String {
        guard text.localizedCaseInsensitiveContains("paperreader-") else { return text }
        return ["paperreader-source", "paperreader-citation"].reduce(text) { body, scheme in
            body.replacingOccurrences(of: scheme + "://", with: scheme + "：//", options: .caseInsensitive)
        }
    }

    package static func citedEntries(in message: ChatMessage) -> [ChatContextTraceEntry] {
        (message.contextTrace?.citationEntries ?? []).filter { entry in
            guard let marker = entry.evidence?.marker else { return false }
            return message.content.contains(marker)
        }
    }

    package static func linkedMarkdown(for message: ChatMessage) -> String {
        guard message.role == .assistant else { return message.content }
        let result = plainInternalLinks(message.content)
        guard result.contains("【S") else { return result }
        return citedEntries(in: message).reduce(result) { content, entry in
            guard let evidence = entry.evidence else { return content }
            return content.replacingOccurrences(
                of: evidence.marker, with: "[\(evidence.marker)](paperreader-citation://\(evidence.number))"
            )
        }
    }

    package static func noteMarkdown(for message: ChatMessage) -> String {
        let cited = citedEntries(in: message)
        let entries = cited.isEmpty ? message.contextTrace?.citationEntries ?? [] : cited
        var body = plainInternalLinks(message.content)
        var sources: [String] = []
        var seen: Set<ProjectReadingLocation> = []
        for entry in entries {
            guard let location = entry.location, let url = ProjectSourceLink.make(location) else { continue }
            let label = entry.sourceLabel.replacingOccurrences(of: "[", with: "［")
                .replacingOccurrences(of: "]", with: "］").replacingOccurrences(of: "\n", with: " ")
                .replacingOccurrences(of: "\\", with: "＼")
            let link = "[\(label)](\(url))"
            if let marker = entry.evidence?.marker, !cited.isEmpty {
                body = body.replacingOccurrences(of: marker, with: link)
            } else if seen.insert(location).inserted {
                sources.append(link)
            }
        }
        if !sources.isEmpty { body += "\n\n参考材料　" + sources.joined(separator: " · ") }
        return body
    }
}
