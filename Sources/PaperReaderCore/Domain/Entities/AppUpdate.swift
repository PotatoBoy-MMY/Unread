//
//  AppUpdate.swift
//  PaperReaderCore
//
//  作用：定义应用自动更新所需的领域实体、语义版本号解析比较规则、架构资产筛选与安装计划模型。
//  运行：由自动更新服务、用例及界面视图模型共同引用。
//  输入：GitHub Release 元数据与本地运行版本号。
//  输出：可比较的版本号、首选安装包资产、更新检查结果与下载安装计划。
//  注意事项：Domain 层保持纯 Swift 基础能力，不依赖 AppKit、SwiftUI 或具体网络/挂载实现。
//

import Foundation

/// 遵循 SemVer 2.0.0 基本规范的语义化版本号。
public struct SemanticVersion: Equatable, Comparable, Hashable, Sendable, CustomStringConvertible {
    public let major: Int
    public let minor: Int
    public let patch: Int
    public let prerelease: String?

    public init(major: Int, minor: Int, patch: Int, prerelease: String? = nil) {
        self.major = major
        self.minor = minor
        self.patch = patch
        self.prerelease = prerelease
    }

    /// 解析形如 `v0.2.0`、`0.2.0`、`1.2` 或 `0.2.0-beta.1+build.4` 的版本号字符串。
    public init?(parsing raw: String) {
        var cleaned = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return nil }

        if cleaned.hasPrefix("v") || cleaned.hasPrefix("V") {
            cleaned.removeFirst()
        }
        guard !cleaned.isEmpty else { return nil }

        // 剥离 +build 元数据
        if let plusIndex = cleaned.firstIndex(of: "+") {
            cleaned = String(cleaned[..<plusIndex])
        }

        let coreString: String
        let prereleaseString: String?
        if let hyphenIndex = cleaned.firstIndex(of: "-") {
            coreString = String(cleaned[..<hyphenIndex])
            let suffix = String(cleaned[cleaned.index(after: hyphenIndex)...])
            guard !suffix.isEmpty else { return nil }
            let prereleaseSegments = suffix.split(separator: ".", omittingEmptySubsequences: false)
            guard !prereleaseSegments.contains(where: { $0.isEmpty }) else { return nil }
            prereleaseString = suffix
        } else {
            coreString = cleaned
            prereleaseString = nil
        }

        let parts = coreString.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 2 || parts.count == 3 else { return nil }

        var numbers: [Int] = []
        numbers.reserveCapacity(3)
        for part in parts {
            guard !part.isEmpty,
                  part.allSatisfy({ $0.isASCII && $0.isNumber }),
                  let value = Int(part),
                  value >= 0 else {
                return nil
            }
            numbers.append(value)
        }

        self.major = numbers[0]
        self.minor = numbers[1]
        self.patch = parts.count == 3 ? numbers[2] : 0
        self.prerelease = prereleaseString
    }

    public var description: String {
        if let prerelease {
            return "\(major).\(minor).\(patch)-\(prerelease)"
        }
        return "\(major).\(minor).\(patch)"
    }

    public static func < (lhs: SemanticVersion, rhs: SemanticVersion) -> Bool {
        if lhs.major != rhs.major { return lhs.major < rhs.major }
        if lhs.minor != rhs.minor { return lhs.minor < rhs.minor }
        if lhs.patch != rhs.patch { return lhs.patch < rhs.patch }

        switch (lhs.prerelease, rhs.prerelease) {
        case (nil, nil):
            return false
        case (nil, .some):
            // 正式版高于同号预发布版
            return false
        case (.some, nil):
            return true
        case (.some(let lPre), .some(let rPre)):
            return comparePrerelease(lPre, rPre)
        }
    }

    private static func comparePrerelease(_ lhs: String, _ rhs: String) -> Bool {
        let lParts = lhs.split(separator: ".", omittingEmptySubsequences: false)
        let rParts = rhs.split(separator: ".", omittingEmptySubsequences: false)
        let count = min(lParts.count, rParts.count)

        for index in 0..<count {
            let l = String(lParts[index])
            let r = String(rParts[index])
            if l == r { continue }

            let lIsNum = l.allSatisfy { $0.isASCII && $0.isNumber }
            let rIsNum = r.allSatisfy { $0.isASCII && $0.isNumber }

            switch (lIsNum, rIsNum) {
            case (true, true):
                let lVal = Int(l) ?? 0
                let rVal = Int(r) ?? 0
                if lVal != rVal { return lVal < rVal }
                if l.count != r.count { return l.count < r.count }
            case (true, false):
                return true
            case (false, true):
                return false
            case (false, false):
                return l < r
            }
        }
        return lParts.count < rParts.count
    }
}

/// 当前构建/运行所处的 macOS CPU 架构。
public enum AppArchitecture: String, Equatable, Sendable {
    case arm64
    case x86_64

    public static var current: AppArchitecture {
        #if arch(arm64)
        return .arm64
        #else
        return .x86_64
        #endif
    }
}

/// GitHub Release 附件描述。
public struct AppReleaseAsset: Equatable, Sendable {
    public let name: String
    public let downloadURL: URL
    public let size: Int64
    public let contentType: String?

