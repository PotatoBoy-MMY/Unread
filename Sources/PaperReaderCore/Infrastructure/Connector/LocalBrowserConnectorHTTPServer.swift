//
//  LocalBrowserConnectorHTTPServer.swift
//  PaperReaderCore
//
//  作用：提供本地回环 HTTP 服务接收 Chrome 浏览器插件抓取的论文元信息与 PDF 地址并入库。
//  运行：由 AppContainer 在应用启动时拉起，默认监听 127.0.0.1:23192（支持设置页动态重启换端口）。
//  输入：来自 chrome-extension:// 或本机的 HTTP 请求（GET /health、GET /connector/ping、POST /connector/savePaper）。
//  输出：JSON 响应及入库后的 Paper 实体标识。
//  注意事项：仅绑定 127.0.0.1 回环接口，并通过 UserDefaults 持久化自定义端口。
//

import Foundation
import Network

public final class LocalBrowserConnectorHTTPServer: @unchecked Sendable {
    public static let defaultPort: UInt16 = 23192
    public static let portUserDefaultsKey = "PaperReader.browserConnectorPort"

    private var currentPort: UInt16
    private let queue = DispatchQueue(label: "PaperReader.BrowserConnectorHTTPServer")
    private let importHandler: @Sendable (BrowserConnectorCapture) async throws -> Paper
    private var listener: NWListener?
    private var lastStartError: String?

    public init(
        port: UInt16 = LocalBrowserConnectorHTTPServer.defaultPort,
        importHandler: @escaping @Sendable (BrowserConnectorCapture) async throws -> Paper
    ) {
        self.currentPort = port
        self.importHandler = importHandler
    }

    deinit {
        listener?.cancel()
        listener = nil
    }

    public static func validatePort(_ rawValue: Int) throws -> UInt16 {
        guard (1024...65535).contains(rawValue) else {
            throw AppError.validation("本地连接器端口必须在 1024 到 65535 之间。")
        }
        return UInt16(rawValue)
    }

    public static func loadSavedPort(userDefaults: UserDefaults = .standard) -> UInt16 {
        guard let storedNumber = userDefaults.object(forKey: portUserDefaultsKey) as? NSNumber else {
            return defaultPort
        }
        return (try? validatePort(storedNumber.intValue)) ?? defaultPort
    }

    public static func savePort(_ port: UInt16, userDefaults: UserDefaults = .standard) {
        userDefaults.set(Int(port), forKey: portUserDefaultsKey)
    }

    public var port: UInt16 {
        queue.sync { currentPort }
    }

    public var endpointURL: URL {
        URL(string: "http://127.0.0.1:\(port)")!
    }

    public var isRunning: Bool {
        queue.sync { listener != nil && lastStartError == nil }
    }

    public var lastErrorMessage: String? {
        queue.sync { lastStartError }
    }

    public var statusDescription: String {
        queue.sync {
            if let lastStartError {
                return "未启动：\(lastStartError)"
            }
            return listener == nil ? "未启动" : "运行中"
        }
    }

    public func start() throws {
        try queue.sync {
            try startLocked()
        }
    }

    public func restart(port newPort: UInt16, userDefaults: UserDefaults = .standard) throws {
        _ = try Self.validatePort(Int(newPort))
        try queue.sync {
            listener?.cancel()
            listener = nil
            currentPort = newPort
            lastStartError = nil
            try startLocked()
            Self.savePort(newPort, userDefaults: userDefaults)
        }
    }

    private func startLocked() throws {
        guard listener == nil else {
            return
        }
        guard let nwPort = NWEndpoint.Port(rawValue: currentPort) else {
            let error = AppError.validation("无效的本地连接器端口。")
            lastStartError = error.localizedDescription
            throw error
        }

        let parameters = NWParameters.tcp
        parameters.allowLocalEndpointReuse = true
        parameters.requiredLocalEndpoint = .hostPort(
            host: NWEndpoint.Host("127.0.0.1"),
            port: nwPort
        )

        let createdListener: NWListener
        do {
            createdListener = try NWListener(using: parameters)
        } catch {
            lastStartError = error.localizedDescription
            throw error
        }
        createdListener.newConnectionHandler = { [weak self] connection in
            self?.handle(connection: connection)
        }
        createdListener.stateUpdateHandler = { [weak self, weak createdListener] state in
            guard let self, let createdListener else {
                return
            }
            switch state {
            case .ready:
                if self.listener === createdListener {
                    self.lastStartError = nil
                }
            case .failed(let error):
                self.lastStartError = error.localizedDescription
                if self.listener === createdListener {
                    self.listener = nil
                }
            case .cancelled:
                if self.listener === createdListener {
                    self.listener = nil
                }
            default:
                break
            }
        }
        lastStartError = nil
        createdListener.start(queue: queue)
        self.listener = createdListener
    }

