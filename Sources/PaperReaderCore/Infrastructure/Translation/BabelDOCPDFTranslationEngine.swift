//
//  BabelDOCPDFTranslationEngine.swift
//  PaperReaderCore
//
//  作用：托管 BabelDOC / PDFMathTranslate-next Python sidecar，提供保留原始论文版面的高质量 PDF 全文翻译能力。
//  运行：由 TranslatePaperFullTextUseCase 与 PreparePDFTranslationEngineUseCase 调度，在独立子进程中执行 JSON Lines 协议。
//  输入：PDFFullTextTranslationRequest（源 PDF、目标语言、可选页码范围）及 TranslationSettings（含术语表与模型配置）。
//  输出：双语对照与纯译文 PDF 产物及实时翻译进度流。
//  注意事项：支持 Google、Microsoft（国内免 VPN）、OpenAI 兼容接口（含本地无密钥端点）及经由 sidecar 本地协议桥接的 Anthropic / Gemini 原生接口。
//

import Foundation
import PDFKit

/// 高质量排版引擎（BabelDOC / PDFMathTranslate-next）的宿主实现。
///
/// 设计约束：
/// - 引擎以独立 Python 子进程运行，主进程只通过 JSON Lines 协议通信，不链接任何 Python 运行时。
/// - 运行时安装在 Application Support 下，不写入仓库，也不要求用户手工执行命令。
/// - API Key 通过 0600 权限的任务文件传入，不出现在命令行参数里（避免被 `ps` 读取）。
public struct BabelDOCPDFTranslationEngine: PDFFullTextTranslationEngineProviding {
    private enum Layout {
        static let engineFolderName = "pdf2zh-venv"
        static let readyMarkerName = ".paperreader-engine-ready"
        static let probeTimeout: TimeInterval = 60
    }

    private let rootDirectory: URL
    private let settingsRepository: TranslationSettingsRepository
    private let keychainService: KeychainService
    private var fileManager: FileManager { .default }

    public init(
        settingsRepository: TranslationSettingsRepository,
        keychainService: KeychainService,
        rootDirectory: URL? = nil
    ) {
        self.settingsRepository = settingsRepository
        self.keychainService = keychainService
        self.rootDirectory = rootDirectory ?? Self.defaultRootDirectory(fileManager: .default)
    }

    private static func defaultRootDirectory(fileManager: FileManager) -> URL {
        let base = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? fileManager.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support")
        return base
            .appendingPathComponent("PaperReader", isDirectory: true)
            .appendingPathComponent("Engines", isDirectory: true)
    }

    // MARK: - 路径

    private var venvDirectory: URL {
        rootDirectory.appendingPathComponent(Layout.engineFolderName, isDirectory: true)
    }

    private var pythonURL: URL {
        venvDirectory.appendingPathComponent("bin/python")
    }

    private var readyMarkerURL: URL {
        venvDirectory.appendingPathComponent(Layout.readyMarkerName)
    }

    private var scriptURL: URL? {
        AppResourceBundle.current().url(
            forResource: "pdf_translate_sidecar",
            withExtension: "py",
            subdirectory: "pdf-translation"
        )
    }

    private var requirementsURL: URL? {
        AppResourceBundle.current().url(
            forResource: "requirements",
            withExtension: "txt",
            subdirectory: "pdf-translation"
        )
    }

    // MARK: - 状态

    public func status() async -> PDFTranslationEngineStatus {
        guard scriptURL != nil else {
            return PDFTranslationEngineStatus(
                state: .broken,
                detail: "应用包内缺少翻译引擎脚本，请重新构建应用。"
            )
        }
        guard fileManager.isExecutableFile(atPath: pythonURL.path) else {
            return PDFTranslationEngineStatus(
                state: .notInstalled,
                detail: "尚未安装高质量排版引擎。安装后全文翻译会保留原始版面、公式与图表位置。"
            )
        }
        guard fileManager.fileExists(atPath: readyMarkerURL.path) else {
            return PDFTranslationEngineStatus(
                state: .broken,
                detail: "引擎运行时存在但未完成初始化，建议重新安装。"
            )
        }
        let version = (try? String(contentsOf: readyMarkerURL, encoding: .utf8))?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return PDFTranslationEngineStatus(
            state: .ready,
            version: version?.isEmpty == false ? version : nil,
            detail: "高质量排版引擎已就绪。"
        )
    }