    public init(name: String, downloadURL: URL, size: Int64, contentType: String? = nil) {
        self.name = name
        self.downloadURL = downloadURL
        self.size = size
        self.contentType = contentType
    }

    public var isDMG: Bool {
        name.lowercased().hasSuffix(".dmg")
    }

    public var isZIP: Bool {
        name.lowercased().hasSuffix(".zip")
    }

    public var isChecksumManifest: Bool {
        let lower = name.lowercased()
        return lower == "sha256sums.txt" || lower.hasSuffix(".sha256")
    }
}

/// 云端最新 Release 信息。
public struct AppReleaseInfo: Equatable, Sendable {
    public let tagName: String
    public let version: SemanticVersion
    public let title: String
    public let releaseNotes: String
    public let htmlURL: URL
    public let publishedAt: Date?
    public let isDraft: Bool
    public let isPrerelease: Bool
    public let assets: [AppReleaseAsset]

    public init(
        tagName: String,
        version: SemanticVersion,
        title: String,
        releaseNotes: String,
        htmlURL: URL,
        publishedAt: Date? = nil,
        isDraft: Bool = false,
        isPrerelease: Bool = false,
        assets: [AppReleaseAsset] = []
    ) {
        self.tagName = tagName
        self.version = version
        self.title = title
        self.releaseNotes = releaseNotes
        self.htmlURL = htmlURL
        self.publishedAt = publishedAt
        self.isDraft = isDraft
        self.isPrerelease = isPrerelease
        self.assets = assets
    }

    /// 优先选择匹配当前架构的 `.dmg` 安装包，其次 universal `.dmg`、匹配架构 `.zip` 等。
    public func preferredAsset(for architecture: AppArchitecture = .current) -> AppReleaseAsset? {
        var bestAsset: AppReleaseAsset?
        var bestScore = -1

        for asset in assets where asset.isDMG || asset.isZIP {
            let lower = asset.name.lowercased()
            let isUniversal = lower.contains("universal")
            let matchesArm64 = lower.contains("arm64") || lower.contains("aarch64") || lower.contains("apple-silicon") || lower.contains("apple_silicon")
            let matchesX64 = lower.contains("x86_64") || lower.contains("x64") || lower.contains("intel") || lower.contains("amd64")

            // 排除明确属于另一种架构的包
            switch architecture {
            case .arm64:
                if matchesX64 && !isUniversal && !matchesArm64 { continue }
            case .x86_64:
                if matchesArm64 && !isUniversal && !matchesX64 { continue }
            }

            let matchesCurrent = switch architecture {
            case .arm64: matchesArm64
            case .x86_64: matchesX64
            }

            let score: Int
            if matchesCurrent {
                score = asset.isDMG ? 600 : 400
            } else if isUniversal {
                score = asset.isDMG ? 500 : 300
            } else {
                score = asset.isDMG ? 200 : 100
            }

            if score > bestScore {
                bestScore = score
                bestAsset = asset
            }
        }

        return bestAsset
    }

    /// 对应的 SHA-256 校验清单文件（如 `SHA256SUMS.txt`）。
    public var checksumManifestAsset: AppReleaseAsset? {
        assets.first(where: \.isChecksumManifest)
    }
}

/// 版本检查结果。
public enum AppUpdateCheckResult: Equatable, Sendable {
    case upToDate(currentVersion: String)
    case updateAvailable(currentVersion: String, release: AppReleaseInfo)
}

/// 安装包下载进度。
public struct AppUpdateDownloadProgress: Equatable, Sendable {
    public let receivedBytes: Int64
    public let totalBytes: Int64?

    public init(receivedBytes: Int64, totalBytes: Int64?) {
        self.receivedBytes = receivedBytes
        self.totalBytes = totalBytes
    }

    public var fractionCompleted: Double? {
        guard let totalBytes, totalBytes > 0 else { return nil }
        return min(max(Double(receivedBytes) / Double(totalBytes), 0), 1)
    }

    public var percentInt: Int? {
        guard let fractionCompleted else { return nil }
        return Int((fractionCompleted * 100).rounded())
    }
}

/// 更新准备完成后的安装策略。
public enum AppUpdateInstallPlan: Equatable, Sendable {
    /// 已静默校验并准备好新 `.app`，用户确认重启后即可无感替换当前 `.app` 并拉起新版。
    case readyForSeamlessRelaunch(release: AppReleaseInfo, stagedAppURL: URL, targetAppURL: URL)
    /// 当前处于开发运行态或只读卷，已把 `.dmg`/`.zip` 下载到「下载」目录并自动打开。
    case downloadedForManualOpen(release: AppReleaseInfo, fileURL: URL)
    /// 未找到可直接下载的安装包资产，回退为打开 Release 页面。
    case openReleasePage(release: AppReleaseInfo, url: URL)
}

/// 应用自动更新错误类型。
public enum AppUpdateError: LocalizedError, Equatable, Sendable {
    case network(String)
    case invalidReleasePayload(String)
    case checksumMismatch(String)
    case extractionFailed(String)
    case invalidBundle(String)
    case installFailed(String)

    public var errorDescription: String? {
        switch self {
        case .network(let message),
             .invalidReleasePayload(let message),
             .checksumMismatch(let message),
             .extractionFailed(let message),
             .invalidBundle(let message),
             .installFailed(let message):
            return message
        }
    }
}
