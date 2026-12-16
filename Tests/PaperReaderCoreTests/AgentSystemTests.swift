//
//  AgentSystemTests.swift
//  PaperReaderCoreTests
//
//  作用：全面测试 Agent 子系统的 Schema 规范化、LLM 工具调用与流式增量拼装、MCP 安全策略与客户端传输（Streamable HTTP / Legacy SSE）、多服务器路由、内置阅读工具、Skill/MCP 用例与向后兼容反序列化。
//  运行：在完整 Xcode 环境下通过 `swift test --filter AgentSystemTests` 运行（无 Xcode 的命令行工具链下由 PaperReaderSmokeTests 执行对应校验）。
//  输入：由 AgentStubURLProtocol 拦截返回的模拟 HTTP/SSE 响应、临时 SQLite 仓库及内存 Mock 网关/提供者。
//  输出：断言各协议兼容护栏、工具循环、视觉参数映射与安全策略均符合预期。
//  注意事项：不依赖外部真实 MCP 进程或真实外网接口；所有凭据与持久化均局限于临时目录与内存存根。
//

import Foundation
@testable import PaperReaderCore

#if canImport(XCTest)
import XCTest

final class AgentSystemTests: XCTestCase {
    override func tearDown() {
        AgentStubURLProtocol.handler = nil
        AgentLegacySSEStubURLProtocol.reset()
        super.tearDown()
    }

    func testLLMToolSchemaNormalizerAndStrictCompatibility() throws {
        let emptyNormalized = LLMToolSchemaNormalizer.normalizedObjectSchema(.object(["type": .string("object")]))
        XCTAssertEqual(emptyNormalized.objectValue?["type"], .string("object"))
        XCTAssertNotNil(emptyNormalized.objectValue?["properties"]?.objectValue)

        let strictSchema = LLMJSONValue.object([
            "type": .string("object"),
            "properties": .object(["query": .object(["type": .string("string")])]),
            "required": .array([.string("query")]),
            "additionalProperties": .bool(false)
        ])
        let looseSchema = LLMJSONValue.object([
            "type": .string("object"),
            "properties": .object([
                "query": .object(["type": .string("string")]),
                "limit": .object(["type": .string("integer")])
            ]),
            "required": .array([.string("query")]),
            "additionalProperties": .bool(false)
        ])
        let unionSchema = LLMJSONValue.object([
            "oneOf": .array([.object(["type": .string("string")]), .object(["type": .string("null")])]),
            "$schema": .string("https://json-schema.org/draft/2020-12/schema"),
            "additionalProperties": .bool(false),
            "default": .string("fallback")
        ])

        XCTAssertTrue(LLMToolSchemaNormalizer.isOpenAIStrictCompatible(strictSchema))
        XCTAssertFalse(LLMToolSchemaNormalizer.isOpenAIStrictCompatible(looseSchema))
        XCTAssertFalse(LLMToolSchemaNormalizer.isOpenAIStrictCompatible(unionSchema))

        let geminiSanitized = LLMToolSchemaNormalizer.sanitizedGeminiSchema(unionSchema).objectValue
        XCTAssertNil(geminiSanitized?["$schema"])
        XCTAssertNil(geminiSanitized?["additionalProperties"])
        XCTAssertNil(geminiSanitized?["default"])

        XCTAssertTrue(LLMToolSchemaNormalizer.isValidLLMToolName("srv_tool-v1"))
        XCTAssertFalse(LLMToolSchemaNormalizer.isValidLLMToolName("srv.tool:v1"))
        let sanitizedName = LLMToolSchemaNormalizer.sanitizedToolName(serverSlug: "bad server", toolName: "bad tool!@#")
        XCTAssertTrue(LLMToolSchemaNormalizer.isValidLLMToolName(sanitizedName))
    }