    // MARK: - 安装

    public func prepare(
        progress: @escaping @Sendable (Double, String) async -> Void
    ) async throws {
        guard let scriptURL, let requirementsURL else {
            throw AppError.validation("应用包内缺少翻译引擎资源，请重新构建应用。")
        }
        try fileManager.createDirectory(at: rootDirectory, withIntermediateDirectories: true)

        await progress(0.02, "查找 Python 运行时…")
        let installer = RuntimeInstaller(fileManager: fileManager)
        let python = try installer.resolveBasePython()

        if !fileManager.isExecutableFile(atPath: pythonURL.path) {
            await progress(0.08, "创建独立 Python 环境…")
            try await installer.createVenv(at: venvDirectory, basePython: python)
        }

        await progress(0.18, "安装翻译引擎依赖（首次约需数分钟）…")
        try await installer.installRequirements(
            requirementsURL: requirementsURL,
            venvDirectory: venvDirectory
        ) { fraction, message in
            await progress(0.18 + fraction * 0.42, message)
        }

        await progress(0.62, "校验引擎…")
        _ = try await runProbe(scriptURL: scriptURL, timeout: Layout.probeTimeout)

        await progress(0.66, "下载版面模型与字体（首次约需数分钟）…")
        let job = SidecarJob(mode: "prepare")
        let output = try await runJob(
            job: job,
            scriptURL: scriptURL,
            onProgress: { fraction, message in
                await progress(0.66 + fraction * 0.32, message)
            },
            onLog: { _, _ in }
        )
        guard output.didFinish else {
            throw AppError.validation("引擎初始化未完成：\(output.failureMessage ?? "未知原因")")
        }

        let version = (try? await runProbe(scriptURL: scriptURL, timeout: Layout.probeTimeout)) ?? "unknown"
        try? version.write(to: readyMarkerURL, atomically: true, encoding: .utf8)
        await progress(1.0, "高质量排版引擎已就绪。")
    }

    // MARK: - 翻译

    public func translate(
        _ request: PDFFullTextTranslationRequest,
        progress: @escaping @Sendable (PDFTranslationProgress) async -> Void
    ) async throws -> PDFFullTextTranslationArtifacts {
        guard let scriptURL else {
            throw AppError.validation("应用包内缺少翻译引擎脚本，请重新构建应用。")
        }
        guard fileManager.isExecutableFile(atPath: pythonURL.path) else {
            throw AppError.validation("高质量排版引擎尚未安装，请先在「设置 → 翻译」中安装。")
        }

        let settings = try await settingsRepository.load()
        let engine = try makeEngineConfiguration(settings: settings)
        let glossaryEntries = settings.glossary.compactMap { entry -> SidecarJob.GlossaryEntry? in
            let source = entry.sourceTerm.trimmingCharacters(in: .whitespacesAndNewlines)
            let target = entry.targetTerm.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !source.isEmpty, !target.isEmpty else {
                return nil
            }
            return SidecarJob.GlossaryEntry(source: source, target: target)
        }

        try fileManager.createDirectory(at: request.outputDirectory, withIntermediateDirectories: true)
        let job = SidecarJob(
            mode: "translate",
            inputPDF: request.sourceURL.path,
            outputDirectory: request.outputDirectory.path,
            langIn: Self.sourceLanguage(for: request.sourceURL, targetLanguage: request.targetLanguage),
            langOut: request.targetLanguage,
            pages: request.pages,
            engine: engine,
            output: SidecarJob.Output(dual: true, mono: true),
            glossary: glossaryEntries.isEmpty ? nil : glossaryEntries
        )

        await progress(PDFTranslationProgress(phase: .extracting, stageLabel: "启动翻译引擎", fraction: 0))

        let result = try await runJob(
            job: job,
            scriptURL: scriptURL,
            onProgress: { fraction, message in
                await progress(Self.mapProgress(fraction: fraction, label: message))
            },
            onLog: { level, message in
                guard level == "error" else { return }
                await progress(PDFTranslationProgress(
                    phase: .translating,
                    stageLabel: message,
                    fraction: nil
                ))
            }
        )

        guard result.didFinish else {
            throw AppError.validation(result.failureMessage ?? "翻译引擎未能生成 PDF。")
        }

        let dual = try adopt(result.dualPDFPath, suffix: "双语对照", in: request.outputDirectory)
        let mono = try adopt(result.monoPDFPath, suffix: "纯译文", in: request.outputDirectory)
        guard dual != nil || mono != nil else {
            throw AppError.validation("翻译引擎没有输出可用的 PDF 文件。")
        }

        let pageCount = [mono, dual]
            .compactMap { $0 }
            .compactMap { PDFDocument(url: $0)?.pageCount }
            .first ?? 0

        return PDFFullTextTranslationArtifacts(
            dualPDFURL: dual,
            monoPDFURL: mono,
            pageCount: pageCount,
            seconds: result.seconds
        )
    }