    public func stop() {
        queue.sync {
            listener?.cancel()
            listener = nil
        }
    }

    private func handle(connection: NWConnection) {
        connection.start(queue: queue)
        receiveRequest(connection: connection, buffer: Data())
    }

    private func receiveRequest(connection: NWConnection, buffer: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 64 * 1024) { [weak self] data, _, isComplete, error in
            guard let self else {
                connection.cancel()
                return
            }

            if error != nil {
                connection.cancel()
                return
            }

            var nextBuffer = buffer
            if let data {
                nextBuffer.append(data)
            }

            switch HTTPRequest.parse(data: nextBuffer) {
            case .complete(let request):
                Task {
                    let response = await self.route(request)
                    self.send(response: response, connection: connection)
                }
                return
            case .invalid:
                self.send(response: .json(status: 400, object: ["ok": false, "error": "Invalid HTTP request"]), connection: connection)
                return
            case .incomplete:
                if nextBuffer.count > HTTPRequest.maxRequestBytes || isComplete {
                    self.send(response: .json(status: 400, object: ["ok": false, "error": "Invalid HTTP request"]), connection: connection)
                    return
                }
                self.receiveRequest(connection: connection, buffer: nextBuffer)
            }
        }
    }

    public static func isValidHTTPRequestData(_ data: Data) -> Bool {
        if case .invalid = HTTPRequest.parse(data: data) {
            return false
        }
        return true
    }

    private func route(_ request: HTTPRequest) async -> HTTPResponse {
        guard isAllowedOrigin(request.headers["origin"]) else {
            return .json(status: 403, object: ["ok": false, "error": "Origin is not allowed"], origin: request.headers["origin"])
        }

        if request.method == "OPTIONS" {
            return .empty(status: 204, origin: request.headers["origin"])
        }

        if request.method == "GET", request.path == "/health" {
            return .json(
                status: 200,
                object: [
                    "ok": true,
                    "app": AppBranding.displayName,
                    "apiVersion": 1,
                    "port": Int(port)
                ],
                origin: request.headers["origin"]
            )
        }

        if request.method == "GET", request.path == "/connector/ping" {
            return .json(
                status: 200,
                object: [
                    "ok": true,
                    "app": AppBranding.displayName,
                    "apiVersion": 1
                ],
                origin: request.headers["origin"]
            )
        }

        guard request.method == "POST", request.path == "/connector/savePaper" else {
            return .json(status: 404, object: ["ok": false, "error": "Not found"], origin: request.headers["origin"])
        }

        guard request.contentType.hasPrefix("application/json") else {
            return .json(status: 415, object: ["ok": false, "error": "Expected application/json"], origin: request.headers["origin"])
        }

        do {
            let payload = try JSONDecoder().decode(SavePaperPayload.self, from: request.body)
            let capture = try payload.capture()
            let paper = try await importHandler(capture)
            return .json(
                status: 201,
                object: [
                    "ok": true,
                    "paperID": paper.id,
                    "title": paper.title
                ],
                origin: request.headers["origin"]
            )
        } catch {
            return .json(
                status: 422,
                object: [
                    "ok": false,
                    "error": error.localizedDescription
                ],
                origin: request.headers["origin"]
            )
        }
    }

    private func isAllowedOrigin(_ origin: String?) -> Bool {
        guard let origin, !origin.isEmpty else {
            return true
        }
        return origin.hasPrefix("chrome-extension://")
    }

    private func send(response: HTTPResponse, connection: NWConnection) {
        connection.send(content: response.data, completion: .contentProcessed { _ in
            connection.cancel()
        })
    }
}

private struct SavePaperPayload: Decodable {
    let pageURL: String?
    let sourceURL: String?
    let pdfURL: String?
    let pdfUrl: String?
    let title: String?
    let authors: [String]?
    let author: String?
    let year: Int?
    let venue: String?
    let doi: String?
    let abstract: String?
    let tags: [String]?
    let fileName: String?

