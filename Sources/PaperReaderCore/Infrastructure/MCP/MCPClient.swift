//
//  MCPClient.swift
//  PaperReaderCore
//
//  作用：实现 MCP 协议的 stdio 子进程、远程 Streamable HTTP 与 Legacy HTTP+SSE 三种传输客户端，作为 actor 确保并发安全。
//  运行：被 DefaultMCPService 管理，按传输类型通过标准输入输出或 HTTP POST/GET SSE JSON-RPC 2.0 通信。
//  输入：MCPServer 配置、已解密环境变量、可选进程生命周期回调及工具名与 JSON 参数。
//  输出：发现的规范化 LLMTool 列表、执行后的 LLMToolResult 与带脱敏 stderr 诊断的连接状态信息。
//  注意事项：屏蔽 SIGPIPE 防止管道写入崩溃；Streamable HTTP 支持 MCP-Protocol-Version 与 404 会话过期自动重连；Legacy SSE 支持 endpoint 发现与双通道异步回调。
//

import Darwin
import Foundation

public actor MCPClient {
    private static let ignoreSIGPIPE: Void = {
        signal(SIGPIPE, SIG_IGN)
    }()

    private struct PendingRequest {
        let continuation: CheckedContinuation<LLMJSONValue, Error>
        let timeoutTask: Task<Void, Never>
        let postTask: Task<Void, Never>?

        func cancelTasks() {
            timeoutTask.cancel()
            postTask?.cancel()
        }
    }

    private let server: MCPServer
    private let resolvedEnvironment: [String: String]
    private let urlSession: URLSession
    private let onProcessLifecycle: (@Sendable (Process, Bool) -> Void)?

    private var process: Process?
    private var stdinHandle: FileHandle?
    private var activeTask: Task<Void, Never>?
    private var pendingRequests: [String: PendingRequest] = [:]
    private var nextRequestID: Int = 1

    private var httpEndpointURL: URL?
    private var ssePostEndpointURL: URL?
    private var sseEndpointReadyContinuation: CheckedContinuation<URL, Error>?
    private var sseEndpointTimeoutTask: Task<Void, Never>?
    private var mcpSessionID: String?
    private var negotiatedProtocolVersion: String = "2025-03-26"
    private var statusUpdatedAt: Date = Date()
    private var stderrLines: [String] = []

    private(set) public var connectionState: MCPServerConnectionState = .disconnected
    private(set) public var toolsList: [LLMTool] = []
    private(set) public var errorMessage: String?

    public var status: String {
        switch connectionState {
        case .disconnected:
            return "disconnected"
        case .connecting:
            return "connecting"
        case .connected:
            return "connected"
        case .failed:
            return "error"
        }
    }

    public var serverID: String {
        server.id
    }

    public var serverName: String {
        server.name
    }

    public var capability: MCPServerCapability {
        server.capability
    }

    public var preferredToolName: String? {
        server.preferredToolName
    }

    public init(
        server: MCPServer,
        resolvedEnvironment: [String: String] = [:],
        urlSession: URLSession = .shared,
        onProcessLifecycle: (@Sendable (Process, Bool) -> Void)? = nil
    ) {
        self.server = server
        self.resolvedEnvironment = resolvedEnvironment
        self.urlSession = urlSession
        self.onProcessLifecycle = onProcessLifecycle
    }

    public func runtimeStatus() -> MCPServerRuntimeStatus {
        let discovered = toolsList.map {
            MCPDiscoveredToolSummary(name: $0.name, description: $0.description)
        }
        return MCPServerRuntimeStatus(
            serverID: server.id,
            serverName: server.name,
            state: connectionState,
            toolNames: discovered.map(\.name),
            discoveredTools: discovered,
            lastError: errorMessage,
            updatedAt: statusUpdatedAt
        )
    }

    public func connect() async throws {
        guard connectionState == .disconnected || connectionState == .failed else { return }
        _ = Self.ignoreSIGPIPE
        connectionState = .connecting
        statusUpdatedAt = Date()
        errorMessage = nil
        stderrLines = []

        switch server.transportType {
        case .stdio:
            try await connectStdio()
        case .streamableHTTP:
            try await connectStreamableHTTP()
        case .sse:
            try await connectLegacySSE()
        }
    }

    private func connectStdio() async throws {
        let launchConfiguration: MCPServerSecurityPolicy.LaunchConfiguration
        do {
            launchConfiguration = try MCPServerSecurityPolicy.launchConfiguration(for: server, environment: resolvedEnvironment)
        } catch {
            connectionState = .failed
            errorMessage = error.localizedDescription
            statusUpdatedAt = Date()
            throw error
        }

        let process = Process()
        let stdinPipe = Pipe()
        let stdoutPipe = Pipe()
        let stderrPipe = Pipe()

        process.standardInput = stdinPipe
        process.standardOutput = stdoutPipe
        process.standardError = stderrPipe

        process.executableURL = launchConfiguration.executableURL
        process.arguments = launchConfiguration.arguments
        process.environment = launchConfiguration.environment

        do {
            try process.run()
        } catch {
            connectionState = .failed
            let msg = "启动子进程失败: \(error.localizedDescription)"
            errorMessage = msg
            statusUpdatedAt = Date()
            throw AppError.database(msg)
        }

        self.process = process
        self.stdinHandle = stdinPipe.fileHandleForWriting
        onProcessLifecycle?(process, true)

        let stdoutHandle = stdoutPipe.fileHandleForReading
        let stderrHandle = stderrPipe.fileHandleForReading

        self.activeTask = Task { [weak self] in
            await self?.startListening(stdoutHandle: stdoutHandle, stderrHandle: stderrHandle)
        }

        do {
            guard process.isRunning else {
                try? await Task.sleep(nanoseconds: 50_000_000)
                throw AppError.database(diagnosticMessage(prefix: "MCP 子进程启动后立即退出（退出码 \(process.terminationStatus)）"))
            }
            try await performHandshake()
            connectionState = .connected
            statusUpdatedAt = Date()
        } catch is CancellationError {
            connectionState = .failed
            errorMessage = "MCP 握手已取消"
            statusUpdatedAt = Date()
            await cleanupResources(resetStatus: false, pendingFailureMessage: "MCP 握手已取消")
            throw CancellationError()
        } catch {
            let failureDetail = diagnosticMessage(prefix: "MCP 握手失败: \(error.localizedDescription)")
            connectionState = .failed
            errorMessage = failureDetail
            statusUpdatedAt = Date()
            await cleanupResources(resetStatus: false, pendingFailureMessage: failureDetail)
            throw AppError.database(failureDetail)
        }
    }

    private func connectStreamableHTTP() async throws {
        let endpointURL: URL
        do {
            endpointURL = try MCPServerSecurityPolicy.validatedEndpointURL(for: server)
        } catch {
            connectionState = .failed
            errorMessage = error.localizedDescription
            statusUpdatedAt = Date()
            throw error
        }

        self.httpEndpointURL = endpointURL
        self.mcpSessionID = nil
        self.negotiatedProtocolVersion = "2025-03-26"

        do {
            try await performHandshake()
            connectionState = .connected
            statusUpdatedAt = Date()
        } catch where Task.isCancelled || error is CancellationError || (error as? URLError)?.code == .cancelled {
            connectionState = .failed
            errorMessage = "Streamable HTTP 握手已取消"
            statusUpdatedAt = Date()
            await cleanupResources(resetStatus: false, pendingFailureMessage: "Streamable HTTP 握手已取消")
            throw CancellationError()
        } catch {
            let detail = "Streamable HTTP 握手失败: \(error.localizedDescription)"
            connectionState = .failed
            errorMessage = detail
            statusUpdatedAt = Date()
            await cleanupResources(resetStatus: false, pendingFailureMessage: detail)
            throw AppError.database(detail)
        }
    }

    private func connectLegacySSE() async throws {
        let sseURL: URL
        do {
            sseURL = try MCPServerSecurityPolicy.validatedEndpointURL(for: server)
        } catch {
            connectionState = .failed
            errorMessage = error.localizedDescription
            statusUpdatedAt = Date()
            throw error
        }

        self.httpEndpointURL = sseURL
        self.ssePostEndpointURL = nil
        self.mcpSessionID = nil

        var request = URLRequest(url: sseURL)
        request.httpMethod = "GET"
        request.timeoutInterval = 300
        request.setValue("text/event-stream", forHTTPHeaderField: "Accept")
        applyAuthHeaders(to: &request)

        let sseRequest = request
        let urlSession = self.urlSession

        do {
            let (bytes, response) = try await urlSession.bytes(for: sseRequest)
            guard let httpResponse = response as? HTTPURLResponse else {
                throw AppError.database("MCP SSE 响应无效")
            }
            guard (200...299).contains(httpResponse.statusCode) else {
                let data = try await LLMProviderSafety.collectErrorData(from: bytes, statusCode: httpResponse.statusCode)
                let bodyPreview = String(data: data.prefix(300), encoding: .utf8) ?? ""
                throw AppError.database("MCP SSE 连接状态异常 (\(httpResponse.statusCode)): \(bodyPreview)")
            }

            self.activeTask = Task { [weak self] in
                await self?.listenLegacySSE(bytes: bytes, baseSSEURL: sseURL)
            }

            let postURL = try await waitForSSEEndpointURL()
            self.ssePostEndpointURL = postURL

            try await performHandshake()
            connectionState = .connected
            statusUpdatedAt = Date()
        } catch is CancellationError {
            connectionState = .failed
            errorMessage = "远程 SSE 握手已取消"
            statusUpdatedAt = Date()
            await cleanupResources(resetStatus: false, pendingFailureMessage: "远程 SSE 握手已取消")
            throw CancellationError()
        } catch {
            let detail = "远程 SSE 握手失败: \(error.localizedDescription)"
            connectionState = .failed
            errorMessage = detail
            statusUpdatedAt = Date()
            await cleanupResources(resetStatus: false, pendingFailureMessage: detail)
            throw AppError.database(detail)
        }
    }

    private func waitForSSEEndpointURL() async throws -> URL {
        try Task.checkCancellation()
        if let existing = ssePostEndpointURL {
            return existing
        }
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                sseEndpointTimeoutTask?.cancel()
                sseEndpointReadyContinuation = continuation
                sseEndpointTimeoutTask = Task { [weak self] in
                    try? await Task.sleep(nanoseconds: MCPServerSecurityPolicy.requestTimeoutNanoseconds)
                    await self?.failPendingSSEEndpoint(error: AppError.database("等待远程 SSE endpoint 事件超时。"))
                }
                if Task.isCancelled {
                    failPendingSSEEndpoint(error: CancellationError())
                }
            }
        } onCancel: {
            Task { await self.failPendingSSEEndpoint(error: CancellationError()) }
        }
    }

    private func failPendingSSEEndpoint(error: Error) {
        sseEndpointTimeoutTask?.cancel()
        sseEndpointTimeoutTask = nil
        guard let continuation = sseEndpointReadyContinuation else {
            return
        }
        sseEndpointReadyContinuation = nil
        continuation.resume(throwing: error)
    }

    private func listenLegacySSE(bytes: URLSession.AsyncBytes, baseSSEURL: URL) async {
        var streamError: String?
        do {
            var parser = ServerSentEventParser()
            var lineBuffer = Data()
            var bytesSinceCancelCheck = 0
            let maxLineBytes = LLMProviderSafety.maxSSEEventBytes + 64

            for try await byte in bytes {
                bytesSinceCancelCheck += 1
                if byte == 0x0A || bytesSinceCancelCheck >= 4_096 {
                    try Task.checkCancellation()
                    bytesSinceCancelCheck = 0
                }
                if byte == 0x0A {
                    try consumeLegacySSELine(lineBuffer, parser: &parser, baseSSEURL: baseSSEURL)
                    lineBuffer.removeAll(keepingCapacity: true)
                } else {
                    lineBuffer.append(byte)
                    if lineBuffer.count > maxLineBytes {
                        lineBuffer.removeAll()
                        throw AppError.llm("MCP SSE 事件超出安全限制。")
                    }
                }
            }

            try Task.checkCancellation()
            if !lineBuffer.isEmpty {
                try consumeLegacySSELine(lineBuffer, parser: &parser, baseSSEURL: baseSSEURL)
                lineBuffer.removeAll()
            }
            if let event = parser.finish() {
                try handleLegacySSEEvent(event, baseSSEURL: baseSSEURL)
            }
        } catch {
            if !Task.isCancelled {
                streamError = "远程 SSE 读取失败: \(error.localizedDescription)"
            }
        }

        if let cont = sseEndpointReadyContinuation {
            sseEndpointTimeoutTask?.cancel()
            sseEndpointTimeoutTask = nil
            sseEndpointReadyContinuation = nil
            cont.resume(throwing: AppError.database(streamError ?? "远程 SSE 连接在返回 endpoint 前已关闭。"))
        }

        if !Task.isCancelled && (connectionState == .connected || connectionState == .connecting) {
            let reason = streamError ?? "远程 SSE 连接已断开"
            connectionState = .failed
            errorMessage = reason
            await cleanupResources(resetStatus: false, pendingFailureMessage: reason)
        }
    }

    private func consumeLegacySSELine(
        _ rawLineData: Data,
        parser: inout ServerSentEventParser,
        baseSSEURL: URL
    ) throws {
        var lineData = rawLineData
        if lineData.last == 0x0D {
            lineData.removeLast()
        }
        let line = String(decoding: lineData, as: UTF8.self)
        if let event = try parser.parseLine(line) {
            try handleLegacySSEEvent(event, baseSSEURL: baseSSEURL)
        }
    }

    private func handleLegacySSEEvent(_ event: ServerSentEvent, baseSSEURL: URL) throws {
        let eventName = (event.event ?? "message").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let dataText = event.data.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !dataText.isEmpty else {
            return
        }
        if eventName == "endpoint" {
            let resolvedURL: URL
            if let direct = URL(string: dataText), direct.scheme != nil {
                resolvedURL = try MCPServerSecurityPolicy.validatedHTTPURL(from: direct.absoluteString)
            } else if let relative = URL(string: dataText, relativeTo: baseSSEURL)?.absoluteURL {
                resolvedURL = try MCPServerSecurityPolicy.validatedHTTPURL(from: relative.absoluteString)
            } else {
                throw AppError.validation("远程 SSE 返回了无效的 endpoint 地址。")
            }
            self.ssePostEndpointURL = resolvedURL
            self.sseEndpointTimeoutTask?.cancel()
            self.sseEndpointTimeoutTask = nil
            if let cont = self.sseEndpointReadyContinuation {
                self.sseEndpointReadyContinuation = nil
                cont.resume(returning: resolvedURL)
            }
            return
        }

        if dataText == "[DONE]" {
            return
        }
        guard let jsonData = dataText.data(using: .utf8),
              let decoded = try? JSONDecoder().decode(LLMJSONValue.self, from: jsonData) else {
            return
        }
        if let obj = decoded.objectValue {
            self.handleIncomingMessage(obj)
        } else if let arr = decoded.arrayValue {
            for item in arr {
                if let obj = item.objectValue {
                    self.handleIncomingMessage(obj)
                }
            }
        }
    }

    public func shutdown() async {
        await cleanupResources(resetStatus: true)
    }

    private func cleanupResources(
        resetStatus: Bool,
        pendingFailureMessage: String = "MCP 连接已关闭"
    ) async {
        activeTask?.cancel()
        activeTask = nil

        sseEndpointTimeoutTask?.cancel()
        sseEndpointTimeoutTask = nil
        if let sseCont = sseEndpointReadyContinuation {
            sseEndpointReadyContinuation = nil
            sseCont.resume(throwing: AppError.database(pendingFailureMessage))
        }

        for pending in pendingRequests.values {
            pending.cancelTasks()
            pending.continuation.resume(throwing: AppError.database(pendingFailureMessage))
        }
        pendingRequests.removeAll()
        toolsList = []

        try? stdinHandle?.close()
        stdinHandle = nil

        if let process = process {
            if process.isRunning {
                process.terminate()
            }
            onProcessLifecycle?(process, false)
        }
        process = nil
        httpEndpointURL = nil
        ssePostEndpointURL = nil
        mcpSessionID = nil
        if resetStatus {
            connectionState = .disconnected
            errorMessage = nil
        }
        statusUpdatedAt = Date()
    }

    public func listTools() async throws -> [LLMTool] {
        guard connectionState == .connected else {
            throw AppError.database("MCP 尚未连接，当前状态: \(connectionState.displayName)")
        }

        return try await fetchToolsList()
    }

    private func fetchToolsList() async throws -> [LLMTool] {
        var decodedTools: [LLMTool] = []
        var cursor: String? = nil
        var visitedPages = 0

        repeat {
            let params: LLMJSONValue
            if let cursor {
                params = .object(["cursor": .string(cursor)])
            } else {
                params = .object([:])
            }
            let response = try await sendRequest(
                method: "tools/list",
                params: params,
                timeoutNanoseconds: MCPServerSecurityPolicy.handshakeTimeoutNanoseconds
            )
            guard let obj = response.objectValue,
                  let toolsArray = obj["tools"] else {
                throw AppError.database("tools/list 返回的格式不正确")
            }

            if case .array(let items) = toolsArray {
                for item in items {
                    if let toolObj = item.objectValue,
                       let name = toolObj["name"]?.stringValue {
                        let description = toolObj["description"]?.stringValue ?? ""
                        let rawSchema = toolObj["inputSchema"] ?? .object([:])
                        let normalizedSchema = LLMToolSchemaNormalizer.normalizedObjectSchema(rawSchema)
                        decodedTools.append(LLMTool(
                            name: name,
                            description: description,
                            parameters: normalizedSchema,
                            strict: false
                        ))
                    }
                }
            }

            let nextCursor = obj["nextCursor"]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines)
            cursor = (nextCursor?.isEmpty == false) ? nextCursor : nil
            visitedPages += 1
        } while cursor != nil && visitedPages < 10

        self.toolsList = decodedTools
        return decodedTools
    }

    public func executeTool(
        name: String,
        arguments: [String: LLMJSONValue],
        toolCallID: String = UUID().uuidString
    ) async throws -> LLMToolResult {
        guard connectionState == .connected else {
            throw AppError.database("MCP 尚未连接，无法执行工具")
        }

        let response = try await sendRequestWithSessionRecovery(
            method: "tools/call",
            params: .object([
                "name": .string(name),
                "arguments": .object(arguments)
            ]),
            timeoutNanoseconds: MCPServerSecurityPolicy.toolCallTimeoutNanoseconds
        )

        guard let resultObj = response.objectValue else {
            throw AppError.database("tools/call 响应不是有效的对象")
        }

        let isError = resultObj["isError"]?.boolValue ?? false
        let contentText = Self.extractToolResultText(from: resultObj)

        return LLMToolResult(
            toolCallID: toolCallID,
            toolName: name,
            content: contentText,
            isError: isError
        )
    }

    public static func extractToolResultText(from resultObj: [String: LLMJSONValue]) -> String {
        var chunks: [String] = []
        if case .array(let items)? = resultObj["content"] {
            for item in items {
                guard let itemObj = item.objectValue,
                      let type = itemObj["type"]?.stringValue else {
                    continue
                }
                switch type {
                case "text":
                    if let text = itemObj["text"]?.stringValue, !text.isEmpty {
                        chunks.append(text)
                    }
                case "resource":
                    if let resource = itemObj["resource"]?.objectValue {
                        if let text = resource["text"]?.stringValue, !text.isEmpty {
                            chunks.append(text)
                        } else if let uri = resource["uri"]?.stringValue, !uri.isEmpty {
                            chunks.append("[Resource: \(uri)]")
                        }
                    }
                case "resource_link":
                    let uri = itemObj["uri"]?.stringValue ?? ""
                    let name = itemObj["name"]?.stringValue ?? ""
                    if !name.isEmpty && !uri.isEmpty {
                        chunks.append("[\(name)](\(uri))")
                    } else if !uri.isEmpty {
                        chunks.append("[Resource Link: \(uri)]")
                    }
                case "image":
                    let mime = itemObj["mimeType"]?.stringValue ?? "image/*"
                    chunks.append("[Image attachment (\(mime))]")
                default:
                    if let text = itemObj["text"]?.stringValue, !text.isEmpty {
                        chunks.append(text)
                    }
                }
            }
        }
        let joined = chunks.joined(separator: "\n")
        if !joined.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return joined
        }
        if let structured = resultObj["structuredContent"], structured != .null {
            return structured.jsonString
        }
        return ""
    }

    private func performHandshake() async throws {
        let initParams: LLMJSONValue = .object([
            "protocolVersion": .string("2025-03-26"),
            "capabilities": .object([:]),
            "clientInfo": .object([
                "name": .string("PaperReaderAgent"),
                "version": .string("1.0.0")
            ])
        ])

        let initResult = try await sendRequest(
            method: "initialize",
            params: initParams,
            timeoutNanoseconds: MCPServerSecurityPolicy.handshakeTimeoutNanoseconds
        )
        if let version = initResult.objectValue?["protocolVersion"]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines),
           !version.isEmpty {
            self.negotiatedProtocolVersion = version
        }

        do {
            try await sendNotification(method: "notifications/initialized")
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            // 部分无状态 Streamable HTTP 服务不实现 notifications/initialized 端点或返回 404/405
            if server.transportType != .streamableHTTP {
                throw error
            }
        }

        _ = try await fetchToolsList()
    }

    private func sendRequestWithSessionRecovery(
        method: String,
        params: LLMJSONValue,
        timeoutNanoseconds: UInt64
    ) async throws -> LLMJSONValue {
        do {
            return try await sendRequest(method: method, params: params, timeoutNanoseconds: timeoutNanoseconds)
        } catch let error as StreamableHTTPSessionExpiredError {
            guard server.transportType == .streamableHTTP else {
                throw AppError.database(error.localizedDescription)
            }
            self.mcpSessionID = nil
            try await performHandshake()
            return try await sendRequest(method: method, params: params, timeoutNanoseconds: timeoutNanoseconds)
        }
    }

    private func sendRequest(
        method: String,
        params: LLMJSONValue,
        timeoutNanoseconds: UInt64 = MCPServerSecurityPolicy.requestTimeoutNanoseconds
    ) async throws -> LLMJSONValue {
        switch server.transportType {
        case .streamableHTTP:
            return try await sendHTTPJSONRPCRequest(
                method: method,
                params: params,
                timeoutNanoseconds: timeoutNanoseconds
            )
        case .sse:
            return try await sendSSEPostJSONRPCRequest(
                method: method,
                params: params,
                timeoutNanoseconds: timeoutNanoseconds
            )
        case .stdio:
            return try await sendStdioJSONRPCRequest(
                method: method,
                params: params,
                timeoutNanoseconds: timeoutNanoseconds
            )
        }
    }

    private func sendStdioJSONRPCRequest(
        method: String,
        params: LLMJSONValue,
        timeoutNanoseconds: UInt64
    ) async throws -> LLMJSONValue {
        try Task.checkCancellation()
        guard let stdinHandle else {
            throw AppError.database("标准输入流不可用")
        }

        let requestID = nextRequestID
        nextRequestID += 1
        let requestKey = String(requestID)

        let payload: [String: LLMJSONValue] = [
            "jsonrpc": .string("2.0"),
            "id": .number(Double(requestID)),
            "method": .string(method),
            "params": params
        ]

        let data = try JSONEncoder().encode(payload)
        guard let jsonString = String(data: data, encoding: .utf8),
              let stringData = (jsonString + "\n").data(using: .utf8) else {
            throw AppError.database("无法编码请求为 JSON")
        }

        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                let timeoutTask = Task { [weak self, requestKey] in
                    try? await Task.sleep(nanoseconds: timeoutNanoseconds)
                    await self?.failPendingRequest(
                        id: requestKey,
                        error: AppError.database("MCP 请求超时（\(Int(timeoutNanoseconds / 1_000_000_000))s）。")
                    )
                }
                pendingRequests[requestKey] = PendingRequest(
                    continuation: continuation,
                    timeoutTask: timeoutTask,
                    postTask: nil
                )
                if Task.isCancelled {
                    failPendingRequest(id: requestKey, error: CancellationError())
                    return
                }

                do {
                    try stdinHandle.write(contentsOf: stringData)
                } catch {
                    failPendingRequest(id: requestKey, error: error)
                }
            }
        } onCancel: {
            Task { await self.failPendingRequest(id: requestKey, error: CancellationError()) }
        }
    }

    private func sendSSEPostJSONRPCRequest(
        method: String,
        params: LLMJSONValue,
        timeoutNanoseconds: UInt64
    ) async throws -> LLMJSONValue {
        try Task.checkCancellation()
        guard let postURL = ssePostEndpointURL else {
            throw AppError.database("远程 SSE 尚未收到 POST endpoint")
        }

        let requestID = nextRequestID
        nextRequestID += 1
        let requestKey = String(requestID)

        let payload: [String: LLMJSONValue] = [
            "jsonrpc": .string("2.0"),
            "id": .number(Double(requestID)),
            "method": .string(method),
            "params": params
        ]
        var request = URLRequest(url: postURL)
        request.httpMethod = "POST"
        request.timeoutInterval = TimeInterval(timeoutNanoseconds) / 1_000_000_000
        request.httpBody = try JSONEncoder().encode(payload)
        applyHTTPHeaders(to: &request)

        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                let timeoutTask = Task { [weak self, requestKey] in
                    try? await Task.sleep(nanoseconds: timeoutNanoseconds)
                    await self?.failPendingRequest(
                        id: requestKey,
                        error: AppError.database("远程 SSE 请求超时（\(Int(timeoutNanoseconds / 1_000_000_000))s）。")
                    )
                }
                let postTask = Task { [weak self, urlSession, request, requestKey] in
                    do {
                        let (data, response) = try await urlSession.data(for: request)
                        try Task.checkCancellation()
                        guard let httpResponse = response as? HTTPURLResponse else {
                            await self?.failPendingRequest(id: requestKey, error: AppError.database("MCP SSE HTTP 响应无效"))
                            return
                        }
                        guard (200...299).contains(httpResponse.statusCode) else {
                            let bodyPreview = String(data: data.prefix(400), encoding: .utf8) ?? ""
                            await self?.failPendingRequest(
                                id: requestKey,
                                error: AppError.database("MCP SSE POST 异常 (\(httpResponse.statusCode)): \(bodyPreview)")
                            )
                            return
                        }
                        // 若服务端直接在 POST 响应体返回 JSON-RPC 结果（而非经由 SSE 推送），兼容直接完成
                        if !data.isEmpty,
                           let directResult = try? Self.extractJSONRPCResult(
                               from: data,
                               contentType: httpResponse.value(forHTTPHeaderField: "Content-Type"),
                               expectedRequestID: requestID
                           ) {
                            await self?.completePendingRequest(id: requestKey, result: directResult)
                        }
                    } catch is CancellationError {
                        await self?.failPendingRequest(id: requestKey, error: CancellationError())
                    } catch {
                        await self?.failPendingRequest(id: requestKey, error: error)
                    }
                }
                pendingRequests[requestKey] = PendingRequest(
                    continuation: continuation,
                    timeoutTask: timeoutTask,
                    postTask: postTask
                )
                if Task.isCancelled {
                    failPendingRequest(id: requestKey, error: CancellationError())
                }
            }
        } onCancel: {
            Task { await self.failPendingRequest(id: requestKey, error: CancellationError()) }
        }
    }

    private func sendNotification(method: String) async throws {
        switch server.transportType {
        case .streamableHTTP:
            try await sendHTTPJSONRPCNotification(method: method)
        case .sse:
            guard let postURL = ssePostEndpointURL else { return }
            let payload: [String: LLMJSONValue] = [
                "jsonrpc": .string("2.0"),
                "method": .string(method)
            ]
            var request = URLRequest(url: postURL)
            request.httpMethod = "POST"
            request.timeoutInterval = TimeInterval(MCPServerSecurityPolicy.requestTimeoutNanoseconds) / 1_000_000_000
            request.httpBody = try JSONEncoder().encode(payload)
            applyHTTPHeaders(to: &request)
            _ = try await urlSession.data(for: request)
        case .stdio:
            guard let stdinHandle else {
                throw AppError.database("标准输入流不可用")
            }

            let payload: [String: LLMJSONValue] = [
                "jsonrpc": .string("2.0"),
                "method": .string(method)
            ]

            let data = try JSONEncoder().encode(payload)
            guard var jsonString = String(data: data, encoding: .utf8) else {
                throw AppError.database("无法编码通知为 JSON")
            }
            jsonString += "\n"

            if let stringData = jsonString.data(using: .utf8) {
                try stdinHandle.write(contentsOf: stringData)
            }
        }
    }

    private func sendHTTPJSONRPCRequest(
        method: String,
        params: LLMJSONValue,
        timeoutNanoseconds: UInt64
    ) async throws -> LLMJSONValue {
        guard let endpointURL = httpEndpointURL else {
            throw AppError.database("Streamable HTTP 端点未初始化")
        }
        let requestID = nextRequestID
        nextRequestID += 1

        let payload: [String: LLMJSONValue] = [
            "jsonrpc": .string("2.0"),
            "id": .number(Double(requestID)),
            "method": .string(method),
            "params": params
        ]
        var request = URLRequest(url: endpointURL)
        request.httpMethod = "POST"
        request.timeoutInterval = TimeInterval(timeoutNanoseconds) / 1_000_000_000
        request.httpBody = try JSONEncoder().encode(payload)
        applyHTTPHeaders(to: &request)

        let (data, response) = try await urlSession.data(for: request)
        guard let httpResponse = response as? HTTPURLResponse else {
            throw AppError.database("MCP HTTP 响应无效")
        }
        if let sessionHeader = httpResponse.value(forHTTPHeaderField: "Mcp-Session-Id")?.trimmingCharacters(in: .whitespacesAndNewlines),
           !sessionHeader.isEmpty {
            self.mcpSessionID = sessionHeader
        }
        if httpResponse.statusCode == 404, mcpSessionID != nil, method != "initialize" {
            throw StreamableHTTPSessionExpiredError()
        }
        guard (200...299).contains(httpResponse.statusCode) else {
            let bodyPreview = String(data: data.prefix(400), encoding: .utf8) ?? ""
            throw AppError.database("MCP HTTP 状态异常 (\(httpResponse.statusCode)): \(bodyPreview)")
        }
        return try Self.extractJSONRPCResult(
            from: data,
            contentType: httpResponse.value(forHTTPHeaderField: "Content-Type"),
            expectedRequestID: requestID
        )
    }

    private func sendHTTPJSONRPCNotification(method: String) async throws {
        guard let endpointURL = httpEndpointURL else {
            return
        }
        let payload: [String: LLMJSONValue] = [
            "jsonrpc": .string("2.0"),
            "method": .string(method)
        ]
        var request = URLRequest(url: endpointURL)
        request.httpMethod = "POST"
        request.timeoutInterval = TimeInterval(MCPServerSecurityPolicy.requestTimeoutNanoseconds) / 1_000_000_000
        request.httpBody = try JSONEncoder().encode(payload)
        applyHTTPHeaders(to: &request)

        let (data, response) = try await urlSession.data(for: request)
        guard let httpResponse = response as? HTTPURLResponse else {
            return
        }
        if let sessionHeader = httpResponse.value(forHTTPHeaderField: "Mcp-Session-Id")?.trimmingCharacters(in: .whitespacesAndNewlines),
           !sessionHeader.isEmpty {
            self.mcpSessionID = sessionHeader
        }
        guard (200...299).contains(httpResponse.statusCode) else {
            let bodyPreview = String(data: data.prefix(400), encoding: .utf8) ?? ""
            throw AppError.database("MCP HTTP 通知失败 (\(httpResponse.statusCode)): \(bodyPreview)")
        }
    }

    private func applyHTTPHeaders(to request: inout URLRequest) {
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json, text/event-stream", forHTTPHeaderField: "Accept")
        if !negotiatedProtocolVersion.isEmpty {
            request.setValue(negotiatedProtocolVersion, forHTTPHeaderField: "MCP-Protocol-Version")
        }
        if let mcpSessionID, !mcpSessionID.isEmpty {
            request.setValue(mcpSessionID, forHTTPHeaderField: "Mcp-Session-Id")
        }
        applyAuthHeaders(to: &request)
    }

    private func applyAuthHeaders(to request: inout URLRequest) {
        for (rawKey, rawValue) in resolvedEnvironment {
            let key = rawKey.uppercased()
            let value = rawValue.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !value.isEmpty else { continue }
            if key == "AUTHORIZATION" {
                request.setValue(value, forHTTPHeaderField: "Authorization")
            } else if key == "BEARER_TOKEN" {
                let formatted = value.lowercased().hasPrefix("bearer ") ? value : "Bearer \(value)"
                request.setValue(formatted, forHTTPHeaderField: "Authorization")
            } else if key == "MCP_API_KEY" || key == "API_KEY" {
                if request.value(forHTTPHeaderField: "X-API-Key") == nil {
                    request.setValue(value, forHTTPHeaderField: "X-API-Key")
                }
            } else if key.hasPrefix("HEADER_") {
                let headerName = String(rawKey.dropFirst("HEADER_".count)).replacingOccurrences(of: "_", with: "-")
                if !headerName.isEmpty {
                    request.setValue(value, forHTTPHeaderField: headerName)
                }
            }
        }
    }

    public static func extractJSONRPCResult(
        from data: Data,
        contentType: String?,
        expectedRequestID: Int?
    ) throws -> LLMJSONValue {
        let isSSE = contentType?.lowercased().contains("text/event-stream") == true
        let candidates: [[String: LLMJSONValue]]

        if isSSE || (String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix("event:") == true)
            || (String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix("data:") == true) {
            guard let text = String(data: data, encoding: .utf8) else {
                throw AppError.database("无法解码 MCP SSE 响应内容")
            }
            candidates = parseSSEJSONObjects(from: text)
        } else {
            let decoded = try JSONDecoder().decode(LLMJSONValue.self, from: data)
            if let obj = decoded.objectValue {
                candidates = [obj]
            } else if let arr = decoded.arrayValue {
                candidates = arr.compactMap(\.objectValue)
            } else {
                candidates = []
            }
        }

        guard !candidates.isEmpty else {
            throw AppError.database("MCP HTTP 响应中未包含有效的 JSON-RPC 消息")
        }

        var matchedTarget: [String: LLMJSONValue]?
        if let expectedRequestID {
            for obj in candidates {
                if case .number(let num) = obj["id"], Int(num) == expectedRequestID {
                    matchedTarget = obj
                    break
                }
                if case .string(let str) = obj["id"], Int(str) == expectedRequestID {
                    matchedTarget = obj
                    break
                }
            }
        }
        let target = matchedTarget ?? candidates[candidates.count - 1]

        if let errorVal = target["error"] {
            let errMsg = errorVal.objectValue?["message"]?.stringValue ?? "未知 MCP 错误"
            throw AppError.database(errMsg)
        }
        return target["result"] ?? .null
    }

    private static func parseSSEJSONObjects(from sseText: String) -> [[String: LLMJSONValue]] {
        let normalized = sseText.replacingOccurrences(of: "\r\n", with: "\n")
        let blocks = normalized.components(separatedBy: "\n\n")
        var objects: [[String: LLMJSONValue]] = []

        for block in blocks {
            var dataLines: [String] = []
            for line in block.split(separator: "\n", omittingEmptySubsequences: false) {
                let str = String(line)
                if str.hasPrefix("data:") {
                    var content = String(str.dropFirst(5))
                    if content.hasPrefix(" ") {
                        content.removeFirst()
                    }
                    dataLines.append(content)
                }
            }
            let payloadText = dataLines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !payloadText.isEmpty,
                  payloadText != "[DONE]",
                  let payloadData = payloadText.data(using: .utf8),
                  let decoded = try? JSONDecoder().decode(LLMJSONValue.self, from: payloadData) else {
                continue
            }
            if let obj = decoded.objectValue {
                objects.append(obj)
            } else if let arr = decoded.arrayValue {
                objects.append(contentsOf: arr.compactMap(\.objectValue))
            }
        }
        return objects
    }

    private func startListening(stdoutHandle: FileHandle, stderrHandle: FileHandle) async {
        let stderrTask = Task { [weak self] in
            for try await line in stderrHandle.bytes.lines {
                guard !Task.isCancelled else { break }
                await self?.recordStderrLine(line)
            }
        }

        var readErrorDescription: String?
        do {
            for try await line in stdoutHandle.bytes.lines {
                guard !Task.isCancelled else { break }
                guard let data = line.data(using: .utf8) else { continue }

                do {
                    if let messageObj = try JSONDecoder().decode(LLMJSONValue.self, from: data).objectValue {
                        handleIncomingMessage(messageObj)
                    }
                } catch {
                    // 非 JSON 噪声行不终止会话
                }
            }
        } catch {
            if !Task.isCancelled {
                readErrorDescription = "MCP 读取失败: \(error.localizedDescription)"
            }
        }

        // 短暂等待 stderr 刷新尾行
        try? await Task.sleep(nanoseconds: 30_000_000)
        stderrTask.cancel()

        if !Task.isCancelled, (connectionState == .connected || process != nil) {
            let baseReason = readErrorDescription ?? "MCP 服务进程意外退出"
            let fullReason = diagnosticMessage(prefix: baseReason)
            if connectionState == .connected || connectionState == .connecting {
                connectionState = .failed
                errorMessage = fullReason
            }
            await cleanupResources(resetStatus: false, pendingFailureMessage: fullReason)
        }
    }

    private func recordStderrLine(_ rawLine: String) {
        let sanitized = sanitizeStderrLine(rawLine)
        guard !sanitized.isEmpty else { return }
        stderrLines.append(sanitized)
        if stderrLines.count > 20 {
            stderrLines.removeFirst(stderrLines.count - 20)
        }
    }

    private func sanitizeStderrLine(_ line: String) -> String {
        var sanitized = line.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !sanitized.isEmpty else { return "" }
        for secret in resolvedEnvironment.values {
            let trimmed = secret.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.count >= 4 {
                sanitized = sanitized.replacingOccurrences(of: trimmed, with: "[REDACTED]")
            }
        }
        return sanitized
    }

    private func diagnosticMessage(prefix: String) -> String {
        let joinedStderr = stderrLines.joined(separator: "\n")
        let trimmedStderr = String(joinedStderr.suffix(1_200)).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedStderr.isEmpty else {
            return prefix
        }
        return "\(prefix)\nstderr:\n\(trimmedStderr)"
    }

    private func handleIncomingMessage(_ message: [String: LLMJSONValue]) {
        if let idVal = message["id"] {
            let idStr: String
            switch idVal {
            case .number(let val):
                idStr = String(Int(val))
            case .string(let val):
                idStr = val
            default:
                return
            }

            if let pending = pendingRequests.removeValue(forKey: idStr) {
                pending.cancelTasks()
                if let errorVal = message["error"] {
                    let errMsg = errorVal.objectValue?["message"]?.stringValue ?? "未知 MCP 错误"
                    pending.continuation.resume(throwing: AppError.database(errMsg))
                } else if let resultVal = message["result"] {
                    pending.continuation.resume(returning: resultVal)
                } else {
                    pending.continuation.resume(returning: .null)
                }
            }
        }
    }

    private func completePendingRequest(id: String, result: LLMJSONValue) {
        guard let pending = pendingRequests.removeValue(forKey: id) else {
            return
        }
        pending.cancelTasks()
        pending.continuation.resume(returning: result)
    }

    private func failPendingRequest(id: String, error: Error) {
        guard let pending = pendingRequests.removeValue(forKey: id) else {
            return
        }
        pending.cancelTasks()
        pending.continuation.resume(throwing: error)
    }
}

private struct StreamableHTTPSessionExpiredError: Error, LocalizedError {
    var errorDescription: String? {
        "MCP HTTP 会话已过期"
    }
}