    // MARK: - 引擎配置

    public static func makeEngineConfiguration(
        settings: TranslationSettings,
        keychainService: KeychainService
    ) throws -> SidecarJob.Engine {
        switch settings.serviceKind {
        case .google:
            return SidecarJob.Engine(kind: "google", baseURL: nil, apiKey: nil, model: nil, temperature: nil)
        case .microsoft:
            let trimmedEndpoint = settings.microsoftEndpointURL?.trimmingCharacters(in: .whitespacesAndNewlines)
            let resolvedEndpoint = (trimmedEndpoint?.isEmpty == false) ? trimmedEndpoint : nil
            let trimmedRegion = settings.microsoftRegion?.trimmingCharacters(in: .whitespacesAndNewlines)
            let resolvedRegion = (trimmedRegion?.isEmpty == false) ? trimmedRegion : nil
            let storedMicrosoftKey = try settings.microsoftAPIKeyRef.flatMap { apiKeyRef in
                try keychainService.readSecret(
                    service: KeychainConstants.translationService,
                    account: apiKeyRef
                )?.trimmingCharacters(in: .whitespacesAndNewlines)
            }
            let resolvedKey = (storedMicrosoftKey?.isEmpty == false) ? storedMicrosoftKey : nil
            return SidecarJob.Engine(
                kind: "microsoft",
                baseURL: resolvedKey == nil ? nil : (resolvedEndpoint ?? TranslationSettings.defaultMicrosoftEndpointURL),
                apiKey: resolvedKey,
                model: nil,
                temperature: nil,
                region: resolvedKey == nil ? nil : resolvedRegion
            )
        case .llm:
            let modelName = settings.llmModelName.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !modelName.isEmpty else {
                throw AppError.validation(
                    "高质量排版引擎使用 LLM 翻译时，需要先在「设置 → 翻译」中填写模型名。"
                )
            }

            let trimmedBaseURL = settings.llmBaseURL?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let resolvedBaseURL = trimmedBaseURL.isEmpty ? settings.llmProviderKind.defaultBaseURL : trimmedBaseURL
            guard !resolvedBaseURL.isEmpty else {
                throw AppError.validation(
                    "高质量排版引擎使用 LLM 翻译时，需要先在「设置 → 翻译」中配置接口地址。"
                )
            }

            let storedAPIKey = try settings.llmAPIKeyRef.flatMap { apiKeyRef in
                try keychainService.readSecret(
                    service: KeychainConstants.translationService,
                    account: apiKeyRef
                )?.trimmingCharacters(in: .whitespacesAndNewlines)
            }
            let isLocalEndpoint: Bool = {
                guard let host = URL(string: resolvedBaseURL)?.host?.lowercased() else {
                    return false
                }
                return host == "localhost" || host == "127.0.0.1" || host == "::1"
            }()
            let allowsKeyless = settings.llmProviderKind == .localOpenAI || isLocalEndpoint
            let resolvedAPIKey: String
            if let storedAPIKey, !storedAPIKey.isEmpty {
                resolvedAPIKey = storedAPIKey
            } else if allowsKeyless {
                resolvedAPIKey = "local-no-key"
            } else {
                throw AppError.validation(
                    "高质量排版引擎使用 LLM 翻译时，需要先在「设置 → 翻译」中配置 API 密钥。"
                )
            }

            let engineKind: String
            switch settings.llmProviderKind {
            case .anthropic:
                engineKind = "anthropic"
            case .gemini:
                engineKind = "gemini"
            case .openAI, .deepSeek, .qwen, .glm, .kimi, .mimo, .miniMax, .localOpenAI:
                engineKind = "openai"
            }

            return SidecarJob.Engine(
                kind: engineKind,
                baseURL: resolvedBaseURL,
                apiKey: resolvedAPIKey,
                model: modelName,
                temperature: settings.llmTemperature.map { String($0) }
            )
        }
    }

