//
//  DefaultLLMToolExecutor.swift
//  PaperReaderCore
//
//  作用：调度并执行对话期间的内置学术工具（全文检索、目录大纲、逐页精读、笔记与批注读取、论文库检索、项目提纲、视觉分析）与外部 MCP 工具。
//  运行：在 SendChatMessageUseCase 的工具循环中按上下文动态暴露工具并执行模型发起的 tool_call。
//  输入：工具名称、JSON 参数字典、当前阅读/项目上下文与所属 MCPServer 能力过滤。
//  输出：包含原始 call.id 透传的结构化 LLMToolResult JSON 响应。
//  注意事项：只暴露只读工具；跨论文读取严格校验作用域；对外部视觉 MCP 参数按实际 schema 自适应映射。
//

import Foundation

public struct DefaultLLMToolExecutor: LLMToolExecutor {
    private enum ToolName {
        static let searchPaperText = "search_paper_text"
        static let getPaperOutline = "get_paper_outline"
        static let readPaperPages = "read_paper_pages"
        static let getPaperNotesAndAnnotations = "get_paper_notes_and_annotations"
        static let searchLibraryPapers = "search_library_papers"
        static let getProjectOutline = "get_project_outline"
        static let analyzeCurrentVisual = "analyze_current_visual"
    }

    private enum Limits {
        static let maxQueryCharacters = 500
        static let maxResultCount = 8
        static let maxChunkCharacters = 2_800
        static let maxPageReadCount = 3
        static let maxPageReadCharacters = 6_000
        static let maxNoteCharacters = 4_000
        static let maxProjectSnippetCharacters = 1_200
        static let maxVisualQuestionCharacters = 1_000
    }

    private let retrievePaperTextChunksUseCase: RetrievePaperTextChunksUseCase
    private let buildProjectContextUseCase: BuildProjectContextUseCase
    private let mcpService: MCPService?
    private let visualContextProvider: VisualContextProvider?
    private let fileStorageService: FileStorageService?
    private let paperRepository: PaperRepository?
    private let attachmentRepository: AttachmentRepository?
    private let paperTextIndexRepository: PaperTextIndexRepository?
    private let pdfTextExtractionService: PDFTextExtractionService?
    private let paperAnnotationRepository: PaperAnnotationRepository?
    private let paperNoteRepository: PaperNoteRepository?
    private let paperNoteStorage: PaperNoteStorage?
    private let projectNoteRepository: ProjectNoteRepository?
    private let projectNoteStorage: ProjectNoteStorage?
    private let sourcePreferenceRepository: ProjectSourcePreferenceRepository?

    public init(
        retrievePaperTextChunksUseCase: RetrievePaperTextChunksUseCase,
        buildProjectContextUseCase: BuildProjectContextUseCase,
        mcpService: MCPService? = nil,
        visualContextProvider: VisualContextProvider? = nil,
        fileStorageService: FileStorageService? = nil,
        paperRepository: PaperRepository? = nil,
        attachmentRepository: AttachmentRepository? = nil,
        paperTextIndexRepository: PaperTextIndexRepository? = nil,
        pdfTextExtractionService: PDFTextExtractionService? = nil,
        paperAnnotationRepository: PaperAnnotationRepository? = nil,
        paperNoteRepository: PaperNoteRepository? = nil,
        paperNoteStorage: PaperNoteStorage? = nil,
        projectNoteRepository: ProjectNoteRepository? = nil,
        projectNoteStorage: ProjectNoteStorage? = nil,
        sourcePreferenceRepository: ProjectSourcePreferenceRepository? = nil
    ) {
        self.retrievePaperTextChunksUseCase = retrievePaperTextChunksUseCase
        self.buildProjectContextUseCase = buildProjectContextUseCase
        self.mcpService = mcpService
        self.visualContextProvider = visualContextProvider
        self.fileStorageService = fileStorageService
        self.paperRepository = paperRepository
        self.attachmentRepository = attachmentRepository
        self.paperTextIndexRepository = paperTextIndexRepository
        self.pdfTextExtractionService = pdfTextExtractionService
        self.paperAnnotationRepository = paperAnnotationRepository
        self.paperNoteRepository = paperNoteRepository
        self.paperNoteStorage = paperNoteStorage
        self.projectNoteRepository = projectNoteRepository
        self.projectNoteStorage = projectNoteStorage
        self.sourcePreferenceRepository = sourcePreferenceRepository
    }

    public func getTools() async -> [LLMTool] {
        await buildTools(
            hasCurrentPaper: true,
            hasProjectContext: true,
            includeLegacyDefaultOutline: true
        )
    }

    public func getTools(for context: LLMToolExecutionContext) async -> [LLMTool] {
        let hasCurrentPaper = !context.currentPaperID.isEmpty
        let hasProjectContext = (context.projectID ?? context.session.projectID) != nil
        return await buildTools(
            hasCurrentPaper: hasCurrentPaper,
            hasProjectContext: hasProjectContext,
            includeLegacyDefaultOutline: false
        )
    }

