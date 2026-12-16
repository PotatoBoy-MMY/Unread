//
//  MacOSAppUpdateInstallService.swift
//  PaperReaderCore
//
//  作用：下载 GitHub Release 中的 .dmg/.zip 更新包、校验 SHA-256 与代码签名、静默挂载提取 .app 并执行原子替换重启。
//  运行：由 PerformAppUpdateUseCase 调用；当运行在 .app Bundle 且父目录可写时执行无感替换，开发态或只读卷自动下载至「下载」目录并打开。
//  输入：目标 AppReleaseInfo、当前 CPU 架构及下载进度回调。
//  输出：AppUpdateInstallPlan（准备就绪待重启 / 已下载至下载目录 / 打开网页发布页）。
//  注意事项：全程支持任务取消；严禁将路径直接拼接进 shell 源码，替换脚本一律通过位置参数传参并在失败时回滚备份。
//

import AppKit
import CryptoKit
import Foundation

public final class MacOSAppUpdateInstallService: AppUpdateInstallService, @unchecked Sendable {
    public typealias FileDownloadHandler = @Sendable (
        _ url: URL,
        _ destinationURL: URL,
        _ onProgress: @escaping @Sendable (AppUpdateDownloadProgress) -> Void
    ) async throws -> Void

    public typealias TextDataFetcher = @Sendable (_ url: URL) async throws -> Data

    private static let maxDownloadBytes: Int64 = 500 * 1024 * 1024
    private static let maxChecksumManifestBytes = 1024 * 1024
    private static let stagingRootFolderName = "PaperReaderAppUpdates"

    private let fileManager: FileManager
    private let currentBundleURLProvider: @Sendable () -> URL
    private let stagingRootURL: URL
    private let downloadsDirectoryProvider: @Sendable () -> URL
    private let fileDownloader: FileDownloadHandler
    private let textDataFetcher: TextDataFetcher

    public init(
        fileManager: FileManager = .default,
        currentBundleURLProvider: @escaping @Sendable () -> URL = { Bundle.main.bundleURL },
        stagingRootURL: URL? = nil,
        downloadsDirectoryProvider: (@Sendable () -> URL)? = nil,
        fileDownloader: FileDownloadHandler? = nil,
        textDataFetcher: TextDataFetcher? = nil
    ) {
        self.fileManager = fileManager
        self.currentBundleURLProvider = currentBundleURLProvider
        self.stagingRootURL = stagingRootURL ?? fileManager.temporaryDirectory
            .appendingPathComponent(Self.stagingRootFolderName, isDirectory: true)
        self.downloadsDirectoryProvider = downloadsDirectoryProvider ?? {
            FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
                ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Downloads", isDirectory: true)
        }
        self.fileDownloader = fileDownloader ?? Self.defaultDownloadFile
        self.textDataFetcher = textDataFetcher ?? Self.defaultFetchTextData
    }

    public func downloadAndPrepareUpdate(
        release: AppReleaseInfo,
        architecture: AppArchitecture,
        onProgress: @escaping @Sendable (AppUpdateDownloadProgress) -> Void
    ) async throws -> AppUpdateInstallPlan {
        guard let asset = release.preferredAsset(for: architecture) else {
            return .openReleasePage(release: release, url: release.htmlURL)
        }

        guard asset.downloadURL.scheme?.lowercased() == "https" else {
            throw AppUpdateError.network("更新包下载地址必须使用 HTTPS 协议。")
        }

        cleanupStagedFiles()

        let sessionDir = stagingRootURL.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try fileManager.createDirectory(
            at: sessionDir,
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700]
        )

        var keepSessionDirectory = false
        defer {
            if !keepSessionDirectory {
                try? fileManager.removeItem(at: sessionDir)
            }
        }

        let safeFileName = Self.sanitizedAssetFileName(asset.name)
        let downloadedAssetURL = sessionDir.appendingPathComponent(safeFileName, isDirectory: false)

        try await fileDownloader(asset.downloadURL, downloadedAssetURL, onProgress)
        try Task.checkCancellation()