    private func makeEngineConfiguration(settings: TranslationSettings) throws -> SidecarJob.Engine {
        try Self.makeEngineConfiguration(settings: settings, keychainService: keychainService)
    }

    public static func detectSourceLanguage(sampleText: String, targetLanguage: String) -> String {
        let normalizedTarget = targetLanguage
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        guard normalizedTarget.hasPrefix("en") else {
            return "en"
        }

        var kanaCount = 0
        var hangulCount = 0
        var cjkCount = 0

        for scalar in sampleText.unicodeScalars {
            let value = scalar.value
            switch value {
            case 0x3040...0x30FF:
                kanaCount += 1
            case 0xAC00...0xD7AF, 0x1100...0x11FF, 0x3130...0x318F:
                hangulCount += 1
            case 0x4E00...0x9FFF, 0x3400...0x4DBF:
                cjkCount += 1
            default:
                break
            }
        }

        if kanaCount >= 2 {
            return "ja"
        }
        if hangulCount >= 2 {
            return "ko"
        }
        if cjkCount >= 2 {
            return "zh-CN"
        }
        return "en"
    }

    private static func sourceLanguage(for url: URL, targetLanguage: String) -> String {
        let normalizedTarget = targetLanguage
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        guard normalizedTarget.hasPrefix("en"),
              let document = PDFDocument(url: url),
              document.pageCount > 0 else {
            return "en"
        }
        let samplePages = min(3, document.pageCount)
        let sampleText = (0..<samplePages)
            .compactMap { document.page(at: $0)?.string }
            .joined(separator: "\n")
        return detectSourceLanguage(sampleText: sampleText, targetLanguage: targetLanguage)
    }

    private static func mapProgress(fraction: Double, label: String) -> PDFTranslationProgress {
        let phase: PDFTranslationPhase
        switch fraction {
        case ..<0.55:
            phase = .extracting
        case ..<0.9:
            phase = .translating
        default:
            phase = .composing
        }
        return PDFTranslationProgress(
            phase: phase,
            stageLabel: label,
            fraction: max(0, min(1, fraction))
        )
    }

    /// 把上游产物改名为用户可读的文件名，并移入输出目录。
    private func adopt(_ path: String?, suffix: String, in directory: URL) throws -> URL? {
        guard let path, !path.isEmpty else { return nil }
        let source = URL(fileURLWithPath: path)
        guard fileManager.fileExists(atPath: source.path) else { return nil }
        let stem = source.deletingPathExtension().lastPathComponent
        // 上游文件名形如 `<原名>.no_watermark.zh-CN.dual`，这里只保留原始标题。
        let title = Self.originalTitle(from: stem)
        let destination = directory.appendingPathComponent("\(title)（\(suffix)）.pdf")
        if source.standardizedFileURL != destination.standardizedFileURL {
            try? fileManager.removeItem(at: destination)
            try fileManager.moveItem(at: source, to: destination)
        }
        return destination
    }

