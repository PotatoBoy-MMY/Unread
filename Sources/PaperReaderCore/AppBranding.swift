//
//  AppBranding.swift
//  PaperReaderCore
//
//  作用：集中定义「不读论文」的外部显示名称与内部固定工程标识、版本号及开源仓库常量。
//  运行：由界面层、存储路径、网络 User-Agent 及自动更新模块直接引用。
//  输入：可选传入宿主 Bundle（默认 .main）读取打包版本号。
//  输出：统一的品牌显示名、内部工程标识、GitHub Release 地址与当前语义版本号。
//  注意事项：用户可见显示名固定为「不读论文」，内部工程标识固定保留 PaperReader，二者不得混用或批量替换。
//

import Foundation

public enum AppBranding {
    public static let displayName = "不读论文"
    public static let userAgent = "PaperReader/1.0"
    public static let applicationSupportDirectoryName = "PaperReader"
    public static let bundleIdentifier = "com.potatoboy.paperreader"
    public static let executableName = "PaperReader"
    public static let fallbackVersion = "0.1.1"

    public static let githubRepositoryOwner = "PotatoBoy-MMY"
    public static let githubRepositoryName = "Unread"

    public static var githubRepositoryURL: URL {
        URL(string: "https://github.com/\(githubRepositoryOwner)/\(githubRepositoryName)")!
    }

    public static var githubLatestReleaseAPIURL: URL {
        URL(string: "https://api.github.com/repos/\(githubRepositoryOwner)/\(githubRepositoryName)/releases/latest")!
    }

    public static var githubReleasesPageURL: URL {
        URL(string: "https://github.com/\(githubRepositoryOwner)/\(githubRepositoryName)/releases")!
    }

    public static func currentVersion(bundle: Bundle = .main) -> String {
        if let raw = bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                return trimmed
            }
        }
        return fallbackVersion
    }
}
