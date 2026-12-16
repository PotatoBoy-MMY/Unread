//
//  GeneratePaperNoteWithSkillUseCase.swift
//  PaperReaderCore
//
//  作用：基于选定 Skill 提示词与全篇结构化章节、核心分段和个人高亮批注，生成并持久化 Markdown 阅读笔记（支持流式输出）。
//  运行：在阅读器笔记面板点击「按 Skill 生成笔记」时由 ReaderViewModel 调用。
//  输入：paperID、skillID、当前页、可选 projectID、模型配置及流式回调闭包。
//  输出：保存后的 GeneratedPaperNote 实体。
//  注意事项：全篇章节与标注采样通过可选依赖注入，保持已有单元测试无需外部索引库即可通过。
//

import Foundation

public struct GeneratedPaperNote: Equatable, Sendable {
    public let note: PaperNote
    public let content: String
    public let tokenUsage: TokenUsage?

    public init(note: PaperNote, content: String, tokenUsage: TokenUsage?) {
        self.note = note
        self.content = content
        self.tokenUsage = tokenUsage
    }
}

public struct GeneratePaperNoteWithSkillUseCase: Sendable {
    private let paperRepository: PaperRepository
    private let paperNoteRepository: PaperNoteRepository
    private let paperNoteStorage: PaperNoteStorage
    private let skillRepository: SkillRepository
    private let contextBuilder: ContextBuilder
    private let llmGateway: LLMGateway
    private let paperTextIndexRepository: PaperTextIndexRepository?
    private let paperAnnotationRepository: PaperAnnotationRepository?
    private let attachmentRepository: AttachmentRepository?

    public init(
        paperRepository: PaperRepository,
        paperNoteRepository: PaperNoteRepository,
        paperNoteStorage: PaperNoteStorage,
        skillRepository: SkillRepository,
        contextBuilder: ContextBuilder,
        llmGateway: LLMGateway,
        paperTextIndexRepository: PaperTextIndexRepository? = nil,
        paperAnnotationRepository: PaperAnnotationRepository? = nil,
        attachmentRepository: AttachmentRepository? = nil
    ) {
        self.paperRepository = paperRepository
        self.paperNoteRepository = paperNoteRepository
        self.paperNoteStorage = paperNoteStorage
        self.skillRepository = skillRepository
        self.contextBuilder = contextBuilder
        self.llmGateway = llmGateway
        self.paperTextIndexRepository = paperTextIndexRepository
        self.paperAnnotationRepository = paperAnnotationRepository
        self.attachmentRepository = attachmentRepository
    }

    public func execute(
        paperID: String,
        skillID: String,
        currentPage: Int,
        projectID: String?,
        modelProfileID: String?,
        thinkingEnabled: Bool,
        thinkingEffort: LLMThinkingEffort = .defaultEffort,
        contextRefs: [ContextReference] = []
    ) async throws -> GeneratedPaperNote {
        guard let paper = try await paperRepository.find(id: paperID) else {
            throw AppError.notFound("未找到指定论文。")
        }
        let skill = try await resolveSkill(id: skillID)
        let skillPrompt = skill.systemPrompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !skillPrompt.isEmpty else {
            throw AppError.validation("Skill Prompt 为空，无法生成论文笔记。")
        }

        let context = try await buildGenerationContext(
            paper: paper,
            skill: skill,
            currentPage: currentPage,
            projectID: projectID,
            modelProfileID: modelProfileID,
            thinkingEnabled: thinkingEnabled,
            thinkingEffort: thinkingEffort,
            contextRefs: contextRefs
        )

        let response = try await llmGateway.complete(request: LLMGatewayRequest(
            modelProfileID: modelProfileID,
            thinkingEnabled: thinkingEnabled,
            thinkingEffort: thinkingEffort,
            context: context,
            clientRequestID: "\(UUID().uuidString)-paper-note"
        ))
        if response.finishReason == "missing_api_configuration" {
            throw AppError.validation(DefaultLLMGateway.missingAPIConfigurationMessage)
        }
        return try await persistGeneratedNote(
            rawContent: response.content,
            tokenUsage: response.usage,
            paper: paper,
            skill: skill
        )
    }