        if let manifestAsset = release.checksumManifestAsset {
            guard manifestAsset.downloadURL.scheme?.lowercased() == "https" else {
                throw AppUpdateError.checksumMismatch("校验清单地址必须使用 HTTPS 协议。")
            }
            let manifestData = try await textDataFetcher(manifestAsset.downloadURL)
            guard manifestData.count <= Self.maxChecksumManifestBytes,
                  let manifestText = String(data: manifestData, encoding: .utf8),
                  let expectedHash = Self.parseSHA256Checksum(from: manifestText, forAssetName: asset.name) else {
                throw AppUpdateError.checksumMismatch("未能从校验清单中匹配到 \(asset.name) 的 SHA-256 摘要。")
            }
            let actualHash = try Self.sha256Hex(forFileAt: downloadedAssetURL)
            guard actualHash.caseInsensitiveCompare(expectedHash) == .orderedSame else {
                throw AppUpdateError.checksumMismatch("更新包校验失败（SHA-256 不匹配），已中止安装。")
            }
        }

        try Task.checkCancellation()

        let currentBundleURL = currentBundleURLProvider()
        guard let targetAppURL = Self.resolveSeamlessTargetAppURL(
            bundleURL: currentBundleURL,
            fileManager: fileManager
        ) else {
            let savedFileURL = try copyDownloadedInstallerToDownloads(
                from: downloadedAssetURL,
                preferredFileName: safeFileName
            )
            return .downloadedForManualOpen(release: release, fileURL: savedFileURL)
        }