    private func buildTools(
        hasCurrentPaper: Bool,
        hasProjectContext: Bool,
        includeLegacyDefaultOutline: Bool
    ) async -> [LLMTool] {
        var staticTools: [LLMTool] = []

        if hasCurrentPaper || hasProjectContext {
            staticTools.append(LLMTool(
                name: ToolName.searchPaperText,
                description: "Search indexed text from the current paper or papers in the active project. Supports optional paper_id and 1-based page filter.",
                parameters: .object([
                    "type": .string("object"),
                    "additionalProperties": .bool(false),
                    "properties": .object([
                        "query": .object([
                            "type": .string("string"),
                            "description": .string("Search query, up to 500 characters.")
                        ]),
                        "scope": .object([
                            "type": .string("string"),
                            "description": .string("Use current for the current paper or project for all papers in the active project."),
                            "enum": .array([.string("current"), .string("project")])
                        ]),
                        "paper_id": .object([
                            "type": .string("string"),
                            "description": .string("Optional target paper ID within the current paper or active project.")
                        ]),
                        "limit": .object([
                            "type": .string("integer"),
                            "description": .string("Maximum number of excerpts, 1 to 8."),
                            "minimum": .number(1),
                            "maximum": .number(8)
                        ]),
                        "page": .object([
                            "type": .string("integer"),
                            "description": .string("Optional 1-based PDF page number for exact page lookup."),
                            "minimum": .number(1)
                        ])
                    ]),
                    "required": .array([.string("query")])
                ]),
                strict: false
            ))
        }

        if (hasCurrentPaper || hasProjectContext), paperRepository != nil {
            staticTools.append(LLMTool(
                name: ToolName.getPaperOutline,
                description: "Read the paper's metadata (title, authors, year, venue, DOI), attachments, and section table of contents with 1-based page numbers.",
                parameters: .object([
                    "type": .string("object"),
                    "additionalProperties": .bool(false),
                    "properties": .object([
                        "paper_id": .object([
                            "type": .string("string"),
                            "description": .string("Optional paper ID (defaults to current paper, or specify a paper in the active project).")
                        ])
                    ]),
                    "required": .array([])
                ]),
                strict: false
            ))
        }

        if (hasCurrentPaper || hasProjectContext),
           attachmentRepository != nil,
           (pdfTextExtractionService != nil || paperTextIndexRepository != nil) {
            staticTools.append(LLMTool(
                name: ToolName.readPaperPages,
                description: "Read exact raw text from 1 to 3 consecutive 1-based PDF pages of the current paper or a paper in the active project.",
                parameters: .object([
                    "type": .string("object"),
                    "additionalProperties": .bool(false),
                    "properties": .object([
                        "start_page": .object([
                            "type": .string("integer"),
                            "description": .string("1-based start page number."),
                            "minimum": .number(1)
                        ]),
                        "end_page": .object([
                            "type": .string("integer"),
                            "description": .string("Optional 1-based end page number (at most start_page + 2)."),
                            "minimum": .number(1)
                        ]),
                        "paper_id": .object([
                            "type": .string("string"),
                            "description": .string("Optional paper ID within the current paper or active project.")
                        ]),
                        "attachment_id": .object([
                            "type": .string("string"),
                            "description": .string("Optional attachment ID (defaults to active/main attachment).")
                        ])
                    ]),
                    "required": .array([.string("start_page")])
                ]),
                strict: false
            ))
        }

        if (hasCurrentPaper || hasProjectContext),
           (paperAnnotationRepository != nil || paperNoteRepository != nil || projectNoteRepository != nil) {
            staticTools.append(LLMTool(
                name: ToolName.getPaperNotesAndAnnotations,
                description: "Read the user's highlights, comments, bookmarks, and Markdown notes for the current paper or project.",
                parameters: .object([
                    "type": .string("object"),
                    "additionalProperties": .bool(false),
                    "properties": .object([
                        "paper_id": .object([
                            "type": .string("string"),
                            "description": .string("Optional paper ID within the current paper or active project.")
                        ]),
                        "note_id": .object([
                            "type": .string("string"),
                            "description": .string("Optional specific paper note ID to read its full Markdown content.")
                        ])
                    ]),
                    "required": .array([])
                ]),
                strict: false
            ))
        }

        if paperRepository != nil {
            staticTools.append(LLMTool(
                name: ToolName.searchLibraryPapers,
                description: "Search local paper metadata or full text. Project chats are limited to files in the active project.",
                parameters: .object([
                    "type": .string("object"),
                    "additionalProperties": .bool(false),
                    "properties": .object([
                        "query": .object([
                            "type": .string("string"),
                            "description": .string("Search keywords or author/title query.")
                        ]),
                        "limit": .object([
                            "type": .string("integer"),
                            "description": .string("Maximum number of papers to return (1 to 8)."),
                            "minimum": .number(1),
                            "maximum": .number(8)
                        ])
                    ]),
                    "required": .array([.string("query")])
                ]),
                strict: false
            ))
        }

        if hasProjectContext || includeLegacyDefaultOutline {
            staticTools.append(LLMTool(
                name: ToolName.getProjectOutline,
                description: "Read the active project's name, description, and paper list. Does not expose project notes, file paths, or arbitrary files.",
                parameters: .object([
                    "type": .string("object"),
                    "additionalProperties": .bool(false),
                    "properties": .object([:]),
                    "required": .array([])
                ]),
                strict: false
            ))
        }

        let hasVisionMCP: Bool
        if let mcpService {
            hasVisionMCP = await mcpService.hasActiveServer(capability: .vision)
        } else {
            hasVisionMCP = false
        }
        if (visualContextProvider != nil || fileStorageService != nil), hasVisionMCP {
            staticTools.append(LLMTool(
                name: ToolName.analyzeCurrentVisual,
                description: "Analyze the current image attachment or rendered current PDF page through the user's configured local vision MCP. Use this for figures, charts, diagrams, screenshots, scanned equations, and other visual content.",
                parameters: .object([
                    "type": .string("object"),
                    "additionalProperties": .bool(false),
                    "properties": .object([
                        "question": .object([
                            "type": .string("string"),
                            "description": .string("Specific visual question to ask, up to 1000 characters.")
                        ])
                    ]),
                    "required": .array([.string("question")])
                ]),
                strict: false
            ))
        }

        let dynamicTools: [LLMTool]
        if let mcpService {
            dynamicTools = await mcpService.activeTools(capability: .generic)
        } else {
            dynamicTools = []
        }
        let staticNames = Set(staticTools.map(\.name))
        let filteredDynamic = dynamicTools.filter { !staticNames.contains($0.name) }
        return staticTools + filteredDynamic
    }

