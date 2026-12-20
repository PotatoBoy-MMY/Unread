import Foundation

/// 每次发送（含重发）重新验证项目成员和附件归属，不能靠旧的阅读位置绕过排除设置。
struct ResolveProjectReadingContextUseCase: Sendable {
    struct File: Sendable {
        let paper: Paper
        let attachment: Attachment?
        let location: ProjectReadingLocation

        var title: String {
            if let attachment, attachment.role != .paper {
                return "\(paper.title) / \(attachment.fileName)"
            }
            return paper.title
        }

        var detail: String {
            let page = location.pageIndex.map { "，第 \($0 + 1) 页" } ?? ""
            let fileID = attachment.map { "，attachment_id=\($0.id)" } ?? ""
            return "\(title)\(page)（paper_id=\(paper.id)\(fileID)）"
        }
    }

    struct Result: Sendable {
        var memberIDs: [String] = []
        var current: File?
        var comparison: File?
        var previous: File?
        var referenceTitles: [String: String] = [:]
        var imageTitles: [String] = []
        var history: [ChatMessage]?

        var readingDetails: String {
            [
                current.map { "当前文件（这篇）：\($0.detail)" },
                comparison.map { "并排对照：\($0.detail)" },
                previous.map { "刚刚阅读：\($0.detail)" }
            ].compactMap { $0 }.joined(separator: "\n")
        }
    }

    let projectContext: BuildProjectContextUseCase
    let papers: PaperRepository
    let attachments: AttachmentRepository

    func execute(request: ContextBuildRequest, exclusions: ProjectSourceExclusionPolicy) async throws -> Result {
        let session = request.session
        guard session.sessionScope == .project else { return Result() }
        guard let projectID = session.projectID, request.projectID == nil || request.projectID == projectID else {
            throw AppError.validation("当前问题与项目不匹配。")
        }
        let memberIDs = try await projectContext.memberPaperIDs(projectID: projectID)
        let members = Set(memberIDs)
        var result = Result(memberIDs: memberIDs)
        let turn = request.userMessage.projectTurn
        if turn?.scope == .selectionsOnly,
           request.contextRefs.allSatisfy({ $0.quote.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }),
           request.userMessage.attachments.isEmpty {
            throw AppError.validation("请先加入选段或截图。")
        }
        func resolve(_ location: ProjectReadingLocation) async throws -> File? {
            try Task.checkCancellation()
            guard members.contains(location.paperID),
                  !exclusions.excludes(paperID: location.paperID, attachmentID: location.attachmentID),
                  let paper = try await papers.find(id: location.paperID) else { return nil }
            var attachment: Attachment?
            if let id = location.attachmentID {
                guard let file = try await attachments.find(id: id, paperID: paper.id),
                      file.role != .paper || !exclusions.excludes(paperID: paper.id, attachmentID: nil) else { return nil }
                attachment = file
            }
            return File(paper: paper, attachment: attachment, location: location)
        }
        for ref in request.contextRefs {
            let location = ProjectReadingLocation(paperID: ref.paperID, attachmentID: ref.attachmentID, pageIndex: ref.pageStart)
            guard let file = try await resolve(location) else {
                throw AppError.validation("选段来源已移除或已排除，请移除对应引用。")
            }
            result.referenceTitles[ref.id] = file.title
        }
        for (index, image) in request.userMessage.attachments.enumerated() {
            guard let location = image.sourceLocation else { continue }
            guard let file = try await resolve(location) else {
                throw AppError.validation("截图来源已移除或已排除，请移除对应截图。")
            }
            result.imageTitles.append("图片 \(index + 1) 来自 \(file.detail)")
        }
        guard request.automaticContextEnabled else { return result }
        if let location = turn?.current {
            guard let file = try await resolve(location) else {
                throw AppError.validation("原问题的阅读来源已移除或已排除，请重新提问。")
            }
            result.current = file
        }
        if let location = turn?.comparison {
            guard let file = try await resolve(location) else {
                throw AppError.validation("对照来源已移除或已排除，请重新提问。")
            }
            result.comparison = file
        }
        if let location = turn?.previous {
            result.previous = try await resolve(location)
        }
        if !exclusions.hasExclusions && !request.recentMessages.isEmpty {
            result.history = try await validHistory(request.recentMessages, members: members)
        }
        return result
    }

    /// 移除文件不会删除本地历史。发送前按整轮过滤，旧回复的来源编号也只在原回复内生效。
    private func validHistory(_ input: [ChatMessage], members: Set<String>) async throws -> [ChatMessage] {
        var attachmentIDs: [String: Set<String>] = [:]
        var history: [ChatMessage] = []
        var acceptsRound = true
        var roundStart = 0
        for message in input {
            if message.role == .user {
                roundStart = history.count
                acceptsRound = true
            }
            guard acceptsRound else { continue }
            let turn = message.projectTurn
            var sources = [turn?.current, turn?.comparison, turn?.previous].compactMap { $0 }
            sources += message.contextRefs.map { ProjectReadingLocation(paperID: $0.paperID, attachmentID: $0.attachmentID) }
            sources += message.attachments.compactMap(\.sourceLocation)
            sources += message.contextTrace?.citationEntries.compactMap(\.location) ?? []
            for location in sources {
                guard members.contains(location.paperID) else { acceptsRound = false; break }
                guard let id = location.attachmentID else { continue }
                if attachmentIDs[location.paperID] == nil {
                    try Task.checkCancellation()
                    let files = try await attachments.attachments(for: location.paperID)
                    attachmentIDs[location.paperID] = Set(files.map(\.id))
                }
                guard attachmentIDs[location.paperID]?.contains(id) == true else { acceptsRound = false; break }
            }
            guard acceptsRound else {
                history.removeSubrange(roundStart...)
                continue
            }
            var entry = message
            if message.role == .assistant {
                for item in ProjectCitations.citedEntries(in: message) {
                    guard let marker = item.evidence?.marker else { continue }
                    entry.content = entry.content.replacingOccurrences(of: marker, with: "（\(item.sourceLabel)）")
                }
            }
            history.append(entry)
        }
        return history
    }
}