    func testLLMProvidersHandleLooseMCPToolsEmptyToolContentAndStreamingDeltas() async throws {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [AgentStubURLProtocol.self]
        let session = URLSession(configuration: config)

        let looseTool = LLMTool(
            name: "loose_mcp_tool",
            description: "Loose MCP tool",
            parameters: .object([
                "type": .string("object"),
                "properties": .object([
                    "query": .object(["type": .string("string")]),
                    "limit": .object(["type": .string("integer")])
                ]),
                "required": .array([.string("query")])
            ])
        )

        // OpenAI Responses API: 自动 strict=false 与流式增量拼装
        AgentStubURLProtocol.handler = { request in
            let body = try agentRequestBodyData(from: request)
            let json = try XCTUnwrap(JSONSerialization.jsonObject(with: body) as? [String: Any])
            let tools = try XCTUnwrap(json["tools"] as? [[String: Any]])
            XCTAssertEqual(tools.first?["strict"] as? Bool, false)
            let sse = """
            event: response.output_item.added
            data: {"type":"response.output_item.added","output_index":0,"item":{"type":"function_call","id":"fc_1","call_id":"call_oai_1","name":"loose_mcp_tool"}}

            event: response.function_call_arguments.delta
            data: {"type":"response.function_call_arguments.delta","output_index":0,"delta":"{\\"query\\":\\"att"}

            event: response.function_call_arguments.delta
            data: {"type":"response.function_call_arguments.delta","output_index":0,"delta":"ention\\"}"}

            event: response.output_item.done
            data: {"type":"response.output_item.done","output_index":0,"item":{"type":"function_call","id":"fc_1","call_id":"call_oai_1","name":"loose_mcp_tool","arguments":"{\\"query\\":\\"attention\\"}"}}

            event: response.completed
            data: {"type":"response.completed","response":{"id":"resp_1","status":"completed","output":[{"type":"function_call","call_id":"call_oai_1","name":"loose_mcp_tool","arguments":"{\\"query\\":\\"attention\\"}"}]}}

            """
            let resp = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: ["Content-Type": "text/event-stream"])!
            return (resp, Data(sse.utf8))
        }
        let openAI = OpenAILLMProvider(baseURL: URL(string: "https://oai.test/v1")!, apiKey: "k", urlSession: session)
        var openAIResult: LLMResponse?
        for try await ev in try await openAI.stream(request: LLMRequest(
            model: "gpt-4.1",
            messages: [LLMMessage(role: .user, content: "hi")],
            tools: [looseTool]
        )) {
            if case .completed(let r) = ev { openAIResult = r }
        }
        XCTAssertEqual(openAIResult?.toolCalls.first?.id, "call_oai_1")
        XCTAssertEqual(openAIResult?.toolCalls.first?.arguments["query"]?.stringValue, "attention")