    /// 上游产物名形如 `<标题>.no_watermark.zh-CN.dual`，这里还原出原始标题。
    public static func originalTitle(from engineFileName: String) -> String {
        var name = engineFileName
        for marker in [".no_watermark", ".watermarked"] {
            if let range = name.range(of: marker) {
                name = String(name[..<range.lowerBound])
            }
        }
        for marker in [".debug"] {
            name = name.replacingOccurrences(of: marker, with: "")
        }
        let trailingSuffixes = [
            ".dual", ".mono",
            ".zh-CN", ".zh-TW", ".zh-Hans", ".zh-Hant",
            ".zh", ".en", ".ja", ".ko"
        ]
        var didStrip = true
        while didStrip {
            didStrip = false
            for suffix in trailingSuffixes where name.hasSuffix(suffix) {
                name = String(name.dropLast(suffix.count))
                didStrip = true
            }
        }
        return name.isEmpty ? "译文" : name
    }

    // MARK: - 进程

    private func runProbe(scriptURL: URL, timeout: TimeInterval) async throws -> String {
        let process = Process()
        process.executableURL = pythonURL
        process.arguments = [scriptURL.path, "--probe"]
        process.environment = Self.childEnvironment()
        let stdout = Pipe()
        let stderr = Pipe()
        process.standardOutput = stdout
        process.standardError = stderr
        let stderrDrain = ByteAccumulator(limit: 8_000)
        stderr.fileHandleForReading.readabilityHandler = { handle in
            let chunk = handle.availableData
            guard !chunk.isEmpty else { return }
            stderrDrain.append(chunk)
        }
        try process.run()
        let processBox = ProcessBox(process)
        defer {
            stdout.fileHandleForReading.readabilityHandler = nil
            stderr.fileHandleForReading.readabilityHandler = nil
            processBox.terminate()
            process.waitUntilExit()
        }

        let timeoutTask = Task {
            let ns = UInt64(max(1, timeout) * 1_000_000_000)
            try? await Task.sleep(nanoseconds: ns)
            processBox.terminate()
        }
        defer { timeoutTask.cancel() }

        var firstLine: String?
        try await withTaskCancellationHandler {
            let lines = Self.lineStream(from: stdout.fileHandleForReading)
            for await line in lines {
                try Task.checkCancellation()
                firstLine = line
                break
            }
        } onCancel: {
            processBox.terminate()
        }

        guard let line = firstLine,
              let data = line.data(using: .utf8),
              let event = try? JSONDecoder().decode(SidecarEvent.self, from: data),
              event.event == "ready" else {
            throw AppError.validation("翻译引擎自检失败，请重新安装。")
        }
        return event.pdf2zh_version ?? "unknown"
    }

    private struct JobOutput {
        var didFinish: Bool
        var failureMessage: String?
        var dualPDFPath: String?
        var monoPDFPath: String?
        var seconds: Double
    }

    private func runJob(
        job: SidecarJob,
        scriptURL: URL,
        onProgress: @escaping @Sendable (Double, String) async -> Void,
        onLog: @escaping @Sendable (String, String) async -> Void
    ) async throws -> JobOutput {
        let jobURL = fileManager.temporaryDirectory
            .appendingPathComponent("paperreader-pdf-job-\(UUID().uuidString).json")
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.withoutEscapingSlashes]
        let encodedJob = try encoder.encode(job)
        guard fileManager.createFile(
            atPath: jobURL.path,
            contents: encodedJob,
            attributes: [.posixPermissions: 0o600]
        ) else {
            throw AppError.fileStorage("无法创建翻译任务配置文件。")
        }
        defer { try? fileManager.removeItem(at: jobURL) }

        let process = Process()
        process.executableURL = pythonURL
        process.arguments = [scriptURL.path, "--job", jobURL.path]
        process.environment = Self.childEnvironment()

        let stdoutPipe = Pipe()
        let stderrPipe = Pipe()
        process.standardOutput = stdoutPipe
        process.standardError = stderrPipe

        let stderrAccumulator = ByteAccumulator(limit: 32_000)
        stderrPipe.fileHandleForReading.readabilityHandler = { handle in
            let chunk = handle.availableData
            guard !chunk.isEmpty else { return }
            stderrAccumulator.append(chunk)
        }

