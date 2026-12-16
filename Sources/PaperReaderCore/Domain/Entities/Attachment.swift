//
//  Attachment.swift
//  PaperReaderCore
//
//  作用：定义论文附件类型（AttachmentType）、预览分类（AttachmentPreviewKind）、角色（AttachmentRole）与 Attachment 实体。
//  运行：由仓储、导入用例及阅读器切换/对比分屏模块共同使用。
//  输入：附件文件元数据、SHA-256 校验和及相对存储路径。
//  输出：Equatable、Identifiable 且 Sendable 的 Attachment 领域模型。
//  注意事项：仅存储相对应用支持目录的 relativePath，不保存绝对路径。
//

import Foundation

public enum AttachmentType: String, Codable, Sendable {
    case pdf
    case other
}

public enum AttachmentPreviewKind: Equatable, Sendable {
    case pdf
    case image
    case text
    case unsupported

    public static func classify(fileName: String, fileType: AttachmentType) -> AttachmentPreviewKind {
        let fileExtension = (fileName as NSString).pathExtension.lowercased()

        if fileType == .pdf || fileExtension == "pdf" {
            return .pdf
        }

        if ["md", "markdown", "txt", "text"].contains(fileExtension) {
            return .text
        }

        if imageFileExtensions.contains(fileExtension) {
            return .image
        }

        return .unsupported
    }

    private static let imageFileExtensions: Set<String> = [
        "jpg",
        "jpeg",
        "png",
        "gif",
        "heic",
        "heif",
        "tif",
        "tiff",
        "bmp",
        "webp"
    ]
}

public enum AttachmentRole: String, Codable, Sendable {
    case paper
    case supplementary

    public var displayName: String {
        switch self {
        case .paper:
            return "正文"
        case .supplementary:
            return "附属文件"
        }
    }
}

public struct Attachment: Identifiable, Equatable, Sendable {
    public let id: String
    public let paperID: String
    public var fileName: String
    public var fileType: AttachmentType
    public var role: AttachmentRole
    public var relativePath: String
    public var fileSize: Int64
    public var checksum: String?
    public var createdAt: Date

    public init(
        id: String,
        paperID: String,
        fileName: String,
        fileType: AttachmentType,
        role: AttachmentRole = .paper,
        relativePath: String,
        fileSize: Int64,
        checksum: String?,
        createdAt: Date
    ) {
        self.id = id
        self.paperID = paperID
        self.fileName = fileName
        self.fileType = fileType
        self.role = role
        self.relativePath = relativePath
        self.fileSize = fileSize
        self.checksum = checksum
        self.createdAt = createdAt
    }
}

public extension Attachment {
    var previewKind: AttachmentPreviewKind {
        AttachmentPreviewKind.classify(fileName: fileName, fileType: fileType)
    }
}