    public func execute(call: LLMToolCall, context: LLMToolExecutionContext) async throws -> LLMToolResult {
        switch call.name {
        case ToolName.searchPaperText:
            let result = try await searchPaperText(arguments: call.arguments, context: context)
            return LLMToolResult(toolCallID: call.id, toolName: call.name, content: result.content, isError: result.isError)
        case ToolName.getPaperOutline:
            let result = try await getPaperOutline(arguments: call.arguments, context: context)
            return LLMToolResult(toolCallID: call.id, toolName: call.name, content: result.content, isError: result.isError)
        case ToolName.readPaperPages:
            let result = try await readPaperPages(arguments: call.arguments, context: context)
            return LLMToolResult(toolCallID: call.id, toolName: call.name, content: result.content, isError: result.isError)
        case ToolName.getPaperNotesAndAnnotations:
            let result = try await getPaperNotesAndAnnotations(arguments: call.arguments, context: context)
            return LLMToolResult(toolCallID: call.id, toolName: call.name, content: result.content, isError: result.isError)
        case ToolName.searchLibraryPapers:
            let result = try await searchLibraryPapers(arguments: call.arguments, context: context)
            return LLMToolResult(toolCallID: call.id, toolName: call.name, content: result.content, isError: result.isError)
        case ToolName.getProjectOutline:
            let result = try await projectOutline(arguments: call.arguments, context: context)
            return LLMToolResult(toolCallID: call.id, toolName: call.name, content: result.content, isError: result.isError)
        case ToolName.analyzeCurrentVisual:
            let result = try await analyzeCurrentVisual(arguments: call.arguments, context: context)
            return LLMToolResult(toolCallID: call.id, toolName: call.name, content: result.content, isError: result.isError)
        default:
            if let mcp = mcpService {
                let result = try await mcp.executeTool(name: call.name, arguments: call.arguments, capability: .generic)
                return LLMToolResult(
                    toolCallID: call.id,
                    toolName: result.toolName,
                    content: result.content,
                    isError: result.isError
                )
            }
            return LLMToolResult(
                toolCallID: call.id,
                toolName: call.name,
                content: toolError(tool: call.name, error: "Unknown tool."),
                isError: true
            )
        }
    }

    private func searchPaperText(arguments: [String: LLMJSONValue], context: LLMToolExecutionContext) async throws -> (content: String, isError: Bool) {
        let allowedKeys = Set(["query", "scope", "paper_id", "limit", "page"])
        if let unexpected = unexpectedKeys(arguments: arguments, allowedKeys: allowedKeys) {
            return (toolError(tool: ToolName.searchPaperText, error: "Unexpected argument: \(unexpected)."), true)
        }

        let rawQuery = arguments["query"]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard arguments["query"]?.stringValue != nil else {
            return (toolError(tool: ToolName.searchPaperText, error: "query must be a string."), true)
        }
        let query = String(rawQuery.prefix(Limits.maxQueryCharacters)).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else {
            return (toolError(tool: ToolName.searchPaperText, error: "query is required."), true)
        }
        guard rawQuery.count <= Limits.maxQueryCharacters else {
            return (toolError(tool: ToolName.searchPaperText, error: "query is too long."), true)
        }

        let rawScope = arguments["scope"]?.stringValue ?? (context.session.sessionScope == .project ? "project" : "current")
        guard rawScope == "current" || rawScope == "project" else {
            return (toolError(tool: ToolName.searchPaperText, error: "scope must be current or project."), true)
        }
        let effectiveProjectID = context.projectID ?? context.session.projectID
        let isProjectSession = context.session.sessionScope == .project
            || context.session.paperID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let scope = (rawScope == "current" && isProjectSession && context.currentPaperID.isEmpty) ? "project" : rawScope
        guard scope != "project" || effectiveProjectID != nil else {
            return (toolError(tool: ToolName.searchPaperText, error: "No active project for project search."), true)
        }

        let limit: Int
        if let limitValue = arguments["limit"], limitValue != .null {
            guard let parsedLimit = limitValue.intValue else {
                return (toolError(tool: ToolName.searchPaperText, error: "limit must be an integer."), true)
            }
            guard (1...Limits.maxResultCount).contains(parsedLimit) else {
                return (toolError(tool: ToolName.searchPaperText, error: "limit must be between 1 and \(Limits.maxResultCount)."), true)
            }
            limit = parsedLimit
        } else {
            limit = 5
        }

        let requestedPageIndex: Int?
        if let pageValue = arguments["page"], pageValue != .null {
            guard let parsedPage = pageValue.intValue else {
                return (toolError(tool: ToolName.searchPaperText, error: "page must be an integer."), true)
            }
            guard parsedPage >= 1 else {
                return (toolError(tool: ToolName.searchPaperText, error: "page must be greater than or equal to 1."), true)
            }
            requestedPageIndex = parsedPage - 1
        } else {
            requestedPageIndex = nil
        }

        var paperIDs = try await sourcePaperIDs(scope: scope == "project" ? "project" : (arguments["paper_id"]?.stringValue != nil && effectiveProjectID != nil ? "project" : "current"), context: context)
        if let requestedPaperID = arguments["paper_id"]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines),
           !requestedPaperID.isEmpty {
            guard paperIDs.contains(requestedPaperID) else {
                return (toolError(tool: ToolName.searchPaperText, error: "Specified paper_id is not in the current paper or active project."), true)
            }
            paperIDs = [requestedPaperID]
        }