        // Qwen / DeepSeek / MiniMax: 空 tool 结果占位符与缺省 index/id 分槽拼装
        let toolMessages: [LLMMessage] = [
            LLMMessage(role: .user, content: "q"),
            LLMMessage(role: .assistant, content: "", toolCalls: [LLMToolCall(id: "c0", name: "t0", arguments: [:])]),
            LLMMessage(role: .tool, content: "", toolCallID: "c0", toolName: "t0")
        ]
        for providerName in ["qwen", "deepseek", "minimax"] {
            AgentStubURLProtocol.handler = { request in
                let body = try agentRequestBodyData(from: request)
                let json = try XCTUnwrap(JSONSerialization.jsonObject(with: body) as? [String: Any])
                let messages = try XCTUnwrap(json["messages"] as? [[String: Any]])
                let toolMsg = try XCTUnwrap(messages.first(where: { ($0["role"] as? String) == "tool" }))
                XCTAssertEqual(toolMsg["content"] as? String, "(empty)")
                let sse = """
                data: {"choices":[{"delta":{"tool_calls":[{"id":"","function":{"name":"t1","arguments":"{\\"a\\":"}}]}}]}

                data: {"choices":[{"delta":{"tool_calls":[{"id":"call_second","function":{"name":"t2","arguments":"{\\"b\\":2}"}}]},"finish_reason":"tool_calls"}]}

                data: {"choices":[{"delta":{"tool_calls":[{"index":0,"id":"","function":{"arguments":"1}"}}]},"finish_reason":"tool_calls"}]}

                data: [DONE]

                """
                let resp = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: ["Content-Type": "text/event-stream"])!
                return (resp, Data(sse.utf8))
            }
            let req = LLMRequest(model: "m", messages: toolMessages, tools: [looseTool])
            let stream: LLMStream
            switch providerName {
            case "deepseek":
                stream = try await DeepSeekLLMProvider(baseURL: URL(string: "https://ds.test/v1")!, apiKey: "k", urlSession: session).stream(request: req)
            case "minimax":
                stream = try await MiniMaxLLMProvider(baseURL: URL(string: "https://mm.test/v1")!, apiKey: "k", urlSession: session).stream(request: req)
            default:
                stream = try await QwenLLMProvider(baseURL: URL(string: "https://qw.test/v1")!, apiKey: "k", urlSession: session).stream(request: req)
            }
            var completed: LLMResponse?
            for try await ev in stream {
                if case .completed(let r) = ev { completed = r }
            }
            XCTAssertEqual(completed?.toolCalls.count, 2)
            XCTAssertEqual(completed?.toolCalls.first?.arguments["a"]?.intValue, 1)
            XCTAssertEqual(completed?.toolCalls.last?.id, "call_second")
        }

        // Gemini: 清理不支持的 schema 关键字
        AgentStubURLProtocol.handler = { request in
            let bodyText = String(data: try agentRequestBodyData(from: request), encoding: .utf8) ?? ""
            XCTAssertFalse(bodyText.contains("additionalProperties"))
            XCTAssertFalse(bodyText.contains("$schema"))
            let resp = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: ["Content-Type": "application/json"])!
            return (resp, Data(#"{"candidates":[{"content":{"parts":[{"text":"ok"}]},"finishReason":"STOP"}]}"#.utf8))
        }
        let gemResp = try await GeminiLLMProvider(baseURL: URL(string: "https://gem.test/v1beta")!, apiKey: "k", urlSession: session).complete(
            request: LLMRequest(model: "gemini-2.5-flash", messages: [LLMMessage(role: .user, content: "hi")], tools: [looseTool])
        )
        XCTAssertEqual(gemResp.content, "ok")
    }

    func testMCPClientStreamableHTTP404RecoveryAndLegacySSEAndRouting() async throws {
        let now = Date()
        let parsed = try MCPServerSecurityPolicy.parseArguments(#"-y @scope/pkg --token "hello \"world\"" 'single' plain"#)
        XCTAssertEqual(parsed, ["-y", "@scope/pkg", "--token", #"hello "world""#, "single", "plain"])
        XCTAssertThrowsError(try MCPServerSecurityPolicy.validateForSave(
            MCPServer(id: "bad-sh", name: "Bad", transportType: .stdio, command: "bash", arguments: "-c id", isEnabled: true, createdAt: now, updatedAt: now)
        ))

        let sseCfg = MCPServer(id: "sse-1", name: "SSE", transportType: .sse, url: "https://sse.test/events", isEnabled: true, createdAt: now, updatedAt: now)
        XCTAssertNoThrow(try MCPServerSecurityPolicy.validateForEnable(sseCfg))

        let richText = MCPClient.extractToolResultText(from: [
            "content": .array([
                .object(["type": .string("text"), "text": .string("hello")]),
                .object(["type": .string("resource"), "resource": .object(["uri": .string("file:///a.txt"), "text": .string("res")])]),
                .object(["type": .string("resource_link"), "name": .string("Doc"), "uri": .string("https://doc.test")]),
                .object(["type": .string("image"), "mimeType": .string("image/png"), "data": .string("AAAA")])
            ])
        ])
        XCTAssertTrue(richText.contains("hello") && richText.contains("[Doc](https://doc.test)") && richText.contains("image/png"))

        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [AgentStubURLProtocol.self]
        let session = URLSession(configuration: config)
        var initCount = 0
        AgentStubURLProtocol.handler = { request in
            let body = try agentRequestBodyData(from: request)
            let reqObj = try XCTUnwrap(JSONSerialization.jsonObject(with: body) as? [String: Any])
            let method = reqObj["method"] as? String ?? ""
            let reqID = reqObj["id"] ?? 1
            if method == "initialize" {
                initCount += 1
                let sid = initCount == 1 ? "s1" : "s2"
                let resp = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: ["Content-Type": "application/json", "Mcp-Session-Id": sid])!
                return (resp, try JSONSerialization.data(withJSONObject: ["jsonrpc": "2.0", "id": reqID, "result": ["protocolVersion": "2025-03-26"]]))
            } else if method == "notifications/initialized" {
                return (HTTPURLResponse(url: request.url!, statusCode: 404, httpVersion: nil, headerFields: nil)!, Data())
            } else if method == "tools/list" {
                return (HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: ["Content-Type": "application/json"])!,
                        try JSONSerialization.data(withJSONObject: ["jsonrpc": "2.0", "id": reqID, "result": ["tools": [["name": "t", "description": "d", "inputSchema": ["type": "object"]]]]]))
            } else if method == "tools/call" {
                if request.value(forHTTPHeaderField: "Mcp-Session-Id") == "s1" {
                    return (HTTPURLResponse(url: request.url!, statusCode: 404, httpVersion: nil, headerFields: nil)!, Data())
                }
                return (HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: ["Content-Type": "application/json"])!,
                        try JSONSerialization.data(withJSONObject: ["jsonrpc": "2.0", "id": reqID, "result": ["content": [["type": "text", "text": "ok-after-404"]], "isError": false]]))
            }
            return (HTTPURLResponse(url: request.url!, statusCode: 400, httpVersion: nil, headerFields: nil)!, Data())
        }
        let client = MCPClient(server: MCPServer(id: "h1", name: "H1", transportType: .streamableHTTP, url: "https://h1.test/mcp", isEnabled: true, createdAt: now, updatedAt: now), urlSession: session)
        try await client.connect()
        let callRes = try await client.executeTool(name: "t", arguments: [:])
        XCTAssertEqual(callRes.content, "ok-after-404")
        XCTAssertEqual(initCount, 2)
        await client.shutdown()

        let sseConfig = URLSessionConfiguration.ephemeral
        sseConfig.protocolClasses = [AgentLegacySSEStubURLProtocol.self]
        let sseClient = MCPClient(server: sseCfg, urlSession: URLSession(configuration: sseConfig))
        try await sseClient.connect()
        let sseResult = try await sseClient.executeTool(name: "sse_echo", arguments: ["msg": .string("hi")])
        XCTAssertEqual(sseResult.content, "sse-pong:hi")
        await sseClient.shutdown()
    }

    func testNewBuiltInToolsAndAgentUseCasesAndBackwardTraceDecoding() async throws {
        let now = Date()
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("AgentSystemTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let db = try SQLiteDatabase(url: tempDir.appendingPathComponent("test.sqlite"))
        let paperRepo = SQLitePaperRepository(database: db)
        let attachmentRepo = SQLiteAttachmentRepository(database: db)
        let textIndexRepo = SQLitePaperTextIndexRepository(database: db)
        let projectRepo = SQLiteProjectRepository(database: db)
        let projectNoteRepo = SQLiteProjectNoteRepository(database: db)
        let sourcePrefRepo = SQLiteProjectSourcePreferenceRepository(database: db)
        let annotationRepo = SQLitePaperAnnotationRepository(database: db)
        let paperNoteRepo = SQLitePaperNoteRepository(database: db)
        let skillRepo = SQLiteSkillRepository(database: db)
        let mcpRepo = SQLiteMCPServerRepository(database: db)
        let storage = LocalFileStorageService(baseURL: tempDir)
        let paperNoteStorage = LocalPaperNoteStorage(fileStorageService: storage)
        let projectNoteStorage = LocalProjectNoteStorage(fileStorageService: storage)

        let p = Paper(id: "p1", title: "Paper One", authors: ["Author"], year: 2025, venue: nil, doi: nil, abstract: "Abstract", tags: [], mainAttachmentID: "att1", createdAt: now, updatedAt: now)
        try await paperRepo.insert(p)
        try await attachmentRepo.insert(Attachment(id: "att1", paperID: "p1", fileName: "one.pdf", fileType: .pdf, role: .paper, relativePath: "Papers/missing.pdf", fileSize: 10, checksum: nil, createdAt: now))
        try await textIndexRepo.replaceIndex(
            PaperTextIndex(paperID: "p1", attachmentID: "att1", sourceFileSize: 10, sourceSignature: "metadata:size=10", extractorVersion: "full-document-text.v1", chunkerVersion: PaperTextChunker().version, chunkCount: 1, createdAt: now, updatedAt: now),
            chunks: [PaperTextChunk(id: "c0", paperID: "p1", attachmentID: "att1", chunkIndex: 0, text: "Exact page text.", searchableText: "exact page text", pageStart: 0, pageEnd: 0, createdAt: now, updatedAt: now)],
            sections: [PaperTextSection(id: "s1", paperID: "p1", attachmentID: "att1", sectionKey: "1", title: "1 Introduction", level: 1, pageStart: 0, pageEnd: 1, documentCharStart: 0, documentCharEnd: 10, chunkStartIndex: 0, chunkEndIndex: 0, createdAt: now, updatedAt: now)]
        )
        try await annotationRepo.insert(PaperAnnotation(id: "a1", paperID: "p1", attachmentID: "att1", kind: .highlight, color: .yellow, pageIndex: 0, rects: [], quote: "Key Quote", comment: "Note", createdAt: now, updatedAt: now))
        try paperNoteStorage.save(content: "# Summary", relativePath: "Notes/n1.md")
        try await paperNoteRepo.insert(PaperNote(id: "n1", paperID: "p1", title: "My Note", relativePath: "Notes/n1.md", createdAt: now, updatedAt: now))

        let ensureIndex = EnsurePaperTextIndexUseCase(attachmentRepository: attachmentRepo, fileStorageService: storage, textExtractionService: AgentDummyPDFExtractor(), indexRepository: textIndexRepo)
        let retrieve = RetrievePaperTextChunksUseCase(paperRepository: paperRepo, attachmentRepository: attachmentRepo, indexRepository: textIndexRepo, ensureIndexUseCase: ensureIndex)
        let buildProj = BuildProjectContextUseCase(projectRepository: projectRepo, attachmentRepository: attachmentRepo, fileStorageService: storage, textExtractionService: AgentDummyPDFExtractor(), projectNoteRepository: projectNoteRepo, projectNoteStorage: projectNoteStorage, sourcePreferenceRepository: sourcePrefRepo)

        let executor = DefaultLLMToolExecutor(
            retrievePaperTextChunksUseCase: retrieve,
            buildProjectContextUseCase: buildProj,
            fileStorageService: storage,
            paperRepository: paperRepo,
            attachmentRepository: attachmentRepo,
            paperTextIndexRepository: textIndexRepo,
            pdfTextExtractionService: AgentDummyPDFExtractor(),
            paperAnnotationRepository: annotationRepo,
            paperNoteRepository: paperNoteRepo,
            paperNoteStorage: paperNoteStorage,
            projectNoteRepository: projectNoteRepo,
            projectNoteStorage: projectNoteStorage
        )

        let ctx = LLMToolExecutionContext(session: ChatSession(id: "s1", paperID: "p1", title: "C", createdAt: now, updatedAt: now), currentPage: 0, currentAttachmentID: "att1", projectID: nil, contextRefs: [])
        let tools = await executor.getTools(for: ctx)
        XCTAssertFalse(tools.contains { $0.name == "get_project_outline" })
        XCTAssertTrue(tools.contains { $0.name == "read_paper_pages" })

        let outline = try await executor.execute(call: LLMToolCall(id: "1", name: "get_paper_outline", arguments: [:]), context: ctx)
        XCTAssertTrue(outline.content.contains("1 Introduction"))

        let pages = try await executor.execute(call: LLMToolCall(id: "2", name: "read_paper_pages", arguments: ["start_page": .number(1)]), context: ctx)
        XCTAssertTrue(pages.content.contains("Exact page text."))

        let notes = try await executor.execute(call: LLMToolCall(id: "3", name: "get_paper_notes_and_annotations", arguments: [:]), context: ctx)
        XCTAssertTrue(notes.content.contains("Key Quote") && notes.content.contains("# Summary"))

        let lib = try await executor.execute(call: LLMToolCall(id: "4", name: "search_library_papers", arguments: ["query": .string("Paper One")]), context: ctx)
        XCTAssertTrue(lib.content.contains("Paper One"))

        // Import Skill & SaveMCPServerUseCase create-enabled & Legacy ChatContextTrace
        let importSkill = ImportSkillUseCase(saveSkillUseCase: SaveSkillUseCase(repository: skillRepo))
        let mdImported = try await importSkill.executeBatch(content: "---\nname: TestMD\ndescription: D\n---\nPrompt body", fileExtension: "md")
        XCTAssertEqual(mdImported.first?.name, "TestMD")

        let legacyTrace = try JSONDecoder().decode(ChatContextTrace.self, from: Data(#"{"contextWindowTokens":4096,"inputTokenBudget":2048,"reservedResponseTokens":512,"totalInputTokens":256,"entries":[]}"#.utf8))
        XCTAssertTrue(legacyTrace.toolSteps.isEmpty)
        let listedServers = try await mcpRepo.list()
        XCTAssertFalse(listedServers.contains { $0.id == "nonexistent" })
    }
}

private final class AgentStubURLProtocol: URLProtocol {
    nonisolated(unsafe) static var handler: ((URLRequest) throws -> (HTTPURLResponse, Data))?
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        guard let handler = Self.handler else {
            client?.urlProtocol(self, didFailWithError: AppError.llm("Missing handler"))
            return
        }
        do {
            let (resp, data) = try handler(request)
            client?.urlProtocol(self, didReceive: resp, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        } catch {
            client?.urlProtocol(self, didFailWithError: error)
        }
    }
    override func stopLoading() {}
}

private final class AgentLegacySSEStubURLProtocol: URLProtocol {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var activeSSE: AgentLegacySSEStubURLProtocol?

    static func reset() {
        lock.withLock {
            activeSSE?.client?.urlProtocolDidFinishLoading(activeSSE!)
            activeSSE = nil
        }
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let url = request.url else { return }
        if request.httpMethod?.uppercased() == "GET" {
            let resp = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: ["Content-Type": "text/event-stream"])!
            client?.urlProtocol(self, didReceive: resp, cacheStoragePolicy: .notAllowed)
            Self.lock.withLock { Self.activeSSE = self }
            client?.urlProtocol(self, didLoad: Data("event: endpoint\ndata: /messages?session=1\n\n".utf8))
            return
        }
        do {
            let body = try agentRequestBodyData(from: request)
            let obj = try JSONSerialization.jsonObject(with: body) as? [String: Any]
            let method = obj?["method"] as? String ?? ""
            let reqID = obj?["id"]
            let resp = HTTPURLResponse(url: url, statusCode: 202, httpVersion: nil, headerFields: ["Content-Type": "application/json"])!
            client?.urlProtocol(self, didReceive: resp, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: Data())
            client?.urlProtocolDidFinishLoading(self)

            guard let reqID else { return }
            let resPayload: [String: Any]
            switch method {
            case "initialize": resPayload = ["protocolVersion": "2024-11-05"]
            case "tools/list": resPayload = ["tools": [["name": "sse_echo", "description": "Echo", "inputSchema": ["type": "object"]]]]
            case "tools/call":
                let msg = ((obj?["params"] as? [String: Any])?["arguments"] as? [String: Any])?["msg"] as? String ?? ""
                resPayload = ["content": [["type": "text", "text": "sse-pong:\(msg)"]], "isError": false]
            default: resPayload = [:]
            }
            let jsonData = try JSONSerialization.data(withJSONObject: ["jsonrpc": "2.0", "id": reqID, "result": resPayload])
            let msgText = "event: message\ndata: \(String(data: jsonData, encoding: .utf8) ?? "{}")\n\n"
            if let sse = Self.lock.withLock({ Self.activeSSE }) {
                sse.client?.urlProtocol(sse, didLoad: Data(msgText.utf8))
            }
        } catch {
            client?.urlProtocol(self, didFailWithError: error)
        }
    }

    override func stopLoading() {
        Self.lock.withLock {
            if Self.activeSSE === self {
                Self.activeSSE = nil
            }
        }
    }
}

private struct AgentDummyPDFExtractor: PDFTextExtractionService {
    func text(from url: URL, pageRange: ClosedRange<Int>?, maxCharacters: Int) async throws -> String { "" }
}

private func agentRequestBodyData(from request: URLRequest) throws -> Data {
    if let body = request.httpBody { return body }
    guard let stream = request.httpBodyStream else { throw AppError.llm("Missing body") }
    stream.open()
    defer { stream.close() }
    var data = Data()
    var buffer = [UInt8](repeating: 0, count: 4096)
    while true {
        let count = stream.read(&buffer, maxLength: buffer.count)
        if count > 0 { data.append(buffer, count: count) }
        else if count == 0 { break }
        else { throw stream.streamError ?? AppError.llm("Stream error") }
    }
    return data
}
#endif
