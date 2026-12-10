//
//  SaveReaderStateUseCase.swift
//  PaperReaderCore
//
//  作用：持久化阅读器当前页码、缩放倍数与总页数以支持阅读进度恢复和文献库展示。
//  运行：由 ReaderViewModel 防抖调用以及关闭阅读器时强制刷新。
//  输入：paperID、attachmentID、currentPage、zoomScale 与可选 totalPages。
//  输出：持久化至 SQLite。
//  注意事项：totalPages 为 0 时数据库会保留既有的总页数记录。
//

import Foundation

public struct SaveReaderStateUseCase: Sendable {
    private let readerStateRepository: ReaderStateRepository

    public init(readerStateRepository: ReaderStateRepository) {
        self.readerStateRepository = readerStateRepository
    }

    public func execute(
        paperID: String,
        attachmentID: String,
        currentPage: Int,
        zoomScale: Double,
        totalPages: Int = 0
    ) async throws {
        let state = ReaderState(
            paperID: paperID,
            attachmentID: attachmentID,
            currentPage: currentPage,
            zoomScale: zoomScale,
            totalPages: totalPages,
            updatedAt: Date()
        )
        try await readerStateRepository.save(state)
    }
}