        let results = try await retrievePaperTextChunksUseCase.execute(
            paperIDs: paperIDs,
            query: query,
            limit: limit,
            projectID: effectiveProjectID,
            requestedPageIndex: requestedPageIndex
        )
        // 指定精确页码查询时保留页面命中（不因低文本分数过滤丢失）
        let filteredResults: [RetrievedPaperTextChunk]
        if requestedPageIndex != nil {
            filteredResults = results
        } else {
            filteredResults = results.filter { $0.score > ContextRetrievalPolicy.defaultMinimumPrefetchScore }
        }
        let payload = SearchPaperTextPayload(
            schemaVersion: ToolPayload.schemaVersion,
            tool: ToolName.searchPaperText,
            query: query,
            scope: scope,
            requestedPage: requestedPageIndex.map { $0 + 1 },
            results: filteredResults.enumerated().map { offset, result in
                SearchPaperTextResultPayload(
                    rank: offset + 1,
                    paperID: result.paper.id,
                    attachmentID: result.chunk.attachmentID,
                    title: result.paper.title,
                    sourceKind: result.sourceKind.rawValue,
                    sourceFileName: result.sourceFileName,
                    sectionKey: result.chunk.sectionKey,
                    sectionTitle: result.chunk.sectionTitle,
                    chunkIndex: result.chunk.chunkIndex,
                    pageLabel: pageLabel(start: result.chunk.pageStart, end: result.chunk.pageEnd),
                    pageStart: result.chunk.pageStart,
                    pageEnd: result.chunk.pageEnd,
                    score: result.score,
                    text: String(result.chunk.text.prefix(Limits.maxChunkCharacters))
                )
            }
        )
        return (encode(payload), false)
    }

    private func getPaperOutline(arguments: [String: LLMJSONValue], context: LLMToolExecutionContext) async throws -> (content: String, isError: Bool) {
        if let unexpected = unexpectedKeys(arguments: arguments, allowedKeys: Set(["paper_id"])) {
            return (toolError(tool: ToolName.getPaperOutline, error: "Unexpected argument: \(unexpected)."), true)
        }
        guard let paperRepository else {
            return (toolError(tool: ToolName.getPaperOutline, error: "Paper repository is not available."), true)
        }
        guard let targetPaperID = try await resolveAllowedPaperID(
            requestedPaperID: arguments["paper_id"]?.stringValue,
            context: context
        ) else {
            return (toolError(tool: ToolName.getPaperOutline, error: "No accessible paper in current context."), true)
        }
        guard let paper = try await paperRepository.find(id: targetPaperID) else {
            return (toolError(tool: ToolName.getPaperOutline, error: "Paper not found."), true)
        }

        let policy = try await exclusionPolicy(for: context)
        let attachments = (try? await attachmentRepository?.attachments(for: paper.id)) ?? []
        let visibleAttachments = attachments.filter { !policy.excludes(paperID: paper.id, attachmentID: $0.id) }
        if policy.hasExclusions,
           (attachments.isEmpty ? policy.excludes(paperID: paper.id, attachmentID: nil) : visibleAttachments.isEmpty) {
            return (toolError(tool: ToolName.getPaperOutline, error: "Target paper is excluded from the active project."), true)
        }
        let activeAttachmentID = (targetPaperID == context.currentPaperID
            ? context.currentAttachmentID.flatMap { id in visibleAttachments.first(where: { $0.id == id })?.id }
            : nil)
            ?? visibleAttachments.first(where: { $0.id == paper.mainAttachmentID })?.id
            ?? visibleAttachments.first(where: { $0.role == .paper })?.id
            ?? visibleAttachments.first?.id

        var sectionsPayload: [PaperOutlineSectionPayload] = []
        if let activeAttachmentID, let paperTextIndexRepository {
            let sections = (try? await paperTextIndexRepository.sections(paperID: paper.id, attachmentID: activeAttachmentID)) ?? []
            sectionsPayload = sections.prefix(40).map { section in
                PaperOutlineSectionPayload(
                    title: section.title,
                    level: section.level,
                    pageStart: section.pageStart + 1,
                    pageEnd: section.pageEnd + 1
                )
            }
        }

        let payload = PaperOutlinePayload(
            schemaVersion: ToolPayload.schemaVersion,
            tool: ToolName.getPaperOutline,
            paperID: paper.id,
            title: paper.title,
            authors: paper.authors,
            year: paper.year,
            venue: paper.venue,
            doi: paper.doi,
            abstract: policy.excludes(paperID: paper.id, attachmentID: nil) ? nil : paper.abstract,
            attachments: visibleAttachments.map {
                PaperOutlineAttachmentPayload(
                    attachmentID: $0.id,
                    fileName: $0.fileName,
                    role: $0.role.rawValue
                )
            },
            sections: sectionsPayload
        )
        return (encode(payload), false)
    }

    private func readPaperPages(arguments: [String: LLMJSONValue], context: LLMToolExecutionContext) async throws -> (content: String, isError: Bool) {
        let allowedKeys = Set(["start_page", "end_page", "paper_id", "attachment_id"])
        if let unexpected = unexpectedKeys(arguments: arguments, allowedKeys: allowedKeys) {
            return (toolError(tool: ToolName.readPaperPages, error: "Unexpected argument: \(unexpected)."), true)
        }
        guard let startPageValue = arguments["start_page"]?.intValue, startPageValue >= 1 else {
            return (toolError(tool: ToolName.readPaperPages, error: "start_page must be an integer >= 1."), true)
        }
        let endPageValue: Int
        if let endArg = arguments["end_page"], endArg != .null {
            guard let parsedEnd = endArg.intValue, parsedEnd >= startPageValue else {
                return (toolError(tool: ToolName.readPaperPages, error: "end_page must be >= start_page."), true)
            }
            endPageValue = min(parsedEnd, startPageValue + Limits.maxPageReadCount - 1)
        } else {
            endPageValue = startPageValue
        }

        guard let targetPaperID = try await resolveAllowedPaperID(
            requestedPaperID: arguments["paper_id"]?.stringValue,
            context: context
        ) else {
            return (toolError(tool: ToolName.readPaperPages, error: "No accessible paper in current context."), true)
        }

        guard let attachmentRepository else {
            return (toolError(tool: ToolName.readPaperPages, error: "Attachment repository is not available."), true)
        }
        let policy = try await exclusionPolicy(for: context)
        let paper = try await paperRepository?.find(id: targetPaperID)
        let attachments = try await attachmentRepository.attachments(for: targetPaperID)
        let visibleAttachments = attachments.filter { !policy.excludes(paperID: targetPaperID, attachmentID: $0.id) }
        let requestedAttachmentID = arguments["attachment_id"]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedAttachment: Attachment?
        if let requestedAttachmentID, !requestedAttachmentID.isEmpty {
            if let matched = attachments.first(where: { $0.id == requestedAttachmentID }) {
                if policy.excludes(paperID: targetPaperID, attachmentID: matched.id) {
                    return (toolError(tool: ToolName.readPaperPages, error: "Requested attachment is excluded from the active project."), true)
                }
                resolvedAttachment = matched
            } else {
                resolvedAttachment = nil
            }
        } else {
            let mainAttachment: Attachment? = if let paper {
                try await attachmentRepository.mainAttachment(for: paper)
            } else {
                nil
            }
            resolvedAttachment = (targetPaperID == context.currentPaperID
                ? context.currentAttachmentID.flatMap { id in visibleAttachments.first(where: { $0.id == id }) }
                : nil)
                ?? mainAttachment.flatMap { main in visibleAttachments.first(where: { $0.id == main.id }) }
                ?? visibleAttachments.first(where: { $0.role == .paper })
                ?? visibleAttachments.first
        }

        guard let attachment = resolvedAttachment else {
            let message = (!attachments.isEmpty && visibleAttachments.isEmpty)
                ? "Target paper has no readable attachment (excluded in active project)."
                : "Target paper has no readable attachment."
            return (toolError(tool: ToolName.readPaperPages, error: message), true)
        }

        let startIndex = startPageValue - 1
        let endIndex = endPageValue - 1
        var extractedText = ""
        var extractionSource = "pdf_text"

        if let fileStorageService,
           let pdfTextExtractionService,
           let fileURL = try? fileStorageService.resolve(relativePath: attachment.relativePath),
           FileManager.default.isReadableFile(atPath: fileURL.path) {
            extractedText = (try? await pdfTextExtractionService.text(
                from: fileURL,
                pageRange: startIndex...endIndex,
                maxCharacters: Limits.maxPageReadCharacters
            )) ?? ""
        }

        if extractedText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
           let paperTextIndexRepository {
            let allChunks = (try? await paperTextIndexRepository.chunks(paperID: targetPaperID, attachmentID: attachment.id)) ?? []
            let matching = allChunks.filter { $0.pageEnd >= startIndex && $0.pageStart <= endIndex }
            extractedText = String(matching.map(\.text).joined(separator: "\n\n").prefix(Limits.maxPageReadCharacters))
            extractionSource = "indexed_chunks"
        }

        let payload = ReadPaperPagesPayload(
            schemaVersion: ToolPayload.schemaVersion,
            tool: ToolName.readPaperPages,
            paperID: targetPaperID,
            paperTitle: paper?.title ?? "论文",
            attachmentID: attachment.id,
            sourceFileName: attachment.fileName,
            startPage: startPageValue,
            endPage: endPageValue,
            pageStart: startIndex,
            pageEnd: endIndex,
            source: extractionSource,
            text: extractedText
        )
        return (encode(payload), false)
    }

    private func getPaperNotesAndAnnotations(arguments: [String: LLMJSONValue], context: LLMToolExecutionContext) async throws -> (content: String, isError: Bool) {
        if let unexpected = unexpectedKeys(arguments: arguments, allowedKeys: Set(["paper_id", "note_id"])) {
            return (toolError(tool: ToolName.getPaperNotesAndAnnotations, error: "Unexpected argument: \(unexpected)."), true)
        }

        let policy = try await exclusionPolicy(for: context)
        let requestedPaperID = arguments["paper_id"]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines)
        let targetPaperID = try await resolveAllowedPaperID(requestedPaperID: requestedPaperID, context: context)
        if let requestedPaperID, !requestedPaperID.isEmpty, targetPaperID == nil {
            return (toolError(tool: ToolName.getPaperNotesAndAnnotations, error: "Requested paper is excluded or not in current context."), true)
        }

        var annotationsPayload: [AnnotationSummaryPayload] = []
        var notesPayload: [NoteSummaryPayload] = []

        if let targetPaperID {
            if let paperAnnotationRepository {
                let items = (try? await paperAnnotationRepository.list(paperID: targetPaperID, attachmentID: nil)) ?? []
                let visibleItems = items.filter { !policy.excludes(paperID: $0.paperID, attachmentID: $0.attachmentID) }
                annotationsPayload = visibleItems.prefix(30).map { item in
                    AnnotationSummaryPayload(
                        id: item.id,
                        kind: item.kind.rawValue,
                        page: item.pageIndex + 1,
                        color: item.color.rawValue,
                        quote: String(item.quote.prefix(320)),
                        comment: String(item.comment.prefix(320))
                    )
                }
            }
            if let paperNoteRepository, !policy.excludes(paperID: targetPaperID, attachmentID: nil) {
                let notes = (try? await paperNoteRepository.list(paperID: targetPaperID)) ?? []
                let specificNoteID = arguments["note_id"]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines)
                for note in notes.prefix(10) {
                    var content: String? = nil
                    if let paperNoteStorage {
                        let shouldLoadFull = specificNoteID == note.id || (specificNoteID == nil && notes.count == 1)
                        if shouldLoadFull, let raw = try? paperNoteStorage.read(relativePath: note.relativePath) {
                            content = String(raw.prefix(Limits.maxNoteCharacters))
                        }
                    }
                    notesPayload.append(NoteSummaryPayload(
                        noteID: note.id,
                        title: note.title,
                        updatedAt: note.updatedAt.ISO8601Format(),
                        content: content
                    ))
                }
            }
        }

        var projectNoteExcerpt: String? = nil
        if !policy.hasExclusions,
           let projectID = context.projectID ?? context.session.projectID,
           let projectNoteRepository,
           let projectNoteStorage,
           let pNote = try? await projectNoteRepository.find(projectID: projectID),
           let raw = try? projectNoteStorage.read(relativePath: pNote.relativePath) {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                projectNoteExcerpt = String(trimmed.prefix(Limits.maxNoteCharacters))
            }
        }

        let payload = NotesAndAnnotationsPayload(
            schemaVersion: ToolPayload.schemaVersion,
            tool: ToolName.getPaperNotesAndAnnotations,
            paperID: targetPaperID,
            annotations: annotationsPayload,
            notes: notesPayload,
            projectNoteContent: projectNoteExcerpt
        )
        return (encode(payload), false)
    }

    private func searchLibraryPapers(
        arguments: [String: LLMJSONValue],
        context: LLMToolExecutionContext
    ) async throws -> (content: String, isError: Bool) {
        if let unexpected = unexpectedKeys(arguments: arguments, allowedKeys: Set(["query", "limit"])) {
            return (toolError(tool: ToolName.searchLibraryPapers, error: "Unexpected argument: \(unexpected)."), true)
        }
        guard let paperRepository else {
            return (toolError(tool: ToolName.searchLibraryPapers, error: "Paper repository is not available."), true)
        }
        guard let rawQuery = arguments["query"]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines),
              !rawQuery.isEmpty else {
            return (toolError(tool: ToolName.searchLibraryPapers, error: "query is required."), true)
        }
        let limit: Int
        if let limitValue = arguments["limit"], limitValue != .null {
            guard let parsedLimit = limitValue.intValue, (1...Limits.maxResultCount).contains(parsedLimit) else {
                return (toolError(tool: ToolName.searchLibraryPapers, error: "limit must be an integer between 1 and \(Limits.maxResultCount)."), true)
            }
            limit = parsedLimit
        } else {
            limit = 6
        }

        let policy = try await exclusionPolicy(for: context)
        let allPapers = try await paperRepository.list()
        let memberIDs: Set<String>?
        if context.session.sessionScope == .project {
            guard let id = context.session.projectID, context.projectID == nil || context.projectID == id else {
                return (toolError(tool: ToolName.searchLibraryPapers, error: "缺少有效的项目。"), true)
            }
            memberIDs = Set(try await buildProjectContextUseCase.memberPaperIDs(projectID: id))
        } else {
            memberIDs = nil
        }
        var visiblePapers: [Paper] = []
        var scopes: [PaperTextSearchScope] = []
        for paper in allPapers {
            if let memberIDs, !memberIDs.contains(paper.id) { continue }
            if policy.excludes(paperID: paper.id, attachmentID: nil) {
                continue
            }
            let mainAttachmentID: String?
            if let existingMainID = paper.mainAttachmentID {
                mainAttachmentID = existingMainID
            } else if let att = try? await attachmentRepository?.mainAttachment(for: paper) {
                mainAttachmentID = att.id
            } else {
                mainAttachmentID = nil
            }
            if let mainAttachmentID, policy.excludes(paperID: paper.id, attachmentID: mainAttachmentID) {
                continue
            }
            visiblePapers.append(paper)
            if let mainAttachmentID {
                scopes.append(PaperTextSearchScope(paperID: paper.id, attachmentID: mainAttachmentID))
            }
        }

        let lowered = rawQuery.lowercased()
        var matchedSnippetsByPaperID: [String: String] = [:]

        if let paperTextIndexRepository, !scopes.isEmpty {
            let terms = rawQuery
                .components(separatedBy: .whitespacesAndNewlines)
                .map { $0.trimmingCharacters(in: .punctuationCharacters) }
                .filter { !$0.isEmpty }
            let hits = (try? await paperTextIndexRepository.searchChunks(
                scopes: scopes,
                query: rawQuery,
                terms: terms,
                limit: 30
            )) ?? []
            for hit in hits where hit.score > ContextRetrievalPolicy.defaultMinimumPrefetchScore && matchedSnippetsByPaperID[hit.chunk.paperID] == nil {
                matchedSnippetsByPaperID[hit.chunk.paperID] = "p.\(hit.chunk.pageStart + 1): \(String(hit.chunk.text.prefix(240)))"
            }
        }

        var scored: [(score: Int, paper: Paper, snippet: String?)] = []
        for paper in visiblePapers {
            var score = 0
            if paper.title.lowercased().contains(lowered) { score += 4 }
            if paper.authors.contains(where: { $0.lowercased().contains(lowered) }) { score += 3 }
            if paper.tags.contains(where: { $0.lowercased().contains(lowered) }) { score += 2 }
            if paper.venue?.lowercased().contains(lowered) == true { score += 2 }
            if paper.abstract?.lowercased().contains(lowered) == true { score += 2 }
            if paper.year.map(String.init)?.contains(lowered) == true { score += 1 }
            let snippet = matchedSnippetsByPaperID[paper.id]
            if snippet != nil { score += 2 }
            if score > 0 {
                scored.append((score, paper, snippet))
            }
        }

        scored.sort {
            if $0.score != $1.score { return $0.score > $1.score }
            return $0.paper.updatedAt > $1.paper.updatedAt
        }

        let payload = SearchLibraryPapersPayload(
            schemaVersion: ToolPayload.schemaVersion,
            tool: ToolName.searchLibraryPapers,
            query: rawQuery,
            papers: scored.prefix(limit).map { entry in
                LibraryPaperHitPayload(
                    paperID: entry.paper.id,
                    title: entry.paper.title,
                    authors: entry.paper.authors,
                    year: entry.paper.year,
                    venue: entry.paper.venue,
                    tags: entry.paper.tags,
                    readingStatus: entry.paper.readingStatus.displayName,
                    matchedSnippet: entry.snippet
                )
            }
        )
        return (encode(payload), false)
    }

    private func analyzeCurrentVisual(arguments: [String: LLMJSONValue], context: LLMToolExecutionContext) async throws -> (content: String, isError: Bool) {
        if let unexpected = unexpectedKeys(arguments: arguments, allowedKeys: Set(["question"])) {
            return (toolError(tool: ToolName.analyzeCurrentVisual, error: "Unexpected argument: \(unexpected)."), true)
        }
        guard let mcpService else {
            return (toolError(tool: ToolName.analyzeCurrentVisual, error: "No MCP service is configured."), true)
        }
        let rawQuestion = arguments["question"]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard arguments["question"]?.stringValue != nil else {
            return (toolError(tool: ToolName.analyzeCurrentVisual, error: "question must be a string."), true)
        }
        guard !rawQuestion.isEmpty else {
            return (toolError(tool: ToolName.analyzeCurrentVisual, error: "question is required."), true)
        }
        guard rawQuestion.count <= Limits.maxVisualQuestionCharacters else {
            return (toolError(tool: ToolName.analyzeCurrentVisual, error: "question is too long."), true)
        }
        guard let visionToolName = await mcpService.preferredToolName(capability: .vision) else {
            return (toolError(tool: ToolName.analyzeCurrentVisual, error: "No active vision MCP tool is configured."), true)
        }

        let asset: PreparedVisualContextAsset
        let shouldReleaseAsset: Bool
        if let attachedAsset = resolveLatestAttachedImage(from: context.userAttachments) {
            asset = attachedAsset
            shouldReleaseAsset = false
        } else {
            guard let visualContextProvider else {
                return (toolError(tool: ToolName.analyzeCurrentVisual, error: "No visual context provider is configured."), true)
            }
            let currentPaperID = context.currentPaperID
            let policy = try await exclusionPolicy(for: context)
            guard !currentPaperID.isEmpty,
                  !policy.excludes(paperID: currentPaperID, attachmentID: context.currentAttachmentID),
                  try await resolveAllowedPaperID(requestedPaperID: currentPaperID, context: context) != nil else {
                return (toolError(tool: ToolName.analyzeCurrentVisual, error: "当前为项目级对话，未附带图片且未打开具体论文页面，无法执行视觉分析。"), true)
            }
            asset = try await visualContextProvider.prepareCurrentVisual(
                paperID: currentPaperID,
                attachmentID: context.currentAttachmentID,
                currentPage: context.currentPage
            )
            shouldReleaseAsset = true
        }
        defer {
            if shouldReleaseAsset, let visualContextProvider {
                Task {
                    await visualContextProvider.release(asset: asset)
                }
            }
        }

        let visionTools = await mcpService.activeTools(capability: .vision)
        let targetTool = visionTools.first { $0.name == visionToolName }
        let mappedArgs = buildAdaptiveVisionArguments(
            schema: targetTool?.parameters,
            asset: asset,
            question: rawQuestion
        )

        let result = try await mcpService.executeTool(
            name: visionToolName,
            arguments: mappedArgs,
            capability: .vision
        )
        let payload = VisualAnalysisPayload(
            schemaVersion: ToolPayload.schemaVersion,
            tool: ToolName.analyzeCurrentVisual,
            source: asset.source,
            mimeType: asset.mimeType,
            result: result.content,
            isError: result.isError
        )
        return (encode(payload), result.isError)
    }

    private func buildAdaptiveVisionArguments(
        schema: LLMJSONValue?,
        asset: PreparedVisualContextAsset,
        question: String
    ) -> [String: LLMJSONValue] {
        guard let properties = schema?.objectValue?["properties"]?.objectValue, !properties.isEmpty else {
            return [
                "image_path": .string(asset.filePath),
                "mime_type": .string(asset.mimeType),
                "prompt": .string(question),
                "source": .string(asset.source)
            ]
        }

        var args: [String: LLMJSONValue] = [:]
        let pathKeys = ["image_path", "imagePath", "file_path", "filePath", "path", "image"]
        let base64Keys = ["image_base64", "imageBase64", "base64", "image_data", "data"]
        let promptKeys = ["prompt", "question", "query", "text", "instruction"]
        let mimeKeys = ["mime_type", "mimeType"]

        for key in pathKeys where properties[key] != nil {
            args[key] = .string(asset.filePath)
            break
        }
        if let matchedBase64Key = base64Keys.first(where: { properties[$0] != nil }),
           let data = try? Data(contentsOf: URL(fileURLWithPath: asset.filePath)),
           !data.isEmpty {
            args[matchedBase64Key] = .string(data.base64EncodedString())
        }
        for key in promptKeys where properties[key] != nil {
            args[key] = .string(question)
            break
        }
        for key in mimeKeys where properties[key] != nil {
            args[key] = .string(asset.mimeType)
            break
        }
        if properties["source"] != nil {
            args["source"] = .string(asset.source)
        }
        return args
    }

    private func projectOutline(arguments: [String: LLMJSONValue], context: LLMToolExecutionContext) async throws -> (content: String, isError: Bool) {
        if let unexpected = unexpectedKeys(arguments: arguments, allowedKeys: Set<String>()) {
            return (toolError(tool: ToolName.getProjectOutline, error: "Unexpected argument: \(unexpected)."), true)
        }
        guard let projectID = context.projectID ?? context.session.projectID else {
            return (toolError(tool: ToolName.getProjectOutline, error: "No active project for this chat."), true)
        }

        let snapshot = try await buildProjectContextUseCase.execute(
            projectID: projectID,
            currentPaperID: context.currentPaperID,
            maxRelatedPapers: nil
        )
        let payload = ProjectContextPayload(
            schemaVersion: ToolPayload.schemaVersion,
            tool: ToolName.getProjectOutline,
            projectID: snapshot.project.id,
            name: snapshot.project.name,
            description: snapshot.project.description,
            papers: snapshot.papers.map { item in
                ProjectPaperPayload(
                    paperID: item.paper.id,
                    title: item.paper.title,
                    role: item.role.rawValue,
                    snippet: item.snippet.map { String($0.prefix(Limits.maxProjectSnippetCharacters)) }
                )
            }
        )
        return (encode(payload), false)
    }

    private func exclusionPolicy(for context: LLMToolExecutionContext) async throws -> ProjectSourceExclusionPolicy {
        let effectiveProjectID = context.projectID ?? context.session.projectID
        return try await ProjectSourceExclusionPolicy.load(
            projectID: effectiveProjectID,
            from: sourcePreferenceRepository
        )
    }

    private func isPaperAccessible(_ paperID: String, policy: ProjectSourceExclusionPolicy) async -> Bool {
        guard policy.hasExclusions else {
            return true
        }
        if let attachmentRepository {
            let attachments = (try? await attachmentRepository.attachments(for: paperID)) ?? []
            if !attachments.isEmpty {
                return attachments.contains { !policy.excludes(paperID: paperID, attachmentID: $0.id) }
            }
        }
        return !policy.excludes(paperID: paperID, attachmentID: nil)
    }

    private func resolveAllowedPaperID(requestedPaperID: String?, context: LLMToolExecutionContext) async throws -> String? {
        let current = context.currentPaperID.trimmingCharacters(in: .whitespacesAndNewlines)
        let target = requestedPaperID?.trimmingCharacters(in: .whitespacesAndNewlines)
        let selected = target.flatMap { $0.isEmpty ? nil : $0 } ?? current
        let policy = try await exclusionPolicy(for: context)
        if context.session.sessionScope == .paper, !selected.isEmpty, selected == current {
            return await isPaperAccessible(selected, policy: policy) ? selected : nil
        }
        guard let projectID = context.projectID ?? context.session.projectID else { return nil }
        let members = try await buildProjectContextUseCase.memberPaperIDs(projectID: projectID)
        if !selected.isEmpty {
            guard members.contains(selected), await isPaperAccessible(selected, policy: policy) else { return nil }
            return selected
        }
        for id in members where await isPaperAccessible(id, policy: policy) { return id }
        return nil
    }

    private func sourcePaperIDs(scope: String, context: LLMToolExecutionContext) async throws -> [String] {
        if scope != "project" {
            guard !context.currentPaperID.isEmpty,
                  let id = try await resolveAllowedPaperID(requestedPaperID: context.currentPaperID, context: context) else { return [] }
            return [id]
        }
        guard let projectID = context.projectID ?? context.session.projectID else { return [] }
        let policy = try await exclusionPolicy(for: context)
        var ids = try await buildProjectContextUseCase.memberPaperIDs(projectID: projectID)
        if context.session.sessionScope == .paper, !context.currentPaperID.isEmpty, !ids.contains(context.currentPaperID) {
            ids.insert(context.currentPaperID, at: 0)
        }
        guard policy.hasExclusions else { return ids }
        var allowed: [String] = []
        for id in ids where await isPaperAccessible(id, policy: policy) { allowed.append(id) }
        return allowed
    }

    private func pageLabel(start: Int, end: Int) -> String {
        if start == end {
            return "第 \(start + 1) 页"
        }
        return "第 \(start + 1)-\(end + 1) 页"
    }

    private func encode<T: Encodable>(_ payload: T) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        guard let data = try? encoder.encode(payload),
              let text = String(data: data, encoding: .utf8) else {
            return #"{"schemaVersion":"paper-reader.tool.v1","error":"Unable to encode tool result."}"#
        }
        return text
    }

    private func unexpectedKeys(arguments: [String: LLMJSONValue], allowedKeys: Set<String>) -> String? {
        arguments.keys.sorted().first { !allowedKeys.contains($0) }
    }

    private func resolveLatestAttachedImage(from attachments: [ChatMessageAttachment]) -> PreparedVisualContextAsset? {
        guard let fileStorageService else {
            return nil
        }
        for attachment in attachments.reversed() where attachment.kind == .image {
            guard let fileURL = try? fileStorageService.resolve(relativePath: attachment.relativePath),
                  FileManager.default.isReadableFile(atPath: fileURL.path) else {
                continue
            }
            let source = attachment.sourceLabel?.trimmingCharacters(in: .whitespacesAndNewlines)
            return PreparedVisualContextAsset(
                id: attachment.id,
                filePath: fileURL.path,
                mimeType: attachment.mimeType,
                source: (source?.isEmpty == false ? source! : "chat_image_attachment")
            )
        }
        return nil
    }

    private func toolError(tool: String, error: String) -> String {
        encode(ToolErrorPayload(
            schemaVersion: ToolPayload.schemaVersion,
            tool: tool,
            error: error
        ))
    }
}

