//
//  LocalBrowserConnectorHTTPServer.swift
//  PaperReaderCore
//
//  作用：提供本地回环 HTTP 服务接收 Chrome 浏览器插件查询文件夹列表、抓取论文入库及保存后切换目标文件夹请求。
//  运行：由 AppContainer 在应用启动时拉起，默认监听 127.0.0.1:23192（支持设置页动态重启换端口）。
//  输入：来自 chrome-extension:// 或本机的 HTTP 请求（GET /health、GET /connector/ping、GET /connector/folders、POST /connector/savePaper、POST /connector/assignFolder）。
//  输出：JSON 响应、入库/移动后的 Paper 状态及最近一次保存文件夹 ID 的 UserDefaults 持久化。
//  注意事项：仅绑定 127.0.0.1 回环接口，并通过 UserDefaults 持久化自定义端口与最近使用的保存文件夹 ID。
//

import Foundation
import Network

public extension Notification.Name {
    /// 本地浏览器连接器监听状态或端口变化时广播，供设置页实时刷新。
    static let paperReaderBrowserConnectorDidChange = Notification.Name("PaperReader.BrowserConnectorDidChange")
}

public final class LocalBrowserConnectorHTTPServer: @unchecked Sendable {
    public static let defaultPort: UInt16 = 23192
    public static let portUserDefaultsKey = "PaperReader.browserConnectorPort"
    public static let lastFolderIDUserDefaultsKey = "PaperReader.browserConnectorLastFolderID"

    private var currentPort: UInt16
    private let queue = DispatchQueue(label: "PaperReader.BrowserConnectorHTTPServer")
    private let userDefaults: UserDefaults
    private let listFoldersHandler: (@Sendable () async throws -> [Folder])?
    private let assignFolderHandler: (@Sendable (_ paperID: String, _ previousFolderID: String?, _ targetFolderID: String?) async throws -> Void)?
    private let importHandler: @Sendable (BrowserConnectorCapture) async throws -> Paper
    private var listener: NWListener?
    private var lastStartError: String?

    public init(
        port: UInt16 = LocalBrowserConnectorHTTPServer.defaultPort,
        userDefaults: UserDefaults = .standard,
        listFoldersHandler: (@Sendable () async throws -> [Folder])? = nil,
        assignFolderHandler: (@Sendable (_ paperID: String, _ previousFolderID: String?, _ targetFolderID: String?) async throws -> Void)? = nil,
        importHandler: @escaping @Sendable (BrowserConnectorCapture) async throws -> Paper
    ) {
        self.currentPort = port
        self.userDefaults = userDefaults
        self.listFoldersHandler = listFoldersHandler
        self.assignFolderHandler = assignFolderHandler
        self.importHandler = importHandler
    }