        let stagedAppsDirectory = sessionDir.appendingPathComponent("StagedApp", isDirectory: true)
        try fileManager.createDirectory(
            at: stagedAppsDirectory,
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700]
        )

        let stagedAppURL: URL
        if asset.isDMG {
            stagedAppURL = try await extractAppFromDMG(
                dmgURL: downloadedAssetURL,
                sessionDir: sessionDir,
                stagedAppsDirectory: stagedAppsDirectory
            )
        } else {
            stagedAppURL = try await extractAppFromZIP(
                zipURL: downloadedAssetURL,
                sessionDir: sessionDir,
                stagedAppsDirectory: stagedAppsDirectory
            )
        }

        try Self.validateExtractedAppBundle(at: stagedAppURL, fileManager: fileManager)
        try await verifyCodeSignature(at: stagedAppURL)

        // 删除原始 DMG/ZIP 仅保留校验通过的 .app，减小临时空间占用
        try? fileManager.removeItem(at: downloadedAssetURL)
        keepSessionDirectory = true

        return .readyForSeamlessRelaunch(
            release: release,
            stagedAppURL: stagedAppURL,
            targetAppURL: targetAppURL
        )
    }

    public func applyPreparedUpdate(_ plan: AppUpdateInstallPlan) throws {
        switch plan {
        case .readyForSeamlessRelaunch(_, let stagedAppURL, let targetAppURL):
            try launchReplacementHelperAndTerminate(
                stagedAppURL: stagedAppURL,
                targetAppURL: targetAppURL
            )
        case .downloadedForManualOpen(_, let fileURL):
            openURLOnMainThread(fileURL)
        case .openReleasePage(_, let url):
            openURLOnMainThread(url)
        }
    }

    public func openReleasePage(_ url: URL) {
        openURLOnMainThread(url)
    }

    public func cleanupStagedFiles() {
        guard fileManager.fileExists(atPath: stagingRootURL.path) else {
            return
        }
        try? fileManager.removeItem(at: stagingRootURL)
    }

    // MARK: - 静态校验与解析辅助（供单元测试直接覆盖）

    /// 从 `SHA256SUMS.txt` 或 `.sha256` 文本中解析目标文件的 SHA-256 十六进制摘要。
    public static func parseSHA256Checksum(from manifest: String, forAssetName assetName: String) -> String? {
        let targetName = URL(fileURLWithPath: assetName).lastPathComponent
        let lines = manifest.components(separatedBy: .newlines)

        for rawLine in lines {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            if line.isEmpty || line.hasPrefix("#") {
                continue
            }

            let tokens = line.split(maxSplits: 1, whereSeparator: { $0 == " " || $0 == "\t" })
            guard tokens.count == 2 else { continue }

            let hashCandidate = String(tokens[0]).lowercased()
            guard hashCandidate.count == 64,
                  hashCandidate.allSatisfy({ ("0"..."9").contains($0) || ("a"..."f").contains($0) }) else {
                continue
            }

            var fileToken = String(tokens[1]).trimmingCharacters(in: .whitespacesAndNewlines)
            if fileToken.hasPrefix("*") {
                fileToken.removeFirst()
            }
            if fileToken.hasPrefix("./") {
                fileToken.removeFirst(2)
            }
            let fileBaseName = URL(fileURLWithPath: fileToken).lastPathComponent

            if fileToken == assetName || fileBaseName == targetName {
                return hashCandidate
            }
        }
        return nil
    }

    /// 判断当前运行中的 Bundle 是否支持原地无感替换；开发态（非 .app）、AppTranslocation 或只读卷返回 nil。
    public static func resolveSeamlessTargetAppURL(
        bundleURL: URL,
        fileManager: FileManager = .default
    ) -> URL? {
        let standardized = bundleURL.standardizedFileURL
        guard standardized.pathExtension.lowercased() == "app" else {
            return nil
        }
        let path = standardized.path
        if path.contains("/AppTranslocation/") || path.hasPrefix("/Volumes/") {
            return nil
        }

        let parentURL = standardized.deletingLastPathComponent()
        guard fileManager.isWritableFile(atPath: parentURL.path) else {
            return nil
        }
        if fileManager.fileExists(atPath: path), !fileManager.isWritableFile(atPath: path) {
            return nil
        }
        return standardized
    }

    /// 校验解压后的 .app Bundle 结构、Bundle Identifier 与可执行文件完整性。
    public static func validateExtractedAppBundle(
        at appURL: URL,
        expectedBundleIdentifier: String = AppBranding.bundleIdentifier,
        expectedExecutableName: String = AppBranding.executableName,
        fileManager: FileManager = .default
    ) throws {
        guard appURL.pathExtension.lowercased() == "app" else {
            throw AppUpdateError.invalidBundle("更新包中未找到有效的 .app 应用。")
        }

        let contentsURL = appURL.appendingPathComponent("Contents", isDirectory: true)
        let infoPlistURL = contentsURL.appendingPathComponent("Info.plist", isDirectory: false)
        guard fileManager.fileExists(atPath: infoPlistURL.path) else {
            throw AppUpdateError.invalidBundle("更新包缺少 Contents/Info.plist。")
        }

        let plistData: Data
        let plistObject: Any
        do {
            plistData = try Data(contentsOf: infoPlistURL)
            plistObject = try PropertyListSerialization.propertyList(from: plistData, options: [], format: nil)
        } catch {
            throw AppUpdateError.invalidBundle("无法读取更新包的 Info.plist。")
        }

        guard let info = plistObject as? [String: Any] else {
            throw AppUpdateError.invalidBundle("更新包的 Info.plist 格式无效。")
        }

        let bundleIdentifier = (info["CFBundleIdentifier"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard bundleIdentifier == expectedBundleIdentifier else {
            throw AppUpdateError.invalidBundle("更新包标识符不匹配（实际：\(bundleIdentifier)）。")
        }

        let executableName = (info["CFBundleExecutable"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard executableName == expectedExecutableName else {
            throw AppUpdateError.invalidBundle("更新包可执行文件名不匹配（实际：\(executableName)）。")
        }

        let executableURL = contentsURL
            .appendingPathComponent("MacOS", isDirectory: true)
            .appendingPathComponent(executableName, isDirectory: false)
        guard fileManager.isExecutableFile(atPath: executableURL.path) else {
            throw AppUpdateError.invalidBundle("更新包缺少可执行主程序。")
        }
    }

    public static func sha256Hex(forFileAt fileURL: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: fileURL)
        defer { try? handle.close() }

        var hasher = SHA256()
        while true {
            let chunk = try handle.read(upToCount: 1024 * 1024) ?? Data()
            if chunk.isEmpty {
                break
            }
            hasher.update(data: chunk)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    // MARK: - 内部下载与解压流程

    private func extractAppFromDMG(
        dmgURL: URL,
        sessionDir: URL,
        stagedAppsDirectory: URL
    ) async throws -> URL {
        let mountPoint = sessionDir.appendingPathComponent("Mount", isDirectory: true)
        try fileManager.createDirectory(
            at: mountPoint,
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700]
        )

        try await attachDMG(at: dmgURL, mountPoint: mountPoint)

        do {
            let sourceAppURL = try locateAppBundle(in: mountPoint)
            let destinationAppURL = stagedAppsDirectory.appendingPathComponent(sourceAppURL.lastPathComponent, isDirectory: true)
            _ = try await runProcess(
                executablePath: "/usr/bin/ditto",
                arguments: [sourceAppURL.path, destinationAppURL.path]
            )
            await detachDMG(at: mountPoint)
            return destinationAppURL
        } catch {
            await detachDMG(at: mountPoint)
            throw error
        }
    }

    private func attachDMG(at dmgURL: URL, mountPoint: URL) async throws {
        let maxAttempts = 4
        var lastError: Error?

        for attempt in 1...maxAttempts {
            try Task.checkCancellation()
            do {
                _ = try await runProcess(
                    executablePath: "/usr/bin/hdiutil",
                    arguments: ["attach", dmgURL.path, "-nobrowse", "-readonly", "-noautoopen", "-mountpoint", mountPoint.path]
                )
                return
            } catch {
                lastError = error
                await detachDMG(at: mountPoint)
                guard attempt < maxAttempts else {
                    break
                }
                let delayNanoseconds = UInt64(Double(attempt) * 1.5 * 1_000_000_000)
                try await Task.sleep(nanoseconds: delayNanoseconds)
            }
        }

        if let lastError {
            throw lastError
        }
    }

    private func detachDMG(at mountPoint: URL) async {
        _ = try? await runProcess(
            executablePath: "/usr/bin/hdiutil",
            arguments: ["detach", mountPoint.path, "-force"]
        )
    }

    private func extractAppFromZIP(
        zipURL: URL,
        sessionDir: URL,
        stagedAppsDirectory: URL
    ) async throws -> URL {
        let extractDir = sessionDir.appendingPathComponent("Extract", isDirectory: true)
        try fileManager.createDirectory(
            at: extractDir,
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700]
        )

        _ = try await runProcess(
            executablePath: "/usr/bin/ditto",
            arguments: ["-x", "-k", zipURL.path, extractDir.path]
        )

        let sourceAppURL = try locateAppBundle(in: extractDir)
        let destinationAppURL = stagedAppsDirectory.appendingPathComponent(sourceAppURL.lastPathComponent, isDirectory: true)
        _ = try await runProcess(
            executablePath: "/usr/bin/ditto",
            arguments: [sourceAppURL.path, destinationAppURL.path]
        )
        return destinationAppURL
    }

    private func locateAppBundle(in rootDirectory: URL) throws -> URL {
        let items = try fileManager.contentsOfDirectory(
            at: rootDirectory,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        )

        let appCandidates = items.filter { $0.pathExtension.lowercased() == "app" }
        let preferredName = "\(AppBranding.displayName).app"
        if let exact = appCandidates.first(where: { $0.lastPathComponent == preferredName }) {
            return exact
        }
        if let first = appCandidates.first {
            return first
        }
        throw AppUpdateError.extractionFailed("安装包内未找到可执行的 .app 文件。")
    }

    private func verifyCodeSignature(at appURL: URL) async throws {
        do {
            _ = try await runProcess(
                executablePath: "/usr/bin/codesign",
                arguments: ["--verify", "--deep", "--strict", appURL.path]
            )
        } catch {
            throw AppUpdateError.invalidBundle("更新包签名校验失败，请前往 GitHub Release 页面核对下载。")
        }
    }

    private func copyDownloadedInstallerToDownloads(from sourceURL: URL, preferredFileName: String) throws -> URL {
        let downloadsDir = downloadsDirectoryProvider()
        try fileManager.createDirectory(at: downloadsDir, withIntermediateDirectories: true)

        let targetURL = uniqueDestinationURL(in: downloadsDir, preferredFileName: preferredFileName)
        try fileManager.copyItem(at: sourceURL, to: targetURL)
        return targetURL
    }

    private func uniqueDestinationURL(in directory: URL, preferredFileName: String) -> URL {
        let initial = directory.appendingPathComponent(preferredFileName, isDirectory: false)
        if !fileManager.fileExists(atPath: initial.path) {
            return initial
        }
        let baseName = (preferredFileName as NSString).deletingPathExtension
        let ext = (preferredFileName as NSString).pathExtension
        var index = 2
        while true {
            let candidateName = ext.isEmpty ? "\(baseName) (\(index))" : "\(baseName) (\(index)).\(ext)"
            let candidate = directory.appendingPathComponent(candidateName, isDirectory: false)
            if !fileManager.fileExists(atPath: candidate.path) {
                return candidate
            }
            index += 1
        }
    }

    private func launchReplacementHelperAndTerminate(stagedAppURL: URL, targetAppURL: URL) throws {
        let stagingDir = stagedAppURL.deletingLastPathComponent().deletingLastPathComponent()
        let scriptURL = stagingDir.appendingPathComponent("apply_update.sh", isDirectory: false)

        // 所有路径均通过位置参数 $1-$4 传入，不在脚本正文中拼接任何用户或目录路径
        let scriptBody = """
        #!/bin/sh
        set -eu
        PID="$1"
        STAGED_APP="$2"
        TARGET_APP="$3"
        STAGING_DIR="$4"

        i=0
        while kill -0 "$PID" 2>/dev/null; do
          i=$((i + 1))
          if [ "$i" -ge 150 ]; then
            break
          fi
          sleep 0.2
        done

        BACKUP_APP="${TARGET_APP}.backup-$$"
        if [ -e "$TARGET_APP" ]; then
          mv "$TARGET_APP" "$BACKUP_APP"
        fi

        if mv "$STAGED_APP" "$TARGET_APP"; then
          rm -rf "$BACKUP_APP"
          /usr/bin/xattr -dr com.apple.quarantine "$TARGET_APP" 2>/dev/null || true
          /usr/bin/open -n "$TARGET_APP"
        else
          if [ -e "$BACKUP_APP" ] && [ ! -e "$TARGET_APP" ]; then
            mv "$BACKUP_APP" "$TARGET_APP" || true
          fi
          exit 1
        fi

        rm -rf "$STAGING_DIR"
        """

        try scriptBody.write(to: scriptURL, atomically: true, encoding: .utf8)
        try fileManager.setAttributes([.posixPermissions: 0o700], ofItemAtPath: scriptURL.path)

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = [
            scriptURL.path,
            String(ProcessInfo.processInfo.processIdentifier),
            stagedAppURL.path,
            targetAppURL.path,
            stagingDir.path
        ]
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        process.qualityOfService = .utility

        do {
            try process.run()
        } catch {
            throw AppUpdateError.installFailed("启动更新替换进程失败：\(error.localizedDescription)")
        }

        if Thread.isMainThread {
            MainActor.assumeIsolated {
                NSApplication.shared.terminate(nil)
            }
        } else {
            DispatchQueue.main.async {
                NSApplication.shared.terminate(nil)
            }
        }
    }

    private func openURLOnMainThread(_ url: URL) {
        if Thread.isMainThread {
            NSWorkspace.shared.open(url)
        } else {
            DispatchQueue.main.async {
                NSWorkspace.shared.open(url)
            }
        }
    }

    private func runProcess(executablePath: String, arguments: [String]) async throws -> String {
        try Task.checkCancellation()
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executablePath)
        process.arguments = arguments

        let outputPipe = Pipe()
        let errorPipe = Pipe()
        process.standardOutput = outputPipe
        process.standardError = errorPipe
        process.standardInput = FileHandle.nullDevice

        final class ContinuationState: @unchecked Sendable {
            private let lock = NSLock()
            private var resumed = false
            private var cancelled = false

            func markCancelled() -> Bool {
                lock.lock()
                defer { lock.unlock() }
                cancelled = true
                return !resumed
            }

            func finish(
                continuation: CheckedContinuation<String, Error>,
                result: Result<String, Error>
            ) {
                lock.lock()
                guard !resumed else {
                    lock.unlock()
                    return
                }
                resumed = true
                let wasCancelled = cancelled
                lock.unlock()

                if wasCancelled {
                    continuation.resume(throwing: CancellationError())
                    return
                }
                switch result {
                case .success(let value):
                    continuation.resume(returning: value)
                case .failure(let error):
                    continuation.resume(throwing: error)
                }
            }
        }

        final class DataBox: @unchecked Sendable {
            private let lock = NSLock()
            private var value = Data()

            func set(_ data: Data) {
                lock.lock()
                value = data
                lock.unlock()
            }

            func get() -> Data {
                lock.lock()
                defer { lock.unlock() }
                return value
            }
        }

        let state = ContinuationState()

        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                DispatchQueue.global(qos: .userInitiated).async {
                    let readGroup = DispatchGroup()
                    let outputBox = DataBox()
                    let errorBox = DataBox()

                    readGroup.enter()
                    DispatchQueue.global(qos: .utility).async {
                        outputBox.set(outputPipe.fileHandleForReading.readDataToEndOfFile())
                        readGroup.leave()
                    }

                    readGroup.enter()
                    DispatchQueue.global(qos: .utility).async {
                        errorBox.set(errorPipe.fileHandleForReading.readDataToEndOfFile())
                        readGroup.leave()
                    }

                    do {
                        try process.run()
                    } catch {
                        try? outputPipe.fileHandleForWriting.close()
                        try? errorPipe.fileHandleForWriting.close()
                        state.finish(
                            continuation: continuation,
                            result: .failure(AppUpdateError.extractionFailed("执行系统工具失败：\(error.localizedDescription)"))
                        )
                        return
                    }

                    if Task.isCancelled {
                        _ = state.markCancelled()
                        if process.isRunning {
                            process.terminate()
                        }
                    }

                    process.waitUntilExit()
                    readGroup.wait()

                    let finalOut = outputBox.get()
                    let finalErr = errorBox.get()

                    if Task.isCancelled || process.terminationReason == .uncaughtSignal {
                        state.finish(continuation: continuation, result: .failure(CancellationError()))
                        return
                    }

                    let output = String(data: finalOut, encoding: .utf8) ?? ""
                    let errorOutput = String(data: finalErr, encoding: .utf8) ?? ""
                    if process.terminationStatus == 0 {
                        state.finish(continuation: continuation, result: .success(output))
                    } else {
                        let detail = errorOutput.trimmingCharacters(in: .whitespacesAndNewlines)
                        let fallback = output.trimmingCharacters(in: .whitespacesAndNewlines)
                        let message = !detail.isEmpty ? detail : (!fallback.isEmpty ? fallback : "退出码 \(process.terminationStatus)")
                        state.finish(continuation: continuation, result: .failure(AppUpdateError.extractionFailed(message)))
                    }
                }
            }
        } onCancel: {
            if state.markCancelled(), process.isRunning {
                process.terminate()
            }
        }
    }

    private static func sanitizedAssetFileName(_ name: String) -> String {
        let base = URL(fileURLWithPath: name).lastPathComponent
        let sanitized = base.replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: ":", with: "_")
        return sanitized.isEmpty ? "UnreadUpdate.dmg" : sanitized
    }

    private static func defaultFetchTextData(from url: URL) async throws -> Data {
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.timeoutInterval = 20
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.setValue(AppBranding.userAgent, forHTTPHeaderField: "User-Agent")

        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            let code = (response as? HTTPURLResponse)?.statusCode ?? -1
            throw AppUpdateError.network("下载校验清单失败（HTTP \(code)）。")
        }
        return data
    }

    private static func defaultDownloadFile(
        from url: URL,
        destinationURL: URL,
        onProgress: @escaping @Sendable (AppUpdateDownloadProgress) -> Void
    ) async throws {
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.timeoutInterval = 30
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.setValue(AppBranding.userAgent, forHTTPHeaderField: "User-Agent")

        let delegate = DownloadSessionDelegate(
            destinationURL: destinationURL,
            maxBytes: maxDownloadBytes,
            onProgress: onProgress
        )
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 30
        config.timeoutIntervalForResource = 600
        let session = URLSession(configuration: config, delegate: delegate, delegateQueue: nil)
        let task = session.downloadTask(with: request)
        delegate.bind(task: task, session: session)

        try await withTaskCancellationHandler {
            try await delegate.start()
        } onCancel: {
            delegate.cancel()
        }
    }
}