private enum ToolPayload {
    static let schemaVersion = "paper-reader.tool.v1"
}

private struct ToolErrorPayload: Encodable {
    let schemaVersion: String
    let tool: String
    let error: String
}

private struct SearchPaperTextPayload: Encodable {
    let schemaVersion: String
    let tool: String
    let query: String
    let scope: String
    let requestedPage: Int?
    let results: [SearchPaperTextResultPayload]
}

private struct SearchPaperTextResultPayload: Encodable {
    let rank: Int
    let paperID: String
    let attachmentID: String?
    let title: String
    let sourceKind: String
    let sourceFileName: String?
    let sectionKey: String?
    let sectionTitle: String?
    let chunkIndex: Int
    let pageLabel: String
    let pageStart: Int
    let pageEnd: Int
    let score: Double
    let text: String
}

private struct PaperOutlinePayload: Encodable {
    let schemaVersion: String
    let tool: String
    let paperID: String
    let title: String
    let authors: [String]
    let year: Int?
    let venue: String?
    let doi: String?
    let abstract: String?
    let attachments: [PaperOutlineAttachmentPayload]
    let sections: [PaperOutlineSectionPayload]
}

private struct PaperOutlineAttachmentPayload: Encodable {
    let attachmentID: String
    let fileName: String
    let role: String
}

