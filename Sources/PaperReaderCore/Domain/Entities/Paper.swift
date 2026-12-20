//
//  Paper.swift
//  PaperReaderCore
//
//  作用：定义论文核心领域实体及阅读状态（未读、阅读中、已读）。
//  运行：由 PaperRepository 持久化并在论文库、项目、阅读器与检索用例中共享。
//  输入：PDF 导入提取、在线元信息补全或用户编辑的字段。
//  输出：值类型 Paper 实体。
//  注意事项：新增 readingStatus 与 lastOpenedAt 均提供向后兼容默认值。
//

import Foundation

public enum PaperReadingStatus: String, CaseIterable, Codable, Sendable {
    case unread
    case reading
    case finished

    public var displayName: String {
        switch self {
        case .unread: return "未读"
        case .reading: return "阅读中"
        case .finished: return "已读"
        }
    }

    public var systemImage: String {
        switch self {
        case .unread: return "circle"
        case .reading: return "book.circle"
        case .finished: return "checkmark.circle.fill"
        }
    }
}

public struct Paper: Identifiable, Equatable, Sendable {
    public let id: String
    public var title: String
    public var authors: [String]
    public var year: Int?
    public var venue: String?
    public var doi: String?
    public var abstract: String?
    public var tags: [String]
    public var mainAttachmentID: String?
    public var readingStatus: PaperReadingStatus
    public var lastOpenedAt: Date?
    /// 跨附件累计的有效阅读秒数，独立于题录和手动阅读状态。
    public let readingTime: TimeInterval
    public var createdAt: Date
    public var updatedAt: Date

    public init(
        id: String,
        title: String,
        authors: [String],
        year: Int?,
        venue: String?,
        doi: String?,
        abstract: String?,
        tags: [String],
        mainAttachmentID: String?,
        readingStatus: PaperReadingStatus = .unread,
        lastOpenedAt: Date? = nil,
        readingTime: TimeInterval = 0,
        createdAt: Date,
        updatedAt: Date
    ) {
        self.id = id
        self.title = title
        self.authors = authors
        self.year = year
        self.venue = venue
        self.doi = doi
        self.abstract = abstract
        self.tags = tags
        self.mainAttachmentID = mainAttachmentID
        self.readingStatus = readingStatus
        self.lastOpenedAt = lastOpenedAt
        self.readingTime = readingTime
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }
}