private final class DownloadSessionDelegate: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    private let destinationURL: URL
    private let maxBytes: Int64
    private let onProgress: @Sendable (AppUpdateDownloadProgress) -> Void
    private let lock = NSLock()

    private var continuation: CheckedContinuation<Void, Error>?
    private var task: URLSessionDownloadTask?
    private var session: URLSession?
    private var moveError: Error?
    private var isCompleted = false
    private var isCancelled = false
    private var lastReportedPercent = -1
    private var lastReportedTime = Date.distantPast

    init(
        destinationURL: URL,
        maxBytes: Int64,
        onProgress: @escaping @Sendable (AppUpdateDownloadProgress) -> Void
    ) {
        self.destinationURL = destinationURL
        self.maxBytes = maxBytes
        self.onProgress = onProgress
    }

    func bind(task: URLSessionDownloadTask, session: URLSession) {
        lock.lock()
        self.task = task
        self.session = session
        let cancelled = isCancelled
        lock.unlock()
        if cancelled {
            task.cancel()
            session.invalidateAndCancel()
        }
    }

    func start() async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            lock.lock()
            if isCancelled {
                lock.unlock()
                continuation.resume(throwing: CancellationError())
                return
            }
            self.continuation = continuation
            let downloadTask = self.task
            lock.unlock()
            downloadTask?.resume()
        }
    }

    func cancel() {
        lock.lock()
        isCancelled = true
        let activeTask = task
        let activeSession = session
        lock.unlock()
        activeTask?.cancel()
        activeSession?.invalidateAndCancel()
    }

    func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didWriteData bytesWritten: Int64,
        totalBytesWritten: Int64,
        totalBytesExpectedToWrite: Int64
    ) {
        if totalBytesWritten > maxBytes {
            lock.lock()
            moveError = AppUpdateError.network("更新包体积超出限制，已停止下载。")
            lock.unlock()
            downloadTask.cancel()
            return
        }

        let expected: Int64? = totalBytesExpectedToWrite > 0 ? totalBytesExpectedToWrite : nil
        let progress = AppUpdateDownloadProgress(receivedBytes: totalBytesWritten, totalBytes: expected)
        let now = Date()
        let currentPercent = progress.percentInt ?? -1

        lock.lock()
        let shouldReport = currentPercent != lastReportedPercent || now.timeIntervalSince(lastReportedTime) >= 0.15
        if shouldReport {
            lastReportedPercent = currentPercent
            lastReportedTime = now
        }
        lock.unlock()

        if shouldReport {
            onProgress(progress)
        }
    }

    func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didFinishDownloadingTo location: URL
    ) {
        if let http = downloadTask.response as? HTTPURLResponse,
           !(200..<300).contains(http.statusCode) {
            lock.lock()
            moveError = AppUpdateError.network("下载更新失败，服务器返回 HTTP \(http.statusCode)。")
            lock.unlock()
            return
        }

        let fm = FileManager.default
        do {
            if fm.fileExists(atPath: destinationURL.path) {
                try fm.removeItem(at: destinationURL)
            }
            try fm.moveItem(at: location, to: destinationURL)
        } catch {
            lock.lock()
            moveError = AppUpdateError.installFailed("保存更新安装包失败：\(error.localizedDescription)")
            lock.unlock()
        }
    }

    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        didCompleteWithError error: Error?
    ) {
        lock.lock()
        guard !isCompleted else {
            lock.unlock()
            return
        }
        isCompleted = true
        let cont = continuation
        continuation = nil
        let recordedMoveError = moveError
        let cancelled = isCancelled
        self.session = nil
        self.task = nil
        lock.unlock()

        session.finishTasksAndInvalidate()

        if cancelled {
            cont?.resume(throwing: CancellationError())
        } else if let recordedMoveError {
            cont?.resume(throwing: recordedMoveError)
        } else if let error {
            let nsError = error as NSError
            if nsError.domain == NSURLErrorDomain && nsError.code == NSURLErrorCancelled {
                cont?.resume(throwing: CancellationError())
            } else {
                cont?.resume(throwing: AppUpdateError.network("下载更新失败：\(error.localizedDescription)"))
            }
        } else {
            cont?.resume(returning: ())
        }
    }
}