    deinit {
        listener?.stateUpdateHandler = nil
        listener?.newConnectionHandler = nil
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

    public static func loadLastSavedFolderID(userDefaults: UserDefaults = .standard) -> String? {
        guard let raw = userDefaults.string(forKey: lastFolderIDUserDefaultsKey) else {
            return nil
        }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    public static func saveLastSavedFolderID(_ folderID: String?, userDefaults: UserDefaults = .standard) {
        if let trimmed = folderID?.trimmingCharacters(in: .whitespacesAndNewlines),
           !trimmed.isEmpty {
            userDefaults.set(trimmed, forKey: lastFolderIDUserDefaultsKey)
        } else {
            userDefaults.removeObject(forKey: lastFolderIDUserDefaultsKey)
        }
    }

    private func loadLastFolderID() -> String? {
        queue.sync {
            Self.loadLastSavedFolderID(userDefaults: userDefaults)
        }
    }

    private func saveLastFolderID(_ folderID: String?) {
        queue.sync {
            Self.saveLastSavedFolderID(folderID, userDefaults: userDefaults)
        }
    }

    public var port: UInt16 {
        queue.sync { currentPort }
    }

    public var endpointURL: URL {
        URL(string: "http://127.0.0.1:\(port)")!
    }

    static func validateHealthResponse(_ data: Data, expectedPort: UInt16) throws {
        struct Health: Decodable {
            let ok: Bool
            let app: String
            let port: UInt16
        }
        guard let health = try? JSONDecoder().decode(Health.self, from: data),
              health.ok, health.app == AppBranding.displayName, health.port == expectedPort else {
            throw AppError.validation("端口 \(expectedPort) 未返回有效的连接器状态。")
        }
    }

    func checkHealth() async throws -> (port: UInt16, latencyMs: Int) {
        let url = endpointURL.appendingPathComponent("health")
        guard let rawPort = url.port, let expectedPort = UInt16(exactly: rawPort) else {
            throw AppError.validation("连接器端口无效。")
        }
        let request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 3)
        let start = Date()
        let (data, response) = try await URLSession.shared.data(for: request)
        try Task.checkCancellation()
        guard let http = response as? HTTPURLResponse, http.url == url, http.statusCode == 200 else {
            throw AppError.validation("连接器未正常响应。")
        }
        try Self.validateHealthResponse(data, expectedPort: expectedPort)
        return (expectedPort, max(1, Int(Date().timeIntervalSince(start) * 1_000)))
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
            listener?.stateUpdateHandler = nil
            listener?.newConnectionHandler = nil
            listener?.cancel()
            listener = nil
            currentPort = newPort
            lastStartError = nil
            try startLocked()
            Self.savePort(newPort, userDefaults: userDefaults)
        }
        postStateDidChange()
    }

