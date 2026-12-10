//
//  SystemTranslationWorkspace.swift
//  PaperReaderCore
//
//  作用：实现 TranslationWorkspaceProviding 协议，封装全文翻译任务临时工作目录的创建与清理。
//  运行：在 TranslatePaperFullTextUseCase 调度 BabelDOC sidecar 时注入使用。
//  输入：临时目录前缀名称及待清理目录 URL。
//  输出：唯一的临时目录 URL。
//  注意事项：将 FileManager 细节隔离在 Infrastructure 层，保证 Application 用例保持分层纯洁性。
//

import Foundation

/// 系统临时目录实现：每次翻译使用独立子目录，结束后整体删除。
public struct SystemTranslationWorkspace: TranslationWorkspaceProviding {
    public init() {}

    private var fileManager: FileManager { .default }

    public func makeTemporaryDirectory(prefix: String) -> URL {
        let directory = fileManager.temporaryDirectory
            .appendingPathComponent("\(prefix)-\(UUID().uuidString)", isDirectory: true)
        try? fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }

    public func removeDirectory(at url: URL) {
        try? fileManager.removeItem(at: url)
    }
}
