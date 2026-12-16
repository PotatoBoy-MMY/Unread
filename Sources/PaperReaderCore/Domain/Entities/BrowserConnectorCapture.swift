//
//  BrowserConnectorCapture.swift
//  PaperReaderCore
//
//  作用：定义浏览器抓取扩展向本地服务提交的论文抓取快照实体。
//  运行：由 LocalBrowserConnectorHTTPServer 解析请求后构造，并传递给 ImportPaperFromBrowserConnectorUseCase。
//  输入：网页地址、PDF 下载地址、题录元数据、建议文件名及可选目标文件夹 ID。
//  输出：不可变的 Sendable 领域值对象 BrowserConnectorCapture。
//  注意事项：targetFolderID 为 nil 时导入至「全部论文」根目录，不指定具体文件夹。
//

import Foundation

public struct BrowserConnectorCapture: Equatable, Sendable {
    public let pageURL: URL?
    public let pdfURL: URL
    public let metadata: PaperMetadata
    public let suggestedFileName: String?
    public let targetFolderID: String?
    public let capturedAt: Date

    public init(
        pageURL: URL?,
        pdfURL: URL,
        metadata: PaperMetadata,
        suggestedFileName: String? = nil,
        targetFolderID: String? = nil,
        capturedAt: Date = Date()
    ) {
        self.pageURL = pageURL
        self.pdfURL = pdfURL
        self.metadata = metadata
        self.suggestedFileName = suggestedFileName
        self.targetFolderID = targetFolderID
        self.capturedAt = capturedAt
    }
}