private struct PaperOutlineSectionPayload: Encodable {
    let title: String
    let level: Int
    let pageStart: Int
    let pageEnd: Int
}

private struct ReadPaperPagesPayload: Encodable {
    let schemaVersion: String
    let tool: String
    let paperID: String
    let paperTitle: String
    let attachmentID: String
    let sourceFileName: String
    let startPage: Int
    let endPage: Int
    let pageStart: Int
    let pageEnd: Int
    let source: String
    let text: String
}

private struct NotesAndAnnotationsPayload: Encodable {
    let schemaVersion: String
    let tool: String
    let paperID: String?
    let annotations: [AnnotationSummaryPayload]
    let notes: [NoteSummaryPayload]
    let projectNoteContent: String?
}

private struct AnnotationSummaryPayload: Encodable {
    let id: String
    let kind: String
    let page: Int
    let color: String
    let quote: String
    let comment: String
}

private struct NoteSummaryPayload: Encodable {
    let noteID: String
    let title: String
    let updatedAt: String
    let content: String?
}

private struct SearchLibraryPapersPayload: Encodable {
    let schemaVersion: String
    let tool: String
    let query: String
    let papers: [LibraryPaperHitPayload]
}

private struct LibraryPaperHitPayload: Encodable {
    let paperID: String
    let title: String
    let authors: [String]
    let year: Int?
    let venue: String?
    let tags: [String]
    let readingStatus: String
    let matchedSnippet: String?
}

private struct ProjectContextPayload: Encodable {
    let schemaVersion: String
    let tool: String
    let projectID: String
    let name: String
    let description: String?
    let papers: [ProjectPaperPayload]
}

private struct ProjectPaperPayload: Encodable {
    let paperID: String
    let title: String
    let role: String
    let snippet: String?
}

private struct VisualAnalysisPayload: Encodable {
    let schemaVersion: String
    let tool: String
    let source: String
    let mimeType: String
    let result: String
    let isError: Bool
}