        try process.run()
        let processBox = ProcessBox(process)
        // 取消或抛错时也要回收子进程与管道句柄，避免留下僵尸进程或句柄回调。
        defer {
            stdoutPipe.fileHandleForReading.readabilityHandler = nil
            stderrPipe.fileHandleForReading.readabilityHandler = nil
            processBox.terminate()
            process.waitUntilExit()
        }

        var output = JobOutput(didFinish: false, failureMessage: nil, seconds: 0)

        try await withTaskCancellationHandler {
            let lines = Self.lineStream(from: stdoutPipe.fileHandleForReading)
            for await line in lines {
                try Task.checkCancellation()
                guard let data = line.data(using: .utf8),
                      let event = try? JSONDecoder().decode(SidecarEvent.self, from: data) else {
                    continue
                }
                switch event.event {
                case "stage":
                    await onProgress(0, event.label ?? event.stage ?? "处理中")
                case "progress":
                    await onProgress((event.progress ?? 0) / 100, event.label ?? event.stage ?? "处理中")
                case "log":
                    if let message = event.message {
                        await onLog(event.level ?? "info", message)
                    }
                case "result":
                    output.didFinish = true
                    output.dualPDFPath = event.dual_pdf
                    output.monoPDFPath = event.mono_pdf
                    output.seconds = event.seconds ?? 0
                case "failed":
                    output.failureMessage = event.message ?? "翻译引擎失败。"
                default:
                    break
                }
            }
        } onCancel: {
            processBox.terminate()
        }

        process.waitUntilExit()
        stdoutPipe.fileHandleForReading.readabilityHandler = nil
        stderrPipe.fileHandleForReading.readabilityHandler = nil

        if Task.isCancelled || process.terminationStatus == 15 || process.terminationStatus == 3 {
            throw CancellationError()
        }
        if !output.didFinish, output.failureMessage == nil {
            let stderrText = String(decoding: stderrAccumulator.data, as: UTF8.self)
                .split(separator: "\n")
                .suffix(6)
                .joined(separator: "\n")
            output.failureMessage = stderrText.isEmpty
                ? "翻译引擎异常退出（代码 \(process.terminationStatus)）。"
                : "翻译引擎异常退出：\(stderrText)"
        }
        return output
    }

    private static func childEnvironment() -> [String: String] {
        var environment = ProcessInfo.processInfo.environment
        environment["PYTHONUNBUFFERED"] = "1"
        environment["PYTHONIOENCODING"] = "utf-8"
        environment["PYTHONDONTWRITEBYTECODE"] = "1"
        // 国内网络下 HF 直连常失败，优先走镜像；脚本内部仍有多镜像回退。
        environment["HF_ENDPOINT"] = environment["HF_ENDPOINT"] ?? "https://hf-mirror.com"
        return environment
    }

    private static func lineStream(from handle: FileHandle) -> AsyncStream<String> {
        AsyncStream { continuation in
            let accumulator = LineAccumulator()
            handle.readabilityHandler = { readable in
                let chunk = readable.availableData
                if chunk.isEmpty {
                    if let tail = accumulator.flush() {
                        continuation.yield(tail)
                    }
                    readable.readabilityHandler = nil
                    continuation.finish()
                    return
                }
                for line in accumulator.append(chunk) {
                    continuation.yield(line)
                }
            }
            continuation.onTermination = { _ in
                handle.readabilityHandler = nil
            }
        }
    }
}

/// 进程输出按行切分用的线程安全缓冲。readabilityHandler 在后台队列回调，
/// 需要自己保证互斥，不能直接用捕获的可变变量。
final class LineAccumulator: @unchecked Sendable {
    private let lock = NSLock()
    private var buffer = Data()

    func append(_ chunk: Data) -> [String] {
        lock.lock()
        defer { lock.unlock() }
        buffer.append(chunk)
        var lines: [String] = []
        while let newline = buffer.firstIndex(of: 0x0A) {
            let lineData = buffer[buffer.startIndex..<newline]
            buffer.removeSubrange(buffer.startIndex...newline)
            if let line = String(data: lineData, encoding: .utf8), !line.isEmpty {
                lines.append(line)
            }
        }
        return lines
    }

