//
//  DefaultLLMToolExecutor.swift
//  PaperReaderCore
//
//  作用：调度并执行对话期间的内置学术工具（全文检索、项目提纲、视觉截图分析）与外部 MCP 工具。
//  运行：在 SendChatMessageUseCase 与 GeneratePaperNoteWithSkillUseCase 的工具循环中按模型 tool_call 触发。
//  输入：工具名称、JSON 参数字典、当前阅读上下文与所属 MCPServer 能力过滤。
//  输出：包含原始 call.id 透传的 LLMToolResult 文本响应。
//  注意事项：内置工具失败或缺少 MCP 视觉工具时会返回结构化错误文本而非中断会话。
//

import Foundation

public struct DefaultLLMToolExecutor: LLMToolExecutor {
    private enum ToolName {
        static let searchPaperText = "search_paper_text"
        static let getProjectOutline = "get_project_outline"
        static let analyzeCurrentVisual = "analyze_current_visual"
    }

    private enum Limits {
        static let maxQueryCharacters = 500
        static let maxResultCount = 8
        static let maxChunkCharacters = 2_800
        static let maxProjectSnippetCharacters = 1_200
        static let maxVisualQuestionCharacters = 1_000
    }

    private let retrievePaperTextChunksUseCase: RetrievePaperTextChunksUseCase
    private let buildProjectContextUseCase: BuildProjectContextUseCase
    private let mcpService: MCPService?
    private let visualContextProvider: VisualContextProvider?
    private let fileStorageService: FileStorageService?

    public init(
        retrievePaperTextChunksUseCase: RetrievePaperTextChunksUseCase,
        buildProjectContextUseCase: BuildProjectContextUseCase,
        mcpService: MCPService? = nil,
        visualContextProvider: VisualContextProvider? = nil,
        fileStorageService: FileStorageService? = nil
    ) {
        self.retrievePaperTextChunksUseCase = retrievePaperTextChunksUseCase
        self.buildProjectContextUseCase = buildProjectContextUseCase
        self.mcpService = mcpService
        self.visualContextProvider = visualContextProvider
        self.fileStorageService = fileStorageService
    }

    public func getTools() async -> [LLMTool] {
        var staticTools = [
            LLMTool(
                name: ToolName.searchPaperText,
                description: "Search indexed text from the current paper, or from papers in the current project when scope is project. Returns short excerpts only.",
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
                ])
            ),
            LLMTool(
                name: ToolName.getProjectOutline,
                description: "Read the active project's name, description, and paper list. Does not expose project notes, file paths, or arbitrary files.",
                parameters: .object([
                    "type": .string("object"),
                    "additionalProperties": .bool(false),
                    "properties": .object([:]),
                    "required": .array([])
                ])
            )
        ]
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
                ])
            ))
        }
        let dynamicTools: [LLMTool]
        if let mcpService {
            dynamicTools = await mcpService.activeTools(capability: .generic)
        } else {
            dynamicTools = []
        }
        return staticTools + dynamicTools
    }

    public func execute(call: LLMToolCall, context: LLMToolExecutionContext) async throws -> LLMToolResult {
        switch call.name {
        case ToolName.searchPaperText:
            let result = try await searchPaperText(arguments: call.arguments, context: context)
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
            let content = encode(ToolErrorPayload(
                schemaVersion: ToolPayload.schemaVersion,
                tool: call.name,
                error: "Unknown tool."
            ))
            return LLMToolResult(toolCallID: call.id, toolName: call.name, content: content, isError: true)
        }
    }

    private func searchPaperText(arguments: [String: LLMJSONValue], context: LLMToolExecutionContext) async throws -> (content: String, isError: Bool) {
        let allowedKeys = Set(["query", "scope", "limit", "page"])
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

        let rawScope = arguments["scope"]?.stringValue ?? "current"
        guard rawScope == "current" || rawScope == "project" else {
            return (toolError(tool: ToolName.searchPaperText, error: "scope must be current or project."), true)
        }
        let isProjectSession = context.session.sessionScope == .project
            || context.session.paperID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let scope = (rawScope == "current" && isProjectSession) ? "project" : rawScope
        guard scope != "project" || context.projectID != nil else {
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

        let paperIDs = try await sourcePaperIDs(scope: scope, context: context)
        let results = try await retrievePaperTextChunksUseCase.execute(
            paperIDs: paperIDs,
            query: query,
            limit: limit,
            projectID: context.projectID,
            requestedPageIndex: requestedPageIndex
        )
        let nonFallbackResults = results.filter { $0.score > ContextRetrievalPolicy.defaultMinimumPrefetchScore }
        let payload = SearchPaperTextPayload(
            schemaVersion: ToolPayload.schemaVersion,
            tool: ToolName.searchPaperText,
            query: query,
            scope: scope,
            requestedPage: requestedPageIndex.map { $0 + 1 },
            results: nonFallbackResults.enumerated().map { offset, result in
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
            let currentPaperID = context.session.paperID.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !currentPaperID.isEmpty, context.session.sessionScope != .project else {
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
        let result = try await mcpService.executeTool(
            name: visionToolName,
            arguments: [
                "image_path": .string(asset.filePath),
                "mime_type": .string(asset.mimeType),
                "prompt": .string(rawQuestion),
                "source": .string(asset.source)
            ],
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

    private func projectOutline(arguments: [String: LLMJSONValue], context: LLMToolExecutionContext) async throws -> (content: String, isError: Bool) {
        if let unexpected = unexpectedKeys(arguments: arguments, allowedKeys: Set<String>()) {
            return (toolError(tool: ToolName.getProjectOutline, error: "Unexpected argument: \(unexpected)."), true)
        }
        guard let projectID = context.projectID else {
            return (toolError(tool: ToolName.getProjectOutline, error: "No active project for this chat."), true)
        }

        let snapshot = try await buildProjectContextUseCase.execute(
            projectID: projectID,
            currentPaperID: context.session.paperID,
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

    private func sourcePaperIDs(scope: String, context: LLMToolExecutionContext) async throws -> [String] {
        let currentPaperID = context.session.paperID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard scope == "project", let projectID = context.projectID else {
            return currentPaperID.isEmpty ? [] : [currentPaperID]
        }

        let snapshot = try await buildProjectContextUseCase.execute(
            projectID: projectID,
            currentPaperID: currentPaperID,
            maxRelatedPapers: nil
        )
        let ids = (currentPaperID.isEmpty ? [] : [currentPaperID]) + snapshot.papers.map { $0.paper.id }
        return Array(NSOrderedSet(array: ids).compactMap { $0 as? String })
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
