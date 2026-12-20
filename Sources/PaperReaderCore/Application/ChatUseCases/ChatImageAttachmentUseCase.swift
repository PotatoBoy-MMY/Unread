//
//  ChatImageAttachmentUseCase.swift
//  PaperReaderCore
//
//  作用：封装对话截图/图片附件的本地沙盒持久化与安全路径解析，避免 Presentation 层直接访问文件系统。
//  运行：由 ReaderViewModel 与 ProjectDetailViewModel 调用。
//  输入：PNG/图像字节数据、所属论文/项目 ID 与可选标题。
//  输出：包含 relativePath 的 ChatMessageAttachment 实体或可渲染的本地 URL。
//  注意事项：所有图片经由 FileStorageService 写入受控子目录，不保存绝对路径到 SQLite。
//

import Foundation

public struct ChatImageAttachmentUseCase: Sendable {
    private let fileStorageService: FileStorageService

    public init(fileStorageService: FileStorageService) {
        self.fileStorageService = fileStorageService
    }

    public func saveImage(
        data: Data,
        paperID: String?,
        caption: String? = nil,
        sourceLocation: ProjectReadingLocation? = nil,
        fileExtension: String = "png"
    ) throws -> ChatMessageAttachment {
        let attachmentID = UUID().uuidString
        let ext = fileExtension.trimmingCharacters(in: CharacterSet(charactersIn: ". ")).lowercased()
        let safeExt = ext.isEmpty ? "png" : ext
        let folder = (paperID?.isEmpty == false)
            ? "Library/papers/\(paperID!)/chat-images"
            : "Library/chat-images"
        let relativePath = "\(folder)/\(attachmentID).\(safeExt)"
        _ = try fileStorageService.saveData(data, relativePath: relativePath)
        let mime = safeExt == "jpg" || safeExt == "jpeg" ? "image/jpeg" : "image/png"
        return ChatMessageAttachment(
            id: attachmentID,
            kind: .image,
            relativePath: relativePath,
            mimeType: mime,
            sourceLabel: caption,
            sourceLocation: sourceLocation
        )
    }

    public func resolveURL(relativePath: String) -> URL? {
        try? fileStorageService.resolve(relativePath: relativePath)
    }
}
