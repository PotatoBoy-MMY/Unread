//
//  MCPClient.swift
//  PaperReaderCore
//
//  作用：实现 MCP 协议的 stdio 子进程与远程 Streamable HTTP 传输客户端，作为 actor 确保并发安全。
//  运行：被 DefaultMCPService 管理，按传输类型通过标准输入输出或 HTTP POST JSON-RPC 2.0/SSE 通信。
//  输入：MCPServer 配置、已解密环境变量及工具名与 JSON 参数。
//  输出：发现的 LLMTool 列表、执行后的 LLMToolResult 与连接状态诊断信息。
//  注意事项：Streamable HTTP 自动维护 Mcp-Session-Id 会话头，并兼容 application/json 与 text/event-stream 响应。
//

import Foundation

public actor MCPClient {
    private struct PendingRequest {
        let continuation: CheckedContinuation<LLMJSONValue, Error>
        let timeoutTask: Task<Void, Never>
    }

    private let server: MCPServer
    private let resolvedEnvironment: [String: String]
    private let urlSession: URLSession
    private var process: Process?
    private var stdinHandle: FileHandle?
    private var activeTask: Task<Void, Never>?
    private var pendingRequests: [String: PendingRequest] = [:]
    private var nextRequestID: Int = 1
    private var httpEndpointURL: URL?
    private var mcpSessionID: String?
    private var statusUpdatedAt: Date = Date()
    
    private(set) public var status: String = "disconnected"
    private(set) public var toolsList: [LLMTool] = []
    private(set) public var errorMessage: String?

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
        urlSession: URLSession = .shared
    ) {
        self.server = server
        self.resolvedEnvironment = resolvedEnvironment
        self.urlSession = urlSession
    }

    public func runtimeStatus() -> MCPServerRuntimeStatus {
        let state: MCPServerConnectionState
        switch status {
        case "connected":
            state = .connected
        case "connecting":
            state = .connecting
        case "error":
            state = .failed
        default:
            state = .disconnected
        }
        return MCPServerRuntimeStatus(
            serverID: server.id,
            serverName: server.name,
            state: state,
            toolNames: toolsList.map(\.name),
            lastError: errorMessage,
            updatedAt: statusUpdatedAt
        )
    }

    public func connect() async throws {
        guard status == "disconnected" || status == "error" else { return }
        status = "connecting"
        statusUpdatedAt = Date()
        errorMessage = nil

        switch server.transportType {
        case .stdio:
            try await connectStdio()
        case .streamableHTTP:
            try await connectStreamableHTTP()
        case .sse:
            let error = AppError.validation("暂不支持启用远程 SSE MCP 服务。")
            status = "error"
            errorMessage = error.localizedDescription
            statusUpdatedAt = Date()
            throw error
        }
    }

    private func connectStdio() async throws {
        let launchConfiguration: MCPServerSecurityPolicy.LaunchConfiguration
        do {
            launchConfiguration = try MCPServerSecurityPolicy.launchConfiguration(for: server, environment: resolvedEnvironment)
        } catch {
            status = "error"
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
            status = "error"
            let msg = "启动子进程失败: \(error.localizedDescription)"
            errorMessage = msg
            statusUpdatedAt = Date()
            throw AppError.database(msg)
        }

        self.process = process
        self.stdinHandle = stdinPipe.fileHandleForWriting

        // 启动后台读取 Task
        let stdoutHandle = stdoutPipe.fileHandleForReading
        let stderrHandle = stderrPipe.fileHandleForReading
        
        self.activeTask = Task { [weak self] in
            await self?.startListening(stdoutHandle: stdoutHandle, stderrHandle: stderrHandle)
        }

        // 开始握手初始化
        do {
            try await performHandshake()
            status = "connected"
            statusUpdatedAt = Date()
        } catch {
            status = "error"
            errorMessage = "MCP 握手失败: \(error.localizedDescription)"
            statusUpdatedAt = Date()
            await cleanupResources(resetStatus: false)
            throw error
        }
    }

    private func connectStreamableHTTP() async throws {
        let endpointURL: URL
        do {
            endpointURL = try MCPServerSecurityPolicy.validatedEndpointURL(for: server)
        } catch {
            status = "error"
            errorMessage = error.localizedDescription
            statusUpdatedAt = Date()
            throw error
        }

        self.httpEndpointURL = endpointURL
        self.mcpSessionID = nil

        do {
            try await performHandshake()
            status = "connected"
            statusUpdatedAt = Date()
        } catch {
            status = "error"
            errorMessage = "Streamable HTTP 握手失败: \(error.localizedDescription)"
            statusUpdatedAt = Date()
            await cleanupResources(resetStatus: false)
            throw error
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

        // 取消所有挂起的请求
        for pending in pendingRequests.values {
            pending.timeoutTask.cancel()
            pending.continuation.resume(throwing: AppError.database(pendingFailureMessage))
        }
        pendingRequests.removeAll()
        toolsList = []

        try? stdinHandle?.close()
        stdinHandle = nil

        if let process = process, process.isRunning {
            process.terminate()
        }
        process = nil
        httpEndpointURL = nil
        mcpSessionID = nil
        if resetStatus {
            status = "disconnected"
            errorMessage = nil
        }
        statusUpdatedAt = Date()
    }

    public func listTools() async throws -> [LLMTool] {
        guard status == "connected" else {
            throw AppError.database("MCP 尚未连接，当前状态: \(status)")
        }

        return try await fetchToolsList()
    }

    private func fetchToolsList() async throws -> [LLMTool] {
        let response = try await sendRequest(method: "tools/list", params: .object([:]))
        guard let obj = response.objectValue,
              let toolsArray = obj["tools"] else {
            throw AppError.database("tools/list 返回的格式不正确")
        }

        var decodedTools: [LLMTool] = []
        if case .array(let items) = toolsArray {
            for item in items {
                if let toolObj = item.objectValue,
                   let name = toolObj["name"]?.stringValue {
                    let description = toolObj["description"]?.stringValue ?? ""
                    let inputSchema = toolObj["inputSchema"] ?? .object([:])
                    decodedTools.append(LLMTool(
                        name: name,
                        description: description,
                        parameters: inputSchema,
                        strict: false
                    ))
                }
            }
        }

        self.toolsList = decodedTools
        return decodedTools
    }

    public func executeTool(
        name: String,
        arguments: [String: LLMJSONValue],
        toolCallID: String = UUID().uuidString
    ) async throws -> LLMToolResult {
        guard status == "connected" else {
            throw AppError.database("MCP 尚未连接，无法执行工具")
        }

        let response = try await sendRequest(
            method: "tools/call",
            params: .object([
                "name": .string(name),
                "arguments": .object(arguments)
            ])
        )

        guard let resultObj = response.objectValue else {
            throw AppError.database("tools/call 响应不是有效的对象")
        }

        let isError = resultObj["isError"]?.boolValue ?? false
        var contentText = ""

        if let contentArray = resultObj["content"] {
            if case .array(let items) = contentArray {
                for item in items {
                    if let itemObj = item.objectValue,
                       let type = itemObj["type"]?.stringValue,
                       type == "text",
                       let text = itemObj["text"]?.stringValue {
                        if !contentText.isEmpty {
                            contentText += "\n"
                        }
                        contentText += text
                    }
                }
            }
        }

        return LLMToolResult(
            toolCallID: toolCallID,
            toolName: name,
            content: contentText,
            isError: isError
        )
    }

    private func performHandshake() async throws {
        // 1. 发送 initialize 请求
        let initParams: LLMJSONValue = .object([
            "protocolVersion": .string("2024-11-05"),
            "capabilities": .object([
                "tools": .object([:])
            ]),
            "clientInfo": .object([
                "name": .string("PaperReaderAgent"),
                "version": .string("1.0.0")
            ])
        ])

        _ = try await sendRequest(method: "initialize", params: initParams)

        // 2. 发送 initialized 通知
        try await sendNotification(method: "notifications/initialized")
        
        // 3. 初始拉取工具列表（此时 status 尚为 connecting，直接走内部 fetchToolsList）
        _ = try await fetchToolsList()
    }

    private func sendRequest(method: String, params: LLMJSONValue) async throws -> LLMJSONValue {
        if server.transportType == .streamableHTTP {
            return try await sendHTTPJSONRPCRequest(method: method, params: params)
        }

        guard let stdinHandle else {
            throw AppError.database("标准输入流不可用")
        }

        let requestID = nextRequestID
        nextRequestID += 1

        let payload: [String: LLMJSONValue] = [
            "jsonrpc": .string("2.0"),
            "id": .number(Double(requestID)),
            "method": .string(method),
            "params": params
        ]

        let data = try JSONEncoder().encode(payload)
        guard var jsonString = String(data: data, encoding: .utf8) else {
            throw AppError.database("无法编码请求为 JSON")
        }
        jsonString += "\n"

        return try await withCheckedThrowingContinuation { continuation in
            let requestKey = String(requestID)
            let timeoutTask = Task { [requestKey] in
                try? await Task.sleep(nanoseconds: MCPServerSecurityPolicy.requestTimeoutNanoseconds)
                self.failPendingRequest(id: requestKey, error: AppError.database("MCP 请求超时。"))
            }
            pendingRequests[requestKey] = PendingRequest(
                continuation: continuation,
                timeoutTask: timeoutTask
            )
            
            do {
                if let stringData = jsonString.data(using: .utf8) {
                    try stdinHandle.write(contentsOf: stringData)
                } else {
                    timeoutTask.cancel()
                    continuation.resume(throwing: AppError.database("编码请求数据失败"))
                    pendingRequests.removeValue(forKey: requestKey)
                }
            } catch {
                timeoutTask.cancel()
                continuation.resume(throwing: error)
                pendingRequests.removeValue(forKey: requestKey)
            }
        }
    }

    private func sendNotification(method: String) async throws {
        if server.transportType == .streamableHTTP {
            try await sendHTTPJSONRPCNotification(method: method)
            return
        }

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

    private func sendHTTPJSONRPCRequest(method: String, params: LLMJSONValue) async throws -> LLMJSONValue {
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
        request.timeoutInterval = TimeInterval(MCPServerSecurityPolicy.requestTimeoutNanoseconds) / 1_000_000_000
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
        if let mcpSessionID, !mcpSessionID.isEmpty {
            request.setValue(mcpSessionID, forHTTPHeaderField: "Mcp-Session-Id")
        }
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
        // 读取 stderr 线程，防止由于缓冲区溢出导致挂起
        let stderrTask = Task {
            for try await line in stderrHandle.bytes.lines {
                guard !Task.isCancelled else { break }
                #if DEBUG
                print("[MCP Server Error Log] \(line)")
                #endif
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
                    #if DEBUG
                    print("[MCP Client Parse Error] 无法解析这一行: \(line) - 错误: \(error)")
                    #endif
                }
            }
        } catch {
            if !Task.isCancelled {
                readErrorDescription = "MCP 读取失败: \(error.localizedDescription)"
            }
            #if DEBUG
            print("[MCP Listening Loop Ended] 读取出错: \(error)")
            #endif
        }

        stderrTask.cancel()
        if !Task.isCancelled, (status == "connected" || process != nil) {
            let reason = readErrorDescription ?? "MCP 服务进程意外退出"
            if status == "connected" {
                status = "error"
                errorMessage = reason
            }
            await cleanupResources(resetStatus: false, pendingFailureMessage: reason)
        }
    }

    private func handleIncomingMessage(_ message: [String: LLMJSONValue]) {
        // 判断是否是响应回复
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
                pending.timeoutTask.cancel()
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

    private func failPendingRequest(id: String, error: Error) {
        guard let pending = pendingRequests.removeValue(forKey: id) else {
            return
        }
        pending.timeoutTask.cancel()
        pending.continuation.resume(throwing: error)
    }
}
