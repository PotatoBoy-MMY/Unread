//
//  BlockEditorView.swift
//  PaperReaderCore
//
//  作用：提供笔记块编辑器统一 SwiftUI 视图、图片 DataURI 压缩编码器及 Markdown 文件导出助手。
//  运行：嵌入在 ReaderView（单篇笔记）和 ProjectDetailView（项目级笔记）中使用。
//  输入：BlockEditorController、初始 Markdown 与编辑/插图/页码跳转回调。
//  输出：跟随当前浅色/深色主题配色的编辑器组件与标准保存面板导出能力。
//  注意事项：Markdown 导出仅导出当前文档纯文本与内联链接，图片保留原引用的 Data URI 或相对路径。
//

import AppKit
import Foundation
import SwiftUI
import UniformTypeIdentifiers

enum NoteMarkdownExporter {
    @MainActor
    static func exportWithSavePanel(defaultTitle: String, markdown: String) -> Result<URL, Error>? {
        let panel = NSSavePanel()
        panel.title = "导出 Markdown 笔记"
        let sanitized = defaultTitle
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "/", with: "-")
        let baseName = sanitized.isEmpty ? "笔记" : sanitized
        panel.nameFieldStringValue = "\(baseName).md"
        panel.allowedContentTypes = [UTType(filenameExtension: "md") ?? .plainText]
        panel.canCreateDirectories = true

        guard panel.runModal() == .OK, let url = panel.url else {
            return nil
        }
        do {
            try markdown.write(to: url, atomically: true, encoding: .utf8)
            return .success(url)
        } catch {
            return .failure(error)
        }
    }
}

/// 编辑器加载请求：以唯一 ID 区分每次显式加载，确保连续切到相同内容时 `.onChange` 仍触发。
struct NoteLoadRequest: Equatable {
    let id: UUID
    let markdown: String

    init(markdown: String, id: UUID = UUID()) {
        self.id = id
        self.markdown = markdown
    }
}

/// 将用户选择的本地图片编码为 `data:` URI，避免 WKWebView 沙箱无法直接访问任意本地路径。
public enum NoteImageDataURIEncoder {
    private static let maxRawInlineBytes = 2 * 1024 * 1024
    private static let maxEncodedImageBytes = 3 * 1024 * 1024
    private static let maxImageDimension: CGFloat = 1_600

    public static func encode(fileURL: URL) throws -> String {
        let rawData: Data
        do {
            rawData = try Data(contentsOf: fileURL)
        } catch {
            throw AppError.fileStorage("无法读取所选图片文件。")
        }

        let ext = fileURL.pathExtension.lowercased()
        let directMimeType: String?
        switch ext {
        case "png":
            directMimeType = "image/png"
        case "jpg", "jpeg":
            directMimeType = "image/jpeg"
        case "gif":
            directMimeType = "image/gif"
        case "webp":
            directMimeType = "image/webp"
        default:
            directMimeType = nil
        }

        if let directMimeType,
           rawData.count <= maxRawInlineBytes,
           !exceedsMaxDimension(data: rawData) {
            return "data:\(directMimeType);base64,\(rawData.base64EncodedString())"
        }

        guard let image = NSImage(data: rawData) else {
            throw AppError.validation("不支持的图片格式或图片文件已损坏。")
        }
        let jpegData = try compressedJPEGData(from: image)
        guard jpegData.count <= maxEncodedImageBytes else {
            throw AppError.validation("图片体积过大，请选择更小的图片。")
        }
        return "data:image/jpeg;base64,\(jpegData.base64EncodedString())"
    }

    private static func exceedsMaxDimension(data: Data) -> Bool {
        guard let rep = NSBitmapImageRep(data: data) else {
            return false
        }
        return CGFloat(max(rep.pixelsWide, rep.pixelsHigh)) > maxImageDimension
    }

    private static func compressedJPEGData(from image: NSImage) throws -> Data {
        let sourceSize = image.size
        guard sourceSize.width > 0, sourceSize.height > 0 else {
            throw AppError.validation("图片尺寸无效。")
        }
        let maxSide = max(sourceSize.width, sourceSize.height)
        let scale = maxSide > maxImageDimension ? maxImageDimension / maxSide : 1.0
        let targetSize = NSSize(
            width: max(1, (sourceSize.width * scale).rounded()),
            height: max(1, (sourceSize.height * scale).rounded())
        )

        guard let bitmapRep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: Int(targetSize.width),
            pixelsHigh: Int(targetSize.height),
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ) else {
            throw AppError.fileStorage("图片处理失败。")
        }

        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmapRep)
        image.draw(
            in: NSRect(origin: .zero, size: targetSize),
            from: NSRect(origin: .zero, size: sourceSize),
            operation: .copy,
            fraction: 1.0
        )
        NSGraphicsContext.restoreGraphicsState()

        guard let data = bitmapRep.representation(
            using: .jpeg,
            properties: [.compressionFactor: NSNumber(value: 0.82)]
        ) else {
            throw AppError.fileStorage("图片压缩失败。")
        }
        return data
    }
}

/// WYSIWYG 块编辑器视图 — 包装 Tiptap（通过 WKWebView）
///
/// 使用方式：
/// ```swift
/// @State private var markdown = "# Hello"
/// @State private var controller = BlockEditorController()
///
/// BlockEditorView(
///     controller: controller,
///     scope: .paperNote(note.id), title: note.title,
///     initialMarkdown: markdown,
///     onContentChange: { newMD in markdown = newMD },
///     onRequestImage: { /* 打开图片选择器 */ }
/// )
/// ```
///
/// - `initialMarkdown` 仅在编辑器首次就绪时加载，后续变化通过 `controller.loadContent()` 手动触发
/// - `onContentChange` 在用户编辑内容时回调，不会触发循环更新
/// - `controller` 提供外部调用入口：loadContent / getContent / insertImage / focus
/// - 主题配色由本视图从 `colorScheme` 推导后注入，调用方无需传参
struct BlockEditorView: View {
    /// 编辑器控制器，由上层持有并提供给视图
    @ObservedObject var controller: BlockEditorController
    let scope: NoteEditorScope
    let title: String
    var isActive = true
    var onRename: ((String) -> Void)?

    /// 初始 Markdown 内容（仅加载一次）
    let initialMarkdown: String

    /// 内容变化回调（JS 编辑器 → SwiftUI）
    var onContentChange: ((String) -> Void)?

    /// 请求插入图片回调（触发上层图片选择逻辑）
    var onRequestImage: (() -> Void)?

    /// 编辑器就绪回调
    var onReady: (() -> Void)?

    /// 点击页码引用链接跳转回调（接收 0-based pageIndex）
    var onJumpToPage: ((Int) -> Void)?
    var onJumpToSource: ((ProjectReadingLocation) -> Void)?

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let tokens = ThemeTokens.forColorScheme(colorScheme)

        BlockEditorRepresentable(
            controller: controller,
            scope: scope, title: title, isActive: isActive, onRename: onRename,
            initialMarkdown: initialMarkdown,
            palette: BlockEditorPalette(tokens: tokens, colorScheme: colorScheme),
            onContentChange: onContentChange,
            onReady: onReady,
            onRequestImage: onRequestImage,
            onJumpToPage: onJumpToPage,
            onJumpToSource: onJumpToSource
        )
        .id(scope.key)
        .overlay {
            if let error = controller.errorMessage {
                VStack(spacing: 10) {
                    Text(error).font(.callout).foregroundStyle(tokens.danger)
                    Button("重新加载") { controller.retry(initialMarkdown) }
                }
                .padding()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(tokens.backgroundPrimary)
            }
        }
    }
}