    public func executeStreaming(
        paperID: String,
        skillID: String,
        currentPage: Int,
        projectID: String?,
        modelProfileID: String?,
        thinkingEnabled: Bool,
        thinkingEffort: LLMThinkingEffort = .defaultEffort,
        contextRefs: [ContextReference] = [],
        onChunk: @escaping @Sendable (String) async -> Void
    ) async throws -> GeneratedPaperNote {
        guard let paper = try await paperRepository.find(id: paperID) else {
            throw AppError.notFound("未找到指定论文。")
        }
        let skill = try await resolveSkill(id: skillID)
        let skillPrompt = skill.systemPrompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !skillPrompt.isEmpty else {
            throw AppError.validation("Skill Prompt 为空，无法生成论文笔记。")
        }

        let context = try await buildGenerationContext(
            paper: paper,
            skill: skill,
            currentPage: currentPage,
            projectID: projectID,
            modelProfileID: modelProfileID,
            thinkingEnabled: thinkingEnabled,
            thinkingEffort: thinkingEffort,
            contextRefs: contextRefs
        )

        var accumulated = ""
        var finalUsage: TokenUsage?
        var missingConfigMessage: String?
        let stream = try await llmGateway.stream(request: LLMGatewayRequest(
            modelProfileID: modelProfileID,
            thinkingEnabled: thinkingEnabled,
            thinkingEffort: thinkingEffort,
            context: context,
            clientRequestID: "\(UUID().uuidString)-paper-note-stream"
        ))
        for try await event in stream {
            try Task.checkCancellation()
            switch event {
            case .textDelta(let delta):
                if !delta.isEmpty {
                    accumulated += delta
                    await onChunk(accumulated)
                }
            case .completed(let response):
                if response.finishReason == "missing_api_configuration" {
                    missingConfigMessage = response.content.trimmingCharacters(in: .whitespacesAndNewlines)
                    break
                }
                if !response.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    accumulated = response.content
                }
                finalUsage = response.usage
            case .reasoningDelta:
                break
            }
        }
        if let missingConfigMessage {
            throw AppError.validation(missingConfigMessage.isEmpty ? DefaultLLMGateway.missingAPIConfigurationMessage : missingConfigMessage)
        }
        return try await persistGeneratedNote(
            rawContent: accumulated,
            tokenUsage: finalUsage,
            paper: paper,
            skill: skill
        )
    }

    private func buildGenerationContext(
        paper: Paper,
        skill: Skill,
        currentPage: Int,
        projectID: String?,
        modelProfileID: String?,
        thinkingEnabled: Bool,
        thinkingEffort: LLMThinkingEffort,
        contextRefs: [ContextReference]
    ) async throws -> LLMContext {
        let now = Date()
        let session = ChatSession(
            id: UUID().uuidString,
            paperID: paper.id,
            projectID: projectID,
            title: "\(skill.name) 笔记生成",
            selectedSkillID: skill.id,
            modelProfileID: modelProfileID,
            thinkingEnabled: thinkingEnabled,
            thinkingEffort: thinkingEffort,
            createdAt: now,
            updatedAt: now
        )
        let fullPaperSummaryContext = await buildFullPaperDigest(for: paper)
        let prompt = generationPrompt(paper: paper, skill: skill, fullPaperDigest: fullPaperSummaryContext)
        let userMessage = ChatMessage(
            id: UUID().uuidString,
            sessionID: session.id,
            role: .user,
            content: prompt,
            contextRefs: contextRefs,
            createdAt: now
        )
        return try await contextBuilder.buildContext(request: ContextBuildRequest(
            session: session,
            userMessage: userMessage,
            recentMessages: [],
            contextRefs: contextRefs,
            currentPage: max(0, currentPage),
            projectID: projectID,
            modelProfile: nil,
            automaticContextEnabled: true
        ))
    }

    private func buildFullPaperDigest(for paper: Paper) async -> String {
        var sectionsText: [String] = []
        if let attachmentRepository,
           let paperTextIndexRepository,
           let mainAttachment = try? await attachmentRepository.mainAttachment(for: paper) {
            let sections = (try? await paperTextIndexRepository.sections(paperID: paper.id, attachmentID: mainAttachment.id)) ?? []
            if !sections.isEmpty {
                let toc = sections.prefix(20).map { "p.\($0.pageStart + 1) \($0.title)" }.joined(separator: "；")
                sectionsText.append("全文章节骨架：\(toc)")
            }
            let chunks = (try? await paperTextIndexRepository.chunks(paperID: paper.id, attachmentID: mainAttachment.id)) ?? []
            if !chunks.isEmpty {
                let sampleIndices = sampledIndices(count: chunks.count, maxSamples: 12)
                let excerpts = sampleIndices.map { idx -> String in
                    let chunk = chunks[idx]
                    let header = chunk.sectionTitle.map { "[\($0) · 第 \(chunk.pageStart + 1) 页]" } ?? "[第 \(chunk.pageStart + 1) 页]"
                    return "\(header)\n\(String(chunk.text.prefix(800)))"
                }
                sectionsText.append("全篇代表性分段采样：\n" + excerpts.joined(separator: "\n---\n"))
            }
        }
        if let paperAnnotationRepository,
           let annotations = try? await paperAnnotationRepository.list(paperID: paper.id, attachmentID: nil),
           !annotations.isEmpty {
            let summaryLines = annotations.prefix(12).map { item in
                let commentPart = item.comment.isEmpty ? "" : " | 批注：\(item.comment)"
                return "- 第 \(item.pageIndex + 1) 页（\(item.kind.displayName)）：\(String(item.quote.prefix(160)))\(commentPart)"
            }
            sectionsText.append("用户已标记的重点与批注：\n" + summaryLines.joined(separator: "\n"))
        }
        return sectionsText.joined(separator: "\n\n")
    }

    private func sampledIndices(count: Int, maxSamples: Int) -> [Int] {
        guard count > maxSamples else {
            return Array(0..<count)
        }
        var indices: [Int] = []
        let step = Double(count - 1) / Double(maxSamples - 1)
        for i in 0..<maxSamples {
            let idx = min(count - 1, max(0, Int((Double(i) * step).rounded())))
            if !indices.contains(idx) {
                indices.append(idx)
            }
        }
        return indices
    }

    private func persistGeneratedNote(
        rawContent: String,
        tokenUsage: TokenUsage?,
        paper: Paper,
        skill: Skill
    ) async throws -> GeneratedPaperNote {
        let content = normalizedMarkdownContent(rawContent)
        guard !content.isEmpty else {
            throw AppError.llm("模型没有返回可保存的论文笔记。")
        }

        let noteID = UUID().uuidString
        let relativePath = paperNoteStorage.defaultRelativePath(paperID: paper.id, noteID: noteID)
        let note = PaperNote(
            id: noteID,
            paperID: paper.id,
            title: noteTitle(from: content, paper: paper, skill: skill),
            relativePath: relativePath,
            createdAt: Date(),
            updatedAt: Date()
        )

        try paperNoteStorage.save(content: content, relativePath: relativePath)
        try await paperNoteRepository.insert(note)
        return GeneratedPaperNote(note: note, content: content, tokenUsage: tokenUsage)
    }

    private func generationPrompt(paper: Paper, skill: Skill, fullPaperDigest: String = "") -> String {
        var lines = [
            "请基于当前论文和可用上下文写一篇中文 Markdown 阅读笔记。",
            "请遵循当前 Skill 的写作目标、结构和语气；如果 Skill 没有规定结构，请使用清晰的小标题。",
            "必须优先依据论文上下文、全篇章节采样子集、高亮批注、当前页、选区和项目上下文；证据不足时写“待补充”，不要编造。",
            "建议覆盖：核心问题、主要方法、关键贡献、实验或证据、局限与疑问、后续阅读行动。",
            "只输出可直接保存为笔记的 Markdown 正文，不要输出额外解释。",
            "",
            "当前论文标题：\(paper.title)"
        ]
        if let abstract = paper.abstract?.trimmingCharacters(in: .whitespacesAndNewlines), !abstract.isEmpty {
            lines.append("当前论文摘要：\(abstract)")
        }
        if !paper.authors.isEmpty {
            lines.append("作者：\(paper.authors.joined(separator: ", "))")
        }
        if !fullPaperDigest.isEmpty {
            lines.append("")
            lines.append(fullPaperDigest)
        }
        return lines.joined(separator: "\n")
    }

    private func normalizedMarkdownContent(_ rawContent: String) -> String {
        let trimmed = rawContent.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix("```") else {
            return trimmed
        }

        var lines = trimmed
            .split(separator: "\n", omittingEmptySubsequences: false)
            .map(String.init)
        guard lines.count >= 2,
              lines.first?.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix("```") == true,
              lines.last?.trimmingCharacters(in: .whitespacesAndNewlines) == "```" else {
            return trimmed
        }
        lines.removeFirst()
        lines.removeLast()
        return lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func noteTitle(from content: String, paper: Paper, skill: Skill) -> String {
        if let heading = firstMarkdownHeading(in: content) {
            return clampedTitle(heading)
        }
        return clampedTitle("\(skill.name)笔记：\(paper.title)")
    }

    private func firstMarkdownHeading(in content: String) -> String? {
        for line in content.split(whereSeparator: \.isNewline) {
            var text = String(line).trimmingCharacters(in: .whitespacesAndNewlines)
            guard text.hasPrefix("#") else {
                continue
            }
            while text.hasPrefix("#") {
                text.removeFirst()
            }
            let heading = text.trimmingCharacters(in: .whitespacesAndNewlines)
            if !heading.isEmpty {
                return heading
            }
        }
        return nil
    }

    private func resolveSkill(id: String) async throws -> Skill {
        if let saved = try await skillRepository.find(id: id) {
            return saved
        }
        if let template = BuiltInSkillTemplates.all.first(where: { $0.id == id }) {
            let now = Date()
            return Skill(
                id: template.id,
                name: template.name,
                description: template.description,
                systemPrompt: template.systemPrompt,
                createdAt: now,
                updatedAt: now
            )
        }
        throw AppError.notFound("未找到指定 Skill。")
    }

    private func clampedTitle(_ title: String) -> String {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count > 64 else {
            return trimmed.isEmpty ? "Skill 论文笔记" : trimmed
        }
        return "\(trimmed.prefix(61))..."
    }
}
