//
//  VisualContextProvider.swift
//  PaperReaderCore
//
//  作用：定义论文当前页或局部矩形区域的图像渲染服务协议，供原生多模态识图与视觉 MCP 工具调用。
//  运行：由 DefaultVisualContextProvider 实现，支持整页渲染与精确局部截图裁剪。
//  输入：paperID、可选 attachmentID、页码索引及可选左下角原点归一化矩形 NormalizedPDFRect。
//  输出：临时 PNG/图像资产描述符 PreparedVisualContextAsset。
//  注意事项：通过协议扩展提供默认回退，保证已有测试替身无需强制修改。
//

import Foundation

public struct PreparedVisualContextAsset: Equatable, Sendable {
    public let id: String
    public let filePath: String
    public let mimeType: String
    public let source: String

    public init(id: String, filePath: String, mimeType: String, source: String) {
        self.id = id
        self.filePath = filePath
        self.mimeType = mimeType
        self.source = source
    }
}

public protocol VisualContextProvider: Sendable {
    func prepareCurrentVisual(paperID: String, attachmentID: String?, currentPage: Int) async throws -> PreparedVisualContextAsset
    func renderPDFRegion(
        paperID: String,
        attachmentID: String?,
        pageIndex: Int,
        normalizedRect: NormalizedPDFRect?
    ) async throws -> PreparedVisualContextAsset
    func release(asset: PreparedVisualContextAsset) async
}

public extension VisualContextProvider {
    func renderPDFRegion(
        paperID: String,
        attachmentID: String?,
        pageIndex: Int,
        normalizedRect: NormalizedPDFRect?
    ) async throws -> PreparedVisualContextAsset {
        try await prepareCurrentVisual(paperID: paperID, attachmentID: attachmentID, currentPage: pageIndex)
    }
}
