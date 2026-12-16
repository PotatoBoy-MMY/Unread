//
//  BabelDOCPDFTranslationEngine.swift
//  PaperReaderCore
//
//  作用：托管 BabelDOC / PDFMathTranslate-next Python sidecar，提供保留原始论文版面的高质量 PDF 全文翻译能力。
//  运行：由 TranslatePaperFullTextUseCase 与 PreparePDFTranslationEngineUseCase 调度，在独立子进程中执行 JSON Lines 协议。
//  输入：PDFFullTextTranslationRequest（源 PDF、目标语言、可选页码范围）及 TranslationSettings（含术语表与模型配置）。
//  输出：双语对照与纯译文 PDF 产物及实时翻译进度流。
//  注意事项：支持 Google、Microsoft（国内免 VPN）、OpenAI 兼容接口（含本地无密钥端点）及经由 sidecar 本地协议桥接的 Anthropic / Gemini 原生接口；
//            首次运行若本机缺少 Python/uv，会自动在 Application Support 下引导独立 uv 与 Python 3.12 运行时并支持国内镜像回退。
//

import CryptoKit
import Foundation
import NaturalLanguage
import PDFKit

/// 高质量排版引擎（BabelDOC / PDFMathTranslate-next）的宿主实现。
///
/// 设计约束：
/// - 引擎以独立 Python 子进程运行，主进程只通过 JSON Lines 协议通信，不链接任何 Python 运行时。
/// - 运行时安装在 Application Support 下，不写入仓库，也不要求用户手工安装 Python 或执行命令。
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
    private let urlSession: URLSession
    private let modelProfileRepository: ModelProfileRepository?
    private let chatPreferencesRepository: ChatPreferencesRepository?
    private var fileManager: FileManager { .default }

    public init(
        settingsRepository: TranslationSettingsRepository,
        keychainService: KeychainService,
        rootDirectory: URL? = nil,
        urlSession: URLSession = .shared,
        modelProfileRepository: ModelProfileRepository? = nil,
        chatPreferencesRepository: ChatPreferencesRepository? = nil
    ) {
        self.settingsRepository = settingsRepository
        self.keychainService = keychainService
        self.rootDirectory = rootDirectory ?? Self.defaultRootDirectory(fileManager: .default)
        self.urlSession = urlSession
        self.modelProfileRepository = modelProfileRepository
        self.chatPreferencesRepository = chatPreferencesRepository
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
        // 重新准备前先移除旧的就绪标记，避免安装中断后误报为已就绪。
        try? fileManager.removeItem(at: readyMarkerURL)

        let installer = RuntimeInstaller(fileManager: fileManager, urlSession: urlSession)
        await progress(0.02, "检查本地 Python / uv 运行时…")
        let tool = try await installer.resolveOrBootstrapTool(rootDirectory: rootDirectory) { fraction, message in
            await progress(0.02 + fraction * 0.10, message)
        }

        let needsFreshVenv = !(await installer.isPythonExecutableHealthy(pythonURL))
        if needsFreshVenv {
            await progress(0.12, "创建独立 Python 3.12 环境…")
            try await installer.createVenv(
                at: venvDirectory,
                rootDirectory: rootDirectory,
                tool: tool
            )
        }

        await progress(0.20, "安装翻译引擎依赖（首次约需数分钟）…")
        try await installer.installRequirements(
            requirementsURL: requirementsURL,
            venvDirectory: venvDirectory,
            rootDirectory: rootDirectory,
            tool: tool
        ) { fraction, message in
            await progress(0.20 + fraction * 0.40, message)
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
        let fallbackProfile: ModelProfile?
        if settings.serviceKind == .llm && settings.llmModelName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            fallbackProfile = try await resolveFallbackProfile()
        } else {
            fallbackProfile = nil
        }
        let engine = try makeEngineConfiguration(settings: settings, fallbackProfile: fallbackProfile)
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
        keychainService: KeychainService,
        fallbackProfile: ModelProfile? = nil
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
            let dedicatedModelName = settings.llmModelName.trimmingCharacters(in: .whitespacesAndNewlines)
            let providerKind: LLMProviderKind
            let modelName: String
            let resolvedBaseURL: String
            let apiKeyRef: String?
            let keychainServiceName: String
            let temperature: Double?

            if !dedicatedModelName.isEmpty {
                providerKind = settings.llmProviderKind
                modelName = dedicatedModelName
                let trimmedBaseURL = settings.llmBaseURL?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                resolvedBaseURL = trimmedBaseURL.isEmpty ? providerKind.defaultBaseURL : trimmedBaseURL
                apiKeyRef = settings.llmAPIKeyRef
                keychainServiceName = KeychainConstants.translationService
                temperature = settings.llmTemperature
            } else if let profile = fallbackProfile,
                      !profile.modelName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                providerKind = profile.providerKind
                modelName = profile.modelName.trimmingCharacters(in: .whitespacesAndNewlines)
                resolvedBaseURL = profile.effectiveBaseURL
                apiKeyRef = profile.apiKeyRef
                keychainServiceName = KeychainConstants.service
                temperature = profile.temperature
            } else {
                throw AppError.validation(
                    "高质量排版引擎使用 LLM 翻译时，需要先在「设置 → 翻译」或「本地 API 与模型」中配置可用模型。"
                )
            }

            guard !resolvedBaseURL.isEmpty else {
                throw AppError.validation(
                    "高质量排版引擎使用 LLM 翻译时，需要先在「设置 → 翻译」中配置接口地址。"
                )
            }

            let storedAPIKey = try apiKeyRef.flatMap { ref in
                try keychainService.readSecret(
                    service: keychainServiceName,
                    account: ref
                )?.trimmingCharacters(in: .whitespacesAndNewlines)
            }
            let isLocalEndpoint = LLMProviderKind.isLocalHostURL(resolvedBaseURL)
            let allowsKeyless = providerKind == .localOpenAI || isLocalEndpoint
            let resolvedAPIKey: String
            if let storedAPIKey, !storedAPIKey.isEmpty {
                resolvedAPIKey = storedAPIKey
            } else if allowsKeyless {
                resolvedAPIKey = "local-no-key"
            } else {
                throw AppError.validation(
                    "高质量排版引擎使用 LLM 翻译时，需要先在「设置 → 翻译」或「本地 API 与模型」中配置 API 密钥。"
                )
            }

            let engineKind: String
            switch providerKind {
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
                temperature: temperature.map { String($0) }
            )
        }
    }

    private func makeEngineConfiguration(
        settings: TranslationSettings,
        fallbackProfile: ModelProfile? = nil
    ) throws -> SidecarJob.Engine {
        try Self.makeEngineConfiguration(
            settings: settings,
            keychainService: keychainService,
            fallbackProfile: fallbackProfile
        )
    }

    private func resolveFallbackProfile() async throws -> ModelProfile? {
        guard let modelProfileRepository else {
            return nil
        }
        if let lastID = try? await chatPreferencesRepository?.load().lastModelProfileID,
           let preferred = try await modelProfileRepository.find(id: lastID),
           !preferred.modelName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return preferred
        }
        if let defaultProfile = try await modelProfileRepository.defaultProfile(),
           !defaultProfile.modelName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return defaultProfile
        }
        return try await modelProfileRepository.list().first {
            !$0.modelName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
    }

    public static func detectSourceLanguage(sampleText: String, targetLanguage: String) -> String {
        let normalizedTarget = targetLanguage
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()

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
            return normalizedTarget.hasPrefix("ja") ? "en" : "ja"
        }
        if hangulCount >= 2 {
            return normalizedTarget.hasPrefix("ko") ? "en" : "ko"
        }
        if cjkCount >= 2 {
            return normalizedTarget.hasPrefix("zh") ? "en" : "zh-CN"
        }

        let trimmedSample = String(sampleText.trimmingCharacters(in: .whitespacesAndNewlines).prefix(2_000))
        if !trimmedSample.isEmpty {
            let recognizer = NLLanguageRecognizer()
            recognizer.processString(trimmedSample)
            if let dominant = recognizer.dominantLanguage {
                switch dominant {
                case .japanese:
                    return normalizedTarget.hasPrefix("ja") ? "en" : "ja"
                case .korean:
                    return normalizedTarget.hasPrefix("ko") ? "en" : "ko"
                case .simplifiedChinese, .traditionalChinese:
                    return normalizedTarget.hasPrefix("zh") ? "en" : "zh-CN"
                case .russian:
                    return normalizedTarget.hasPrefix("ru") ? "en" : "ru"
                case .german:
                    return normalizedTarget.hasPrefix("de") ? "en" : "de"
                case .french:
                    return normalizedTarget.hasPrefix("fr") ? "en" : "fr"
                case .spanish:
                    return normalizedTarget.hasPrefix("es") ? "en" : "es"
                case .italian:
                    return normalizedTarget.hasPrefix("it") ? "en" : "it"
                case .portuguese:
                    return normalizedTarget.hasPrefix("pt") ? "en" : "pt"
                default:
                    break
                }
            }
        }

        return "en"
    }

    private static func sourceLanguage(for url: URL, targetLanguage: String) -> String {
        guard let document = PDFDocument(url: url),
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

    /// 上游产物名形如 `<标题>.no_watermark.zh-CN.dual`，这里还原出原始标题并移除内部存储前导 UUID 前缀。
    public static func originalTitle(from engineFileName: String) -> String {
        var name = engineFileName
        if let uuidPrefixRange = name.range(
            of: #"^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}_"#,
            options: .regularExpression
        ) {
            name.removeSubrange(uuidPrefixRange)
        }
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
            Self.reapProcessInBackground(process)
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
        // 取消或抛错时也要回收子进程与管道句柄，避免留下僵尸进程或阻塞并发线程池。
        defer {
            stdoutPipe.fileHandleForReading.readabilityHandler = nil
            stderrPipe.fileHandleForReading.readabilityHandler = nil
            processBox.terminate()
            Self.reapProcessInBackground(process)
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

        await Self.waitForTermination(process)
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

    private static func reapProcessInBackground(_ process: Process) {
        guard process.isRunning else { return }
        DispatchQueue.global(qos: .utility).async {
            if process.isRunning {
                process.waitUntilExit()
            }
        }
    }

    private static func waitForTermination(_ process: Process) async {
        guard process.isRunning else { return }
        final class ResumeGate: @unchecked Sendable {
            private let lock = NSLock()
            private var resumed = false
            private let continuation: CheckedContinuation<Void, Never>

            init(_ continuation: CheckedContinuation<Void, Never>) {
                self.continuation = continuation
            }

            func resumeOnce() {
                lock.lock()
                guard !resumed else {
                    lock.unlock()
                    return
                }
                resumed = true
                lock.unlock()
                continuation.resume()
            }
        }

        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            let gate = ResumeGate(continuation)
            process.terminationHandler = { _ in
                gate.resumeOnce()
            }
            if !process.isRunning {
                process.terminationHandler = nil
                gate.resumeOnce()
            }
        }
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

// MARK: - uv 引导与校验辅助

/// 独立 `uv` 运行时下载解析、PEP 503 Simple 索引匹配与 SHA-256 校验辅助工具。
public enum UVBootstrapSupport: Sendable {
    public struct WheelCandidate: Equatable, Sendable {
        public let url: URL
        public let sha256: String
    }

    public static var currentMacOSArch: String {
        #if arch(arm64)
        return "arm64"
        #else
        return "x86_64"
        #endif
    }

    public static func githubArchiveName(forArch arch: String = currentMacOSArch) -> String {
        let triple = arch == "arm64" ? "aarch64-apple-darwin" : "x86_64-apple-darwin"
        return "uv-\(triple).tar.gz"
    }

    /// 从 `.sha256` 清单文本解析 64 位十六进制 SHA-256 摘要。
    public static func parseSHA256Text(_ text: String) -> String? {
        for rawLine in text.split(whereSeparator: \.isNewline) {
            let trimmed = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            let token = trimmed.split(whereSeparator: \.isWhitespace).first.map(String.init) ?? ""
            if isValidSHA256Hex(token) {
                return token.lowercased()
            }
        }
        return nil
    }

    /// 从 PEP 503 Simple HTML 页面筛选指定 macOS 架构（次选 `universal2`）的最高稳定版 `uv` wheel 及 SHA-256。
    public static func parseLatestUVWheelFromSimpleIndex(
        html: String,
        baseURL: URL,
        arch: String = currentMacOSArch
    ) -> WheelCandidate? {
        guard let hrefRegex = try? NSRegularExpression(
            pattern: #"href\s*=\s*["']([^"']+)["']"#,
            options: [.caseInsensitive]
        ) else {
            return nil
        }

        let nsHTML = html as NSString
        let matches = hrefRegex.matches(in: html, range: NSRange(location: 0, length: nsHTML.length))

        var best: (version: [Int], archPriority: Int, candidate: WheelCandidate)?

        for match in matches {
            guard match.numberOfRanges > 1 else { continue }
            let rawHref = nsHTML.substring(with: match.range(at: 1))
                .replacingOccurrences(of: "&amp;", with: "&")
            let parts = rawHref.split(separator: "#", maxSplits: 1, omittingEmptySubsequences: false)
            let pathPart = String(parts[0])
            guard parts.count == 2,
                  let sha256 = extractSHA256Fragment(String(parts[1])) else {
                continue
            }

            let fileName = URL(string: pathPart, relativeTo: baseURL)?.lastPathComponent
                ?? (pathPart as NSString).lastPathComponent
            guard let parsedWheel = parseWheelMeta(fileName: fileName, targetArch: arch),
                  let resolvedURL = URL(string: pathPart, relativeTo: baseURL)?.absoluteURL else {
                continue
            }

            let candidate = WheelCandidate(url: resolvedURL, sha256: sha256)
            if let currentBest = best {
                let cmp = compareVersions(parsedWheel.version, currentBest.version)
                if cmp > 0 || (cmp == 0 && parsedWheel.archPriority > currentBest.archPriority) {
                    best = (parsedWheel.version, parsedWheel.archPriority, candidate)
                }
            } else {
                best = (parsedWheel.version, parsedWheel.archPriority, candidate)
            }
        }

        return best?.candidate
    }

    /// 流式校验本地文件的 SHA-256 是否与期望十六进制字符串一致。
    public static func verifySHA256(fileURL: URL, expectedHex: String) throws -> Bool {
        let normalizedExpected = expectedHex.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard isValidSHA256Hex(normalizedExpected) else {
            return false
        }
        let handle = try FileHandle(forReadingFrom: fileURL)
        defer { try? handle.close() }

        var hasher = SHA256()
        while true {
            let chunk = try handle.read(upToCount: 64 * 1024) ?? Data()
            if chunk.isEmpty {
                break
            }
            hasher.update(data: chunk)
        }
        let digestHex = hasher.finalize().map { String(format: "%02x", $0) }.joined()
        return digestHex == normalizedExpected
    }

    private static func isValidSHA256Hex(_ value: String) -> Bool {
        guard value.count == 64 else { return false }
        return value.unicodeScalars.allSatisfy { scalar in
            (0x30...0x39).contains(scalar.value)
                || (0x61...0x66).contains(scalar.value)
                || (0x41...0x46).contains(scalar.value)
        }
    }

    private static func extractSHA256Fragment(_ fragment: String) -> String? {
        for segment in fragment.split(separator: "&") {
            let pair = segment.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
            if pair.count == 2, pair[0].lowercased() == "sha256" {
                let value = String(pair[1]).trimmingCharacters(in: .whitespacesAndNewlines)
                if isValidSHA256Hex(value) {
                    return value.lowercased()
                }
            }
        }
        return nil
    }

    private static func parseWheelMeta(
        fileName: String,
        targetArch: String
    ) -> (version: [Int], archPriority: Int)? {
        guard fileName.hasPrefix("uv-"), fileName.hasSuffix(".whl") else {
            return nil
        }
        let stem = String(fileName.dropLast(4))
        let components = stem.split(separator: "-")
        // 标准 wheel 文件名格式: uv-<version>-py3-none-macosx_<major>_<minor>_<arch>
        guard components.count >= 5,
              components[2] == "py3",
              components[3] == "none" else {
            return nil
        }

        let platform = String(components[4])
        guard platform.hasPrefix("macosx_") else {
            return nil
        }

        let archPriority: Int
        if platform.hasSuffix("_\(targetArch)") {
            archPriority = 2
        } else if platform.hasSuffix("_universal2") {
            archPriority = 1
        } else {
            return nil
        }

        let versionText = String(components[1])
        let versionTokens = versionText.split(separator: ".")
        guard !versionTokens.isEmpty else { return nil }

        var numericParts: [Int] = []
        for token in versionTokens {
            // 仅接受稳定版本数字分段，跳过 alpha/beta/rc/dev 预发布包
            guard let num = Int(token) else {
                return nil
            }
            numericParts.append(num)
        }
        return (numericParts, archPriority)
    }

    private static func compareVersions(_ lhs: [Int], _ rhs: [Int]) -> Int {
        let count = max(lhs.count, rhs.count)
        for idx in 0..<count {
            let a = idx < lhs.count ? lhs[idx] : 0
            let b = idx < rhs.count ? rhs[idx] : 0
            if a != b {
                return a < b ? -1 : 1
            }
        }
        return 0
    }
}

// MARK: - 运行时安装

/// 负责查找或免前置自动引导 `uv` 与 Python 3.12 运行时并安装依赖（支持国内镜像回退）。
struct RuntimeInstaller {
    enum ResolvedRuntimeTool: Sendable {
        case uv(URL)
        case python(URL)
    }

    let fileManager: FileManager
    let urlSession: URLSession

    init(fileManager: FileManager, urlSession: URLSession = .shared) {
        self.fileManager = fileManager
        self.urlSession = urlSession
    }

    private static let maxBootstrapDownloadBytes = 100 * 1024 * 1024
    private static let pythonInstallMirrorURL = "https://registry.npmmirror.com/-/binary/python-build-standalone"
    private static let pypiMirrorURLs = [
        "https://pypi.tuna.tsinghua.edu.cn/simple",
        "https://mirrors.aliyun.com/pypi/simple"
    ]

    private static let uvCandidates = [
        "/opt/homebrew/bin/uv",
        "/usr/local/bin/uv",
        "\(NSHomeDirectory())/.local/bin/uv",
        "\(NSHomeDirectory())/.cargo/bin/uv"
    ]

    private static let pythonCandidates = [
        "/opt/homebrew/bin/python3.12",
        "/usr/local/bin/python3.12",
        "\(NSHomeDirectory())/.local/bin/python3.12",
        "/Library/Frameworks/Python.framework/Versions/3.12/bin/python3.12",
        "/opt/homebrew/bin/python3.13",
        "/usr/local/bin/python3.13",
        "/Library/Frameworks/Python.framework/Versions/3.13/bin/python3.13"
    ]

    private static func managedUVURL(rootDirectory: URL) -> URL {
        rootDirectory
            .appendingPathComponent("bin", isDirectory: true)
            .appendingPathComponent("uv", isDirectory: false)
    }

    private static func managedPythonInstallDir(rootDirectory: URL) -> URL {
        rootDirectory.appendingPathComponent("python", isDirectory: true)
    }

    private static func managedUVCacheDir(rootDirectory: URL) -> URL {
        rootDirectory.appendingPathComponent("uv-cache", isDirectory: true)
    }

    private static func uvEnvironment(
        rootDirectory: URL,
        pythonInstallMirror: String? = nil
    ) -> [String: String] {
        var env = ProcessInfo.processInfo.environment
        env["UV_PYTHON_INSTALL_DIR"] = managedPythonInstallDir(rootDirectory: rootDirectory).path
        env["UV_CACHE_DIR"] = managedUVCacheDir(rootDirectory: rootDirectory).path
        if let pythonInstallMirror {
            env["UV_PYTHON_INSTALL_MIRROR"] = pythonInstallMirror
        }
        return env
    }

    func resolveOrBootstrapTool(
        rootDirectory: URL,
        progress: @escaping @Sendable (Double, String) async -> Void
    ) async throws -> ResolvedRuntimeTool {
        let managedUV = Self.managedUVURL(rootDirectory: rootDirectory)
        if fileManager.isExecutableFile(atPath: managedUV.path) {
            return .uv(managedUV)
        }
        if let systemUV = Self.uvCandidates.first(where: { fileManager.isExecutableFile(atPath: $0) }) {
            return .uv(URL(fileURLWithPath: systemUV))
        }
        if let systemPython = Self.pythonCandidates.first(where: { fileManager.isExecutableFile(atPath: $0) }) {
            return .python(URL(fileURLWithPath: systemPython))
        }

        try await bootstrapUV(into: managedUV, progress: progress)
        return .uv(managedUV)
    }

    func isPythonExecutableHealthy(_ pythonURL: URL) async -> Bool {
        guard fileManager.isExecutableFile(atPath: pythonURL.path) else {
            return false
        }
        do {
            let result = try await runProcess(
                executable: pythonURL,
                arguments: ["--version"]
            )
            return result.exitCode == 0
        } catch {
            return false
        }
    }

    func createVenv(
        at directory: URL,
        rootDirectory: URL,
        tool: ResolvedRuntimeTool
    ) async throws {
        try fileManager.createDirectory(at: Self.managedPythonInstallDir(rootDirectory: rootDirectory), withIntermediateDirectories: true)
        try fileManager.createDirectory(at: Self.managedUVCacheDir(rootDirectory: rootDirectory), withIntermediateDirectories: true)

        switch tool {
        case .uv(let uvURL):
            let primary = try await runProcess(
                executable: uvURL,
                arguments: ["venv", "--python", "3.12", "--clear", directory.path],
                environment: Self.uvEnvironment(rootDirectory: rootDirectory)
            )
            if primary.exitCode == 0 {
                return
            }

            let envMirror = ProcessInfo.processInfo.environment["UV_PYTHON_INSTALL_MIRROR"]?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if envMirror.isEmpty {
                let fallback = try await runProcess(
                    executable: uvURL,
                    arguments: ["venv", "--python", "3.12", "--clear", directory.path],
                    environment: Self.uvEnvironment(
                        rootDirectory: rootDirectory,
                        pythonInstallMirror: Self.pythonInstallMirrorURL
                    )
                )
                if fallback.exitCode == 0 {
                    return
                }
                throw AppError.validation("创建 Python 环境失败：\(fallback.summary)")
            }
            throw AppError.validation("创建 Python 环境失败：\(primary.summary)")

        case .python(let pythonURL):
            if fileManager.fileExists(atPath: directory.path) {
                try? fileManager.removeItem(at: directory)
            }
            let result = try await runProcess(
                executable: pythonURL,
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
        rootDirectory: URL,
        tool: ResolvedRuntimeTool,
        progress: @escaping @Sendable (Double, String) async -> Void
    ) async throws {
        let venvPython = venvDirectory.appendingPathComponent("bin/python")
        await progress(0.05, "准备安装依赖…")

        let executable: URL
        let environment: [String: String]?
        let makeArguments: (_ mirror: String?) -> [String]

        switch tool {
        case .uv(let uvURL):
            executable = uvURL
            environment = Self.uvEnvironment(rootDirectory: rootDirectory)
            makeArguments = { mirror in
                var args = ["pip", "install", "--python", venvPython.path]
                if let mirror {
                    args.append(contentsOf: ["--default-index", mirror])
                }
                args.append(contentsOf: ["-r", requirementsURL.path])
                return args
            }
        case .python:
            executable = venvDirectory.appendingPathComponent("bin/pip")
            environment = nil
            makeArguments = { mirror in
                var args = ["install"]
                if let mirror {
                    args.append(contentsOf: ["-i", mirror])
                }
                args.append(contentsOf: ["-r", requirementsURL.path])
                return args
            }
        }

        var lastResult = try await runProcess(
            executable: executable,
            arguments: makeArguments(nil),
            environment: environment
        )
        if lastResult.exitCode != 0 && !hasExplicitPyPIIndexInEnvironment() {
            for (index, mirror) in Self.pypiMirrorURLs.enumerated() {
                try Task.checkCancellation()
                await progress(0.25 + Double(index) * 0.25, "正在切换国内镜像安装依赖…")
                lastResult = try await runProcess(
                    executable: executable,
                    arguments: makeArguments(mirror),
                    environment: environment
                )
                if lastResult.exitCode == 0 {
                    break
                }
            }
        }

        guard lastResult.exitCode == 0 else {
            throw AppError.validation("安装翻译引擎依赖失败：\(lastResult.summary)")
        }
        await progress(1.0, "依赖安装完成")
    }

    private func hasExplicitPyPIIndexInEnvironment() -> Bool {
        let env = ProcessInfo.processInfo.environment
        for key in ["UV_DEFAULT_INDEX", "UV_INDEX_URL", "PIP_INDEX_URL"] {
            if let value = env[key]?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty {
                return true
            }
        }
        return false
    }

    // MARK: - 免装 Python/uv 自动引导

    private func bootstrapUV(
        into destinationURL: URL,
        progress: @escaping @Sendable (Double, String) async -> Void
    ) async throws {
        try Task.checkCancellation()
        await progress(0.15, "正在获取独立运行时工具 uv…")

        let binDirectory = destinationURL.deletingLastPathComponent()
        try fileManager.createDirectory(at: binDirectory, withIntermediateDirectories: true)

        let tempDirectory = fileManager.temporaryDirectory
            .appendingPathComponent("paperreader-uv-bootstrap-\(UUID().uuidString)", isDirectory: true)
        try fileManager.createDirectory(at: tempDirectory, withIntermediateDirectories: true)
        defer { try? fileManager.removeItem(at: tempDirectory) }

        if let overrideRaw = ProcessInfo.processInfo.environment["PAPERREADER_UV_DOWNLOAD_URL"]?
            .trimmingCharacters(in: .whitespacesAndNewlines),
           !overrideRaw.isEmpty,
           let overrideURL = URL(string: overrideRaw) {
            let expectedSHA = ProcessInfo.processInfo.environment["PAPERREADER_UV_DOWNLOAD_SHA256"]?
                .trimmingCharacters(in: .whitespacesAndNewlines)
            try await installUVFromRemoteArtifact(
                url: overrideURL,
                expectedSHA256: expectedSHA?.isEmpty == false ? expectedSHA : nil,
                tempDirectory: tempDirectory,
                destinationURL: destinationURL
            )
            await progress(1.0, "运行时工具 uv 就绪")
            return
        }

        var attemptErrors: [String] = []

        // 1. 主通道：官方 GitHub Releases（附带 .sha256 校验）
        do {
            let archiveName = UVBootstrapSupport.githubArchiveName()
            let archiveURL = URL(string: "https://github.com/astral-sh/uv/releases/latest/download/\(archiveName)")!
            let checksumURL = URL(string: "https://github.com/astral-sh/uv/releases/latest/download/\(archiveName).sha256")!
            let checksumData = try await fetchData(from: checksumURL, timeout: 25)
            guard let checksumText = String(data: checksumData, encoding: .utf8),
                  let expectedSHA = UVBootstrapSupport.parseSHA256Text(checksumText) else {
                throw AppError.validation("无法解析 uv 校验摘要。")
            }
            await progress(0.45, "正在下载独立运行时工具 uv…")
            try await installUVFromRemoteArtifact(
                url: archiveURL,
                expectedSHA256: expectedSHA,
                tempDirectory: tempDirectory,
                destinationURL: destinationURL
            )
            await progress(1.0, "运行时工具 uv 就绪")
            return
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            attemptErrors.append("GitHub: \(error.localizedDescription)")
        }

        // 2. 兜底通道：国内 PyPI Simple 镜像（从 wheel 链接提取 #sha256 校验）
        for mirrorURLString in Self.pypiMirrorURLs {
            try Task.checkCancellation()
            guard let indexURL = URL(string: "\(mirrorURLString)/uv/") else { continue }
            do {
                await progress(0.65, "正在从国内镜像获取 uv…")
                let indexData = try await fetchData(from: indexURL, timeout: 30)
                guard let html = String(data: indexData, encoding: .utf8),
                      let wheel = UVBootstrapSupport.parseLatestUVWheelFromSimpleIndex(
                        html: html,
                        baseURL: indexURL
                      ) else {
                    throw AppError.validation("镜像索引中未找到适配当前 Mac 架构的 uv 安装包。")
                }
                try await installUVFromRemoteArtifact(
                    url: wheel.url,
                    expectedSHA256: wheel.sha256,
                    tempDirectory: tempDirectory,
                    destinationURL: destinationURL
                )
                await progress(1.0, "运行时工具 uv 就绪")
                return
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                attemptErrors.append("\(indexURL.host ?? mirrorURLString): \(error.localizedDescription)")
            }
        }

        throw AppError.validation(
            "无法自动获取翻译引擎引导工具 uv（\(attemptErrors.joined(separator: "；"))）。请检查网络连接后重试。"
        )
    }

    private func installUVFromRemoteArtifact(
        url: URL,
        expectedSHA256: String?,
        tempDirectory: URL,
        destinationURL: URL
    ) async throws {
        let downloaded = try await downloadBootstrapArtifact(
            from: url,
            into: tempDirectory,
            expectedSHA256: expectedSHA256
        )
        let extracted = try await extractUVBinary(from: downloaded, tempDirectory: tempDirectory)
        try await installVerifiedUVBinary(extracted, to: destinationURL)
    }

    private func fetchData(from url: URL, timeout: TimeInterval) async throws -> Data {
        try Task.checkCancellation()
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.timeoutInterval = timeout
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.setValue(AppBranding.userAgent, forHTTPHeaderField: "User-Agent")

        let (data, response) = try await urlSession.data(for: request)
        try Task.checkCancellation()
        guard let http = response as? HTTPURLResponse else {
            throw AppError.validation("下载 \(url.lastPathComponent) 失败：未收到有效 HTTP 响应。")
        }
        guard (200..<300).contains(http.statusCode) else {
            throw AppError.validation("下载 \(url.lastPathComponent) 失败（HTTP \(http.statusCode)）。")
        }
        guard data.count <= Self.maxBootstrapDownloadBytes else {
            throw AppError.validation("下载文件 \(url.lastPathComponent) 超出体积限制。")
        }
        return data
    }

    private func downloadBootstrapArtifact(
        from url: URL,
        into tempDirectory: URL,
        expectedSHA256: String?
    ) async throws -> URL {
        let data = try await fetchData(from: url, timeout: 120)
        let fileName = url.lastPathComponent.isEmpty ? "uv-artifact" : url.lastPathComponent
        let fileURL = tempDirectory.appendingPathComponent(fileName, isDirectory: false)
        try data.write(to: fileURL, options: .atomic)

        if let expectedSHA256 {
            let valid = try UVBootstrapSupport.verifySHA256(fileURL: fileURL, expectedHex: expectedSHA256)
            guard valid else {
                throw AppError.validation("\(fileName) SHA-256 校验失败。")
            }
        }
        return fileURL
    }

    private func extractUVBinary(from artifactURL: URL, tempDirectory: URL) async throws -> URL {
        let extractDir = tempDirectory.appendingPathComponent("extract-\(UUID().uuidString)", isDirectory: true)
        try fileManager.createDirectory(at: extractDir, withIntermediateDirectories: true)

        let lowerName = artifactURL.lastPathComponent.lowercased()
        if lowerName.hasSuffix(".tar.gz") || lowerName.hasSuffix(".tgz") {
            let result = try await runProcess(
                executable: URL(fileURLWithPath: "/usr/bin/tar"),
                arguments: ["-xzf", artifactURL.path, "-C", extractDir.path]
            )
            guard result.exitCode == 0 else {
                throw AppError.validation("解压 uv 归档失败：\(result.summary)")
            }
            return try locateUVBinary(in: extractDir)
        } else if lowerName.hasSuffix(".whl") || lowerName.hasSuffix(".zip") {
            let result = try await runProcess(
                executable: URL(fileURLWithPath: "/usr/bin/unzip"),
                arguments: ["-q", "-o", artifactURL.path, "-d", extractDir.path]
            )
            guard result.exitCode == 0 else {
                throw AppError.validation("解压 uv wheel 失败：\(result.summary)")
            }
            return try locateUVBinary(in: extractDir)
        } else {
            return artifactURL
        }
    }

    private func locateUVBinary(in directory: URL) throws -> URL {
        guard let enumerator = fileManager.enumerator(
            at: directory,
            includingPropertiesForKeys: [.isRegularFileKey],
            options: [.skipsHiddenFiles]
        ) else {
            throw AppError.validation("无法遍历 uv 解压目录。")
        }
        while let entry = enumerator.nextObject() as? URL {
            if entry.lastPathComponent == "uv" {
                let values = try? entry.resourceValues(forKeys: [.isRegularFileKey])
                if values?.isRegularFile == true {
                    return entry
                }
            }
        }
        throw AppError.validation("下载的归档中未找到 uv 可执行文件。")
    }

    private func installVerifiedUVBinary(_ sourceURL: URL, to destinationURL: URL) async throws {
        let stagingURL = destinationURL
            .deletingLastPathComponent()
            .appendingPathComponent(".uv.tmp-\(UUID().uuidString)", isDirectory: false)
        try? fileManager.removeItem(at: stagingURL)
        try fileManager.copyItem(at: sourceURL, to: stagingURL)
        try fileManager.setAttributes([.posixPermissions: 0o755], ofItemAtPath: stagingURL.path)

        let check = try await runProcess(executable: stagingURL, arguments: ["--version"])
        guard check.exitCode == 0 else {
            try? fileManager.removeItem(at: stagingURL)
            throw AppError.validation("uv 自检失败：\(check.summary)")
        }

        if fileManager.fileExists(atPath: destinationURL.path) {
            _ = try fileManager.replaceItemAt(destinationURL, withItemAt: stagingURL)
        } else {
            try fileManager.moveItem(at: stagingURL, to: destinationURL)
        }
        try fileManager.setAttributes([.posixPermissions: 0o755], ofItemAtPath: destinationURL.path)
    }

    private func runProcess(
        executable: URL,
        arguments: [String],
        environment: [String: String]? = nil
    ) async throws -> ProcessResult {
        try Task.checkCancellation()
        let process = Process()
        process.executableURL = executable
        process.arguments = arguments
        if let environment {
            process.environment = environment
        }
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