    func flush() -> String? {
        lock.lock()
        defer { lock.unlock() }
        guard !buffer.isEmpty, let tail = String(data: buffer, encoding: .utf8) else { return nil }
        buffer.removeAll()
        return tail.isEmpty ? nil : tail
    }
}

/// stderr 只保留尾部若干字节用于报错。
final class ByteAccumulator: @unchecked Sendable {
    private let lock = NSLock()
    private let limit: Int
    private var storage = Data()

    init(limit: Int) {
        self.limit = max(1, limit)
    }

    func append(_ chunk: Data) {
        lock.lock()
        defer { lock.unlock() }
        if chunk.count >= limit {
            storage = Data(chunk.suffix(limit))
            return
        }
        storage.append(chunk)
        if storage.count > limit {
            storage.removeFirst(storage.count - limit)
        }
    }

    var data: Data {
        lock.lock()
        defer { lock.unlock() }
        return storage
    }
}

/// Process 本身不是 Sendable，取消回调需要一个可捕获的包装。
final class ProcessBox: @unchecked Sendable {
    private let process: Process
    private let lock = NSLock()

    init(_ process: Process) {
        self.process = process
    }

    func terminate() {
        lock.lock()
        defer { lock.unlock() }
        guard process.isRunning else { return }
        process.terminate()
    }
}

// MARK: - 协议模型

/// Sidecar 引擎配置模型。
public struct SidecarJob: Encodable, Sendable {
    public struct Engine: Encodable, Equatable, Sendable {
        public let kind: String
        public let baseURL: String?
        public let apiKey: String?
        public let model: String?
        public let temperature: String?
        public let region: String?

        public init(
            kind: String,
            baseURL: String? = nil,
            apiKey: String? = nil,
            model: String? = nil,
            temperature: String? = nil,
            region: String? = nil
        ) {
            self.kind = kind
            self.baseURL = baseURL
            self.apiKey = apiKey
            self.model = model
            self.temperature = temperature
            self.region = region
        }

        enum CodingKeys: String, CodingKey {
            case kind
            case baseURL = "base_url"
            case apiKey = "api_key"
            case model
            case temperature
            case region
        }
    }

    public struct Output: Encodable, Sendable {
        public let dual: Bool
        public let mono: Bool
    }

    public struct GlossaryEntry: Encodable, Equatable, Sendable {
        public let source: String
        public let target: String
    }

    let mode: String
    var inputPDF: String?
    var outputDirectory: String?
    var langIn: String?
    var langOut: String?
    var pages: String?
    var engine: Engine?
    var output: Output?
    var glossary: [GlossaryEntry]? = nil

    enum CodingKeys: String, CodingKey {
        case mode
        case inputPDF = "input_pdf"
        case outputDirectory = "output_dir"
        case langIn = "lang_in"
        case langOut = "lang_out"
        case pages
        case engine
        case output
        case glossary
    }
}

/// sidecar 协议事件。字段名与 JSON 保持一致，避免额外的映射层。
public struct SidecarEvent: Decodable, Sendable {
    public let event: String
    public let stage: String?
    public let label: String?
    public let progress: Double?
    public let message: String?
    public let level: String?
    public let dual_pdf: String?
    public let mono_pdf: String?
    public let seconds: Double?
    public let pdf2zh_version: String?
}

// MARK: - 运行时安装

/// 负责创建 Python 虚拟环境并安装依赖。优先使用 uv（快），退化到系统 python3.12 + pip。
struct RuntimeInstaller {
    let fileManager: FileManager

    private static let uvCandidates = [
        "/opt/homebrew/bin/uv",
        "/usr/local/bin/uv",
        "\(NSHomeDirectory())/.local/bin/uv",
        "\(NSHomeDirectory())/.cargo/bin/uv"
    ]

    private static let pythonCandidates = [
        "/opt/homebrew/bin/python3.12",
        "/usr/local/bin/python3.12",
        "/opt/homebrew/bin/python3.13",
        "/usr/local/bin/python3.13"
    ]