    func capture() throws -> BrowserConnectorCapture {
        guard let pdfURLString = firstNonEmpty(pdfURL, pdfUrl),
              let pdfURL = URL(string: pdfURLString) else {
            throw AppError.validation("浏览器抓取请求缺少 PDF 地址。")
        }

        let page = firstNonEmpty(pageURL, sourceURL).flatMap(URL.init(string:))
        let metadata = PaperMetadata(
            title: trimmed(title),
            authors: normalizedAuthors,
            year: year,
            venue: trimmed(venue),
            doi: trimmed(doi),
            abstract: trimmed(abstract),
            tags: tags?.compactMap(trimmed) ?? []
        )

        return BrowserConnectorCapture(
            pageURL: page,
            pdfURL: pdfURL,
            metadata: metadata,
            suggestedFileName: trimmed(fileName)
        )
    }

    private var normalizedAuthors: [String] {
        if let authors, !authors.isEmpty {
            return authors.compactMap(trimmed)
        }

        guard let author else {
            return []
        }

        return author
            .split { separator in
                separator == ";" || separator == "," || separator == "\n"
            }
            .compactMap { trimmed(String($0)) }
    }

    private func firstNonEmpty(_ values: String?...) -> String? {
        values.compactMap(trimmed).first
    }

    private func trimmed(_ value: String?) -> String? {
        let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return trimmed.isEmpty ? nil : trimmed
    }
}

private struct HTTPRequest {
    static let maxRequestBytes = 2 * 1024 * 1024

    enum ParseResult {
        case complete(HTTPRequest)
        case incomplete
        case invalid
    }

    let method: String
    let path: String
    let headers: [String: String]
    let body: Data

    var contentType: String {
        headers["content-type"]?.lowercased() ?? ""
    }

    static func parse(data: Data) -> ParseResult {
        guard let headerRange = data.range(of: Data("\r\n\r\n".utf8)) else {
            return data.count > maxRequestBytes ? .invalid : .incomplete
        }

        let headerEnd = headerRange.upperBound
        let headerData = data[..<headerRange.lowerBound]
        guard let headerText = String(data: headerData, encoding: .utf8) else {
            return .invalid
        }

        let lines = headerText.components(separatedBy: "\r\n")
        guard let requestLine = lines.first else {
            return .invalid
        }

        let requestParts = requestLine.split(separator: " ")
        guard requestParts.count >= 2 else {
            return .invalid
        }

        var headers: [String: String] = [:]
        for line in lines.dropFirst() {
            guard let separator = line.firstIndex(of: ":") else {
                continue
            }
            let key = line[..<separator].trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            let value = line[line.index(after: separator)...].trimmingCharacters(in: .whitespacesAndNewlines)
            headers[key] = value
        }

        let length: Int
        if let rawLength = headers["content-length"] {
            guard let parsed = Int(rawLength), parsed >= 0, parsed <= maxRequestBytes else {
                return .invalid
            }
            length = parsed
        } else {
            length = 0
        }
        guard headerEnd <= data.count, data.count - headerEnd >= length else {
            return .incomplete
        }

        return .complete(HTTPRequest(
            method: String(requestParts[0]).uppercased(),
            path: String(requestParts[1].split(separator: "?", maxSplits: 1).first ?? ""),
            headers: headers,
            body: data[headerEnd..<(headerEnd + length)]
        ))
    }
}

private struct HTTPResponse {
    let data: Data

    static func empty(status: Int, origin: String?) -> HTTPResponse {
        make(status: status, body: Data(), contentType: "text/plain", origin: origin)
    }

    static func json(status: Int, object: [String: Any], origin: String? = nil) -> HTTPResponse {
        let body = (try? JSONSerialization.data(withJSONObject: object, options: [])) ?? Data()
        return make(status: status, body: body, contentType: "application/json; charset=utf-8", origin: origin)
    }

    private static func make(status: Int, body: Data, contentType: String, origin: String?) -> HTTPResponse {
        var lines = [
            "HTTP/1.1 \(status) \(reasonPhrase(for: status))",
            "Content-Type: \(contentType)",
            "Content-Length: \(body.count)",
            "Connection: close",
            "Access-Control-Allow-Methods: GET, POST, OPTIONS",
            "Access-Control-Allow-Headers: Content-Type"
        ]

        if let origin, origin.hasPrefix("chrome-extension://") {
            lines.append("Access-Control-Allow-Origin: \(origin)")
        }

        let header = lines.joined(separator: "\r\n") + "\r\n\r\n"
        var data = Data(header.utf8)
        data.append(body)
        return HTTPResponse(data: data)
    }

    private static func reasonPhrase(for status: Int) -> String {
        switch status {
        case 200: return "OK"
        case 201: return "Created"
        case 204: return "No Content"
        case 400: return "Bad Request"
        case 403: return "Forbidden"
        case 404: return "Not Found"
        case 415: return "Unsupported Media Type"
        case 422: return "Unprocessable Content"
        default: return "OK"
        }
    }
}