    /// 重启并等待 NWListener 真正进入 `.ready` 后再持久化新端口；若端口冲突或绑定失败，则保持旧端口监听不受影响。
    public func restartAndVerify(
        port newPort: UInt16,
        userDefaults: UserDefaults = .standard,
        timeoutNanoseconds: UInt64 = 3_000_000_000
    ) async throws {
        _ = try Self.validatePort(Int(newPort))

        let alreadyRunningOnTarget: Bool = queue.sync {
            newPort == currentPort && listener != nil && lastStartError == nil
        }
        if alreadyRunningOnTarget {
            Self.savePort(newPort, userDefaults: userDefaults)
            postStateDidChange()
            return
        }

        let candidateListener = try makeUnstartedListener(port: newPort)

        final class AttemptGate: @unchecked Sendable {
            private let lock = NSLock()
            private var finished = false
            private var timeoutWork: DispatchWorkItem?
            private let continuation: CheckedContinuation<Void, Error>

            init(_ continuation: CheckedContinuation<Void, Error>) {
                self.continuation = continuation
            }

            func setTimeoutWork(_ work: DispatchWorkItem) {
                lock.lock()
                if finished {
                    lock.unlock()
                    work.cancel()
                    return
                }
                timeoutWork = work
                lock.unlock()
            }

            func claim() -> Bool {
                lock.lock()
                guard !finished else {
                    lock.unlock()
                    return false
                }
                finished = true
                let work = timeoutWork
                timeoutWork = nil
                lock.unlock()
                work?.cancel()
                return true
            }

            func resume(_ result: Result<Void, Error>) {
                switch result {
                case .success:
                    continuation.resume()
                case .failure(let error):
                    continuation.resume(throwing: error)
                }
            }
        }

        do {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                let gate = AttemptGate(continuation)

                queue.async { [weak self] in
                    guard let self else {
                        candidateListener.stateUpdateHandler = nil
                        candidateListener.newConnectionHandler = nil
                        candidateListener.cancel()
                        if gate.claim() {
                            gate.resume(.failure(AppError.validation("本地连接器已释放。")))
                        }
                        return
                    }

                    let failCandidate: @Sendable (String) -> Void = { [weak self] reason in
                        candidateListener.stateUpdateHandler = nil
                        candidateListener.newConnectionHandler = nil
                        candidateListener.cancel()
                        if let self, self.listener == nil {
                            self.lastStartError = reason
                        }
                        if gate.claim() {
                            gate.resume(.failure(AppError.validation("无法在 127.0.0.1:\(newPort) 启动本地服务：\(reason)")))
                        }
                    }

                    candidateListener.stateUpdateHandler = { [weak self] state in
                        guard let self else {
                            candidateListener.stateUpdateHandler = nil
                            candidateListener.newConnectionHandler = nil
                            candidateListener.cancel()
                            if gate.claim() {
                                gate.resume(.failure(AppError.validation("本地连接器已释放。")))
                            }
                            return
                        }
                        switch state {
                        case .ready:
                            guard gate.claim() else {
                                candidateListener.stateUpdateHandler = nil
                                candidateListener.newConnectionHandler = nil
                                candidateListener.cancel()
                                return
                            }
                            if let previousListener = self.listener, previousListener !== candidateListener {
                                previousListener.stateUpdateHandler = nil
                                previousListener.newConnectionHandler = nil
                                previousListener.cancel()
                            }
                            self.attachPermanentHandlersLocked(to: candidateListener, notifyReady: false)
                            self.listener = candidateListener
                            self.currentPort = newPort
                            self.lastStartError = nil
                            gate.resume(.success(()))
                        case .failed(let error):
                            failCandidate(error.localizedDescription)
                        case .waiting(let error):
                            if case .posix(let code) = error,
                               code == .EADDRINUSE || code == .EACCES || code == .EADDRNOTAVAIL {
                                failCandidate(error.localizedDescription)
                            }
                        case .cancelled:
                            if gate.claim() {
                                gate.resume(.failure(AppError.validation("端口 127.0.0.1:\(newPort) 启动被取消。")))
                            }
                        default:
                            break
                        }
                    }

                    let timeoutWork = DispatchWorkItem {
                        guard gate.claim() else { return }
                        candidateListener.stateUpdateHandler = nil
                        candidateListener.newConnectionHandler = nil
                        candidateListener.cancel()
                        gate.resume(.failure(AppError.validation("等待端口 127.0.0.1:\(newPort) 就绪超时。")))
                    }
                    gate.setTimeoutWork(timeoutWork)
                    self.queue.asyncAfter(
                        deadline: .now() + .nanoseconds(Int(min(timeoutNanoseconds, UInt64(Int.max)))),
                        execute: timeoutWork
                    )

                    candidateListener.start(queue: self.queue)
                }
            }
            Self.savePort(newPort, userDefaults: userDefaults)
            postStateDidChange()
        } catch {
            postStateDidChange()
            throw error
        }
    }

    private func postStateDidChange() {
        DispatchQueue.main.async {
            NotificationCenter.default.post(name: .paperReaderBrowserConnectorDidChange, object: nil)
        }
    }

    private func startLocked() throws {
        _ = try makeAndStartListenerLocked(notifyReady: true)
    }

    private func makeUnstartedListener(port targetPort: UInt16) throws -> NWListener {
        guard let nwPort = NWEndpoint.Port(rawValue: targetPort) else {
            throw AppError.validation("无效的本地连接器端口。")
        }

        let parameters = NWParameters.tcp
        parameters.allowLocalEndpointReuse = false
        parameters.requiredLocalEndpoint = .hostPort(
            host: NWEndpoint.Host("127.0.0.1"),
            port: nwPort
        )

        return try NWListener(using: parameters)
    }

    private func attachPermanentHandlersLocked(to targetListener: NWListener, notifyReady: Bool) {
        targetListener.newConnectionHandler = { [weak self] connection in
            self?.handle(connection: connection)
        }
        targetListener.stateUpdateHandler = { [weak self, weak targetListener] state in
            guard let self, let targetListener else {
                return
            }
            switch state {
            case .ready:
                if self.listener === targetListener {
                    self.lastStartError = nil
                    if notifyReady {
                        self.postStateDidChange()
                    }
                }
            case .failed(let error):
                if self.listener === targetListener {
                    self.lastStartError = error.localizedDescription
                    self.listener = nil
                    self.postStateDidChange()
                }
            case .cancelled:
                if self.listener === targetListener {
                    self.listener = nil
                    self.postStateDidChange()
                }
            default:
                break
            }
        }
    }

    @discardableResult
    private func makeAndStartListenerLocked(notifyReady: Bool) throws -> NWListener {
        if let existing = listener {
            return existing
        }

        let createdListener: NWListener
        do {
            createdListener = try makeUnstartedListener(port: currentPort)
        } catch {
            lastStartError = error.localizedDescription
            postStateDidChange()
            throw error
        }
        attachPermanentHandlersLocked(to: createdListener, notifyReady: notifyReady)
        lastStartError = nil
        createdListener.start(queue: queue)
        self.listener = createdListener
        return createdListener
    }

    public func stop() {
        queue.sync {
            listener?.stateUpdateHandler = nil
            listener?.newConnectionHandler = nil
            listener?.cancel()
            listener = nil
        }
        postStateDidChange()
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

    public func handleHTTPRequestData(_ data: Data) async -> Data {
        guard case .complete(let request) = HTTPRequest.parse(data: data) else {
            return HTTPResponse.json(status: 400, object: ["ok": false, "error": "Invalid HTTP request"]).data
        }
        return await route(request).data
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
                    "apiVersion": 2,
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
                    "apiVersion": 2
                ],
                origin: request.headers["origin"]
            )
        }

        if request.method == "GET", request.path == "/connector/folders" {
            return await handleListFolders(origin: request.headers["origin"])
        }

        if request.method == "POST", request.path == "/connector/savePaper" {
            return await handleSavePaper(request)
        }

        if request.method == "POST", request.path == "/connector/assignFolder" {
            return await handleAssignFolder(request)
        }

        return .json(status: 404, object: ["ok": false, "error": "Not found"], origin: request.headers["origin"])
    }

    private func handleListFolders(origin: String?) async -> HTTPResponse {
        do {
            let folders = try await (listFoldersHandler?() ?? [])
            let flattened = FolderHierarchy.flattenedTree(from: folders)
            let storedLastID = loadLastFolderID()
            let effectiveLastID: String?
            if let storedLastID, flattened.contains(where: { $0.id == storedLastID }) {
                effectiveLastID = storedLastID
            } else {
                if storedLastID != nil {
                    saveLastFolderID(nil)
                }
                effectiveLastID = nil
            }

            let folderObjects: [[String: Any]] = flattened.map { item in
                [
                    "id": item.id,
                    "name": item.folder.name,
                    "parentFolderID": item.folder.parentFolderID ?? NSNull(),
                    "depth": item.depth,
                    "path": item.path
                ]
            }

            return .json(
                status: 200,
                object: [
                    "ok": true,
                    "lastFolderID": effectiveLastID ?? NSNull(),
                    "folders": folderObjects
                ],
                origin: origin
            )
        } catch {
            return .json(
                status: 500,
                object: [
                    "ok": false,
                    "error": error.localizedDescription
                ],
                origin: origin
            )
        }
    }

    private func handleSavePaper(_ request: HTTPRequest) async -> HTTPResponse {
        guard request.contentType.hasPrefix("application/json") else {
            return .json(status: 415, object: ["ok": false, "error": "Expected application/json"], origin: request.headers["origin"])
        }

        do {
            let payload = try JSONDecoder().decode(SavePaperPayload.self, from: request.body)
            let capture = try payload.capture()
            let paper = try await importHandler(capture)
            if payload.hasExplicitFolderSelection {
                saveLastFolderID(capture.targetFolderID)
            }
            return .json(
                status: 201,
                object: [
                    "ok": true,
                    "paperID": paper.id,
                    "title": paper.title,
                    "folderID": capture.targetFolderID ?? NSNull()
                ],
                origin: request.headers["origin"]
            )
        } catch AppError.notFound(let message) {
            return .json(
                status: 404,
                object: [
                    "ok": false,
                    "error": message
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

    private func handleAssignFolder(_ request: HTTPRequest) async -> HTTPResponse {
        guard request.contentType.hasPrefix("application/json") else {
            return .json(status: 415, object: ["ok": false, "error": "Expected application/json"], origin: request.headers["origin"])
        }

        do {
            let payload = try JSONDecoder().decode(AssignFolderPayload.self, from: request.body)
            let assignment = try payload.validated()
            guard let assignFolderHandler else {
                throw AppError.validation("当前服务端不支持移动文件夹。")
            }
            try await assignFolderHandler(assignment.paperID, assignment.previousFolderID, assignment.targetFolderID)
            saveLastFolderID(assignment.targetFolderID)
            return .json(
                status: 200,
                object: [
                    "ok": true,
                    "paperID": assignment.paperID,
                    "folderID": assignment.targetFolderID ?? NSNull()
                ],
                origin: request.headers["origin"]
            )
        } catch AppError.notFound(let message) {
            return .json(
                status: 404,
                object: [
                    "ok": false,
                    "error": message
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
    let folderID: String?
    let folderId: String?
    let targetFolderID: String?
    let hasExplicitFolderSelection: Bool

    private enum CodingKeys: String, CodingKey {
        case pageURL
        case sourceURL
        case pdfURL
        case pdfUrl
        case title
        case authors
        case author
        case year
        case venue
        case doi
        case abstract
        case tags
        case fileName
        case folderID
        case folderId
        case targetFolderID
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        pageURL = try container.decodeIfPresent(String.self, forKey: .pageURL)
        sourceURL = try container.decodeIfPresent(String.self, forKey: .sourceURL)
        pdfURL = try container.decodeIfPresent(String.self, forKey: .pdfURL)
        pdfUrl = try container.decodeIfPresent(String.self, forKey: .pdfUrl)
        title = try container.decodeIfPresent(String.self, forKey: .title)
        authors = try container.decodeIfPresent([String].self, forKey: .authors)
        author = try container.decodeIfPresent(String.self, forKey: .author)
        year = try container.decodeIfPresent(Int.self, forKey: .year)
        venue = try container.decodeIfPresent(String.self, forKey: .venue)
        doi = try container.decodeIfPresent(String.self, forKey: .doi)
        abstract = try container.decodeIfPresent(String.self, forKey: .abstract)
        tags = try container.decodeIfPresent([String].self, forKey: .tags)
        fileName = try container.decodeIfPresent(String.self, forKey: .fileName)
        folderID = try container.decodeIfPresent(String.self, forKey: .folderID)
        folderId = try container.decodeIfPresent(String.self, forKey: .folderId)
        targetFolderID = try container.decodeIfPresent(String.self, forKey: .targetFolderID)
        hasExplicitFolderSelection = container.contains(.folderID)
            || container.contains(.folderId)
            || container.contains(.targetFolderID)
    }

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
            suggestedFileName: trimmed(fileName),
            targetFolderID: firstNonEmpty(folderID, folderId, targetFolderID)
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

private struct AssignFolderPayload: Decodable {
    let paperID: String?
    let paperId: String?
    let previousFolderID: String?
    let previousFolderId: String?
    let targetFolderID: String?
    let targetFolderId: String?
    let folderID: String?
    let folderId: String?

    func validated() throws -> (paperID: String, previousFolderID: String?, targetFolderID: String?) {
        guard let resolvedPaperID = firstNonEmpty(paperID, paperId) else {
            throw AppError.validation("请求缺少论文 ID。")
        }
        return (
            paperID: resolvedPaperID,
            previousFolderID: firstNonEmpty(previousFolderID, previousFolderId),
            targetFolderID: firstNonEmpty(targetFolderID, targetFolderId, folderID, folderId)
        )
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
        case 500: return "Internal Server Error"
        default: return "OK"
        }
    }
}