    func resolveBasePython() throws -> URL {
        if let uv = Self.uvCandidates.first(where: { fileManager.isExecutableFile(atPath: $0) }) {
            // uv 自带解释器管理，交给它挑选 3.12。
            return URL(fileURLWithPath: uv)
        }
        if let python = Self.pythonCandidates.first(where: { fileManager.isExecutableFile(atPath: $0) }) {
            return URL(fileURLWithPath: python)
        }
        throw AppError.validation(
            "未找到可用的 Python 3.12/3.13。请先安装 uv（推荐，`brew install uv`）或 python@3.12 后重试。"
        )
    }

    func createVenv(at directory: URL, basePython: URL) async throws {
        if basePython.lastPathComponent == "uv" {
            let result = try await runProcess(
                executable: basePython,
                arguments: ["venv", "--python", "3.12", directory.path]
            )
            guard result.exitCode == 0 else {
                throw AppError.validation("创建 Python 环境失败：\(result.summary)")
            }
        } else {
            let result = try await runProcess(
                executable: basePython,
                arguments: ["-m", "venv", directory.path]
            )
            guard result.exitCode == 0 else {
                throw AppError.validation("创建 Python 环境失败：\(result.summary)")
            }
        }
    }

    func installRequirements(
        requirementsURL: URL,
        venvDirectory: URL,
        progress: @escaping @Sendable (Double, String) async -> Void
    ) async throws {
        let venvPython = venvDirectory.appendingPathComponent("bin/python")
        let uv = Self.uvCandidates.first { fileManager.isExecutableFile(atPath: $0) }

        await progress(0.05, "准备安装依赖…")
        let result: ProcessResult
        if let uv {
            result = try await runProcess(
                executable: URL(fileURLWithPath: uv),
                arguments: [
                    "pip", "install",
                    "--python", venvPython.path,
                    "-r", requirementsURL.path
                ]
            )
        } else {
            let pip = venvDirectory.appendingPathComponent("bin/pip")
            result = try await runProcess(
                executable: pip,
                arguments: ["install", "-r", requirementsURL.path]
            )
        }
        guard result.exitCode == 0 else {
            throw AppError.validation("安装翻译引擎依赖失败：\(result.summary)")
        }
        await progress(1.0, "依赖安装完成")
    }

    private func runProcess(executable: URL, arguments: [String]) async throws -> ProcessResult {
        try Task.checkCancellation()
        let process = Process()
        process.executableURL = executable
        process.arguments = arguments
        let stdout = Pipe()
        let stderr = Pipe()
        process.standardOutput = stdout
        process.standardError = stderr

        let stdoutAccumulator = ByteAccumulator(limit: 64_000)
        let stderrAccumulator = ByteAccumulator(limit: 64_000)
        stdout.fileHandleForReading.readabilityHandler = { handle in
            let chunk = handle.availableData
            guard !chunk.isEmpty else { return }
            stdoutAccumulator.append(chunk)
        }
        stderr.fileHandleForReading.readabilityHandler = { handle in
            let chunk = handle.availableData
            guard !chunk.isEmpty else { return }
            stderrAccumulator.append(chunk)
        }

        let processBox = ProcessBox(process)
        let exitStatus: Int32 = try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                process.terminationHandler = { terminatedProcess in
                    continuation.resume(returning: terminatedProcess.terminationStatus)
                }
                do {
                    try process.run()
                } catch {
                    process.terminationHandler = nil
                    continuation.resume(throwing: error)
                }
            }
        } onCancel: {
            processBox.terminate()
        }

        stdout.fileHandleForReading.readabilityHandler = nil
        stderr.fileHandleForReading.readabilityHandler = nil
        if Task.isCancelled || exitStatus == 15 {
            throw CancellationError()
        }
        return ProcessResult(
            exitCode: exitStatus,
            stdout: String(decoding: stdoutAccumulator.data, as: UTF8.self),
            stderr: String(decoding: stderrAccumulator.data, as: UTF8.self)
        )
    }

    struct ProcessResult {
        let exitCode: Int32
        let stdout: String
        let stderr: String

        var summary: String {
            let text = (stderr.isEmpty ? stdout : stderr)
                .split(separator: "\n")
                .suffix(4)
                .joined(separator: "\n")
            return text.isEmpty ? "退出码 \(exitCode)" : text
        }
    }
}
