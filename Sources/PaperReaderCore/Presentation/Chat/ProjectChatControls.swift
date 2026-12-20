import AppKit
import ImageIO
import UniformTypeIdentifiers

/// 单篇和项目共用聊天面板，项目才提供跨文档动作。回跳由项目检查来源范围。
@MainActor
struct ProjectChatControls {
    let scope: ProjectQuestionScope
    let onChangeScope: @MainActor (ProjectQuestionScope) -> Void
    let focus: ProjectReadingLocation?
    let sourceName: @MainActor (ProjectReadingLocation) -> String
    let onJump: @MainActor (ProjectReadingLocation) -> Void
    let onRemove: @MainActor (String) -> Void
    let onSave: @MainActor (ChatMessage) async -> Bool
    let canCompare: @MainActor (ProjectReadingLocation) -> Bool
    let onCompare: @MainActor (ChatContextTraceEntry) -> Void
    let fileCount: Int
    let onCapture: (@MainActor () -> Void)?
    let onShowReference: @MainActor (ContextReference) -> Void
}

@MainActor
enum ChatImagePicker {
    static func choosePNG() throws -> Data? {
        let panel = NSOpenPanel()
        panel.title = "添加图片"
        panel.allowedContentTypes = [.image]
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return nil }
        let bytes = try LocalFileStorageService.readAttachment(at: url, limit: 32 * 1024 * 1024)
        guard let source = CGImageSourceCreateWithData(bytes as CFData, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                  kCGImageSourceCreateThumbnailFromImageAlways: true,
                  kCGImageSourceCreateThumbnailWithTransform: true,
                  kCGImageSourceThumbnailMaxPixelSize: 2560
              ] as CFDictionary),
              let data = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else {
            throw AppError.validation("无法读取这张图片。")
        }
        return data
    }
}
