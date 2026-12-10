//
//  ReaderState.swift
//  PaperReaderCore
//
//  作用：定义单篇 PDF 附件的阅读进度状态实体（页码、缩放倍数与总页数）。
//  运行：由 ReaderStateRepository 持久化并在论文库进度展示和阅读器恢复时读取。
//  输入：当前页码（0-based）、缩放比例、总页数。
//  输出：值类型 ReaderState 及归一化阅读百分比。
//  注意事项：totalPages 默认为 0，仅在 totalPages > 0 时计算进度百分比。
//

import Foundation

public struct ReaderState: Equatable, Sendable {
    public let paperID: String
    public let attachmentID: String
    public var currentPage: Int
    public var zoomScale: Double
    public var totalPages: Int
    public var updatedAt: Date

    public init(
        paperID: String,
        attachmentID: String,
        currentPage: Int,
        zoomScale: Double,
        totalPages: Int = 0,
        updatedAt: Date
    ) {
        self.paperID = paperID
        self.attachmentID = attachmentID
        self.currentPage = currentPage
        self.zoomScale = zoomScale
        self.totalPages = totalPages
        self.updatedAt = updatedAt
    }

    public var progressFraction: Double? {
        guard totalPages > 0 else {
            return nil
        }
        return min(1.0, max(0.0, Double(currentPage + 1) / Double(totalPages)))
    }
}
