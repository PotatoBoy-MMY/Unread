//
//  DefaultVisualContextProvider.swift
//  PaperReaderCore
//
//  作用：实现 VisualContextProvider，支持整页与基于归一化坐标的 PDF 局部区域高清截图导出。
//  运行：由 Region Crop 截图操作与多模态工具链调用，输出临时 PNG 文件供对话附件或 Vision MCP 使用。
//  输入：paperID、可选 attachmentID、页码索引以及可选左下角原点归一化矩形区域。
//  输出：PreparedVisualContextAsset 临时文件描述符。
//  注意事项：区域裁剪按 PDF mediaBox 左下角原点映射并通过 CoreGraphics 2x 光栅化；使用方用毕应调用 release。
//

import AppKit
import Foundation
import PDFKit

public final class DefaultVisualContextProvider: VisualContextProvider, @unchecked Sendable {
    private enum Constants {
        static let maxRenderedLongEdge: CGFloat = 1_600
        static let regionRenderScale: CGFloat = 2.0
    }

    private let paperRepository: PaperRepository
    private let attachmentRepository: AttachmentRepository
    private let fileStorageService: FileStorageService
    private let fileManager: FileManager

    public init(
        paperRepository: PaperRepository,
        attachmentRepository: AttachmentRepository,
        fileStorageService: FileStorageService,
        fileManager: FileManager = .default
    ) {
        self.paperRepository = paperRepository
        self.attachmentRepository = attachmentRepository
        self.fileStorageService = fileStorageService
        self.fileManager = fileManager
    }

    public func prepareCurrentVisual(
        paperID: String,
        attachmentID: String?,
        currentPage: Int
    ) async throws -> PreparedVisualContextAsset {
        try await renderPDFRegion(
            paperID: paperID,
            attachmentID: attachmentID,
            pageIndex: currentPage,
            normalizedRect: nil
        )
    }

    public func renderPDFRegion(
        paperID: String,
        attachmentID: String?,
        pageIndex: Int,
        normalizedRect: NormalizedPDFRect?
    ) async throws -> PreparedVisualContextAsset {
        guard let paper = try await paperRepository.find(id: paperID) else {
            throw AppError.notFound("未找到当前论文。")
        }
        let attachment: Attachment
        if let attachmentID {
            guard let found = try await attachmentRepository.find(id: attachmentID, paperID: paperID) else {
                throw AppError.notFound("未找到当前附件。")
            }
            attachment = found
        } else if let main = try await attachmentRepository.mainAttachment(for: paper) {
            attachment = main
        } else {
            throw AppError.notFound("当前论文没有可识别的附件。")
        }

        let sourceURL = try fileStorageService.resolve(relativePath: attachment.relativePath)
        switch attachment.previewKind {
        case .image:
            let asset = try copyImageAttachment(attachment: attachment, sourceURL: sourceURL)
            return asset
        case .pdf:
            return try renderPDFPage(
                attachment: attachment,
                sourceURL: sourceURL,
                currentPage: pageIndex,
                normalizedRect: normalizedRect
            )
        case .text, .unsupported:
            throw AppError.validation("当前附件不支持视觉识别。")
        }
    }

    public func release(asset: PreparedVisualContextAsset) async {
        try? fileManager.removeItem(atPath: asset.filePath)
    }

    private func copyImageAttachment(attachment: Attachment, sourceURL: URL) throws -> PreparedVisualContextAsset {
        let ext = sourceURL.pathExtension.isEmpty ? "png" : sourceURL.pathExtension
        let destinationURL = temporaryURL(extension: ext)
        try fileManager.copyItem(at: sourceURL, to: destinationURL)
        return PreparedVisualContextAsset(
            id: destinationURL.lastPathComponent,
            filePath: destinationURL.path,
            mimeType: mimeType(forExtension: ext),
            source: "\(attachment.fileName)"
        )
    }

    private func renderPDFPage(
        attachment: Attachment,
        sourceURL: URL,
        currentPage: Int,
        normalizedRect: NormalizedPDFRect?
    ) throws -> PreparedVisualContextAsset {
        guard let document = PDFDocument(url: sourceURL), document.pageCount > 0 else {
            throw AppError.fileStorage("无法读取当前 PDF。")
        }
        let clampedPage = min(max(0, currentPage), max(0, document.pageCount - 1))
        guard let page = document.page(at: clampedPage) else {
            throw AppError.fileStorage("无法读取当前 PDF 页面。")
        }
        let bounds = page.bounds(for: .mediaBox)
        guard bounds.width > 0, bounds.height > 0 else {
            throw AppError.fileStorage("当前 PDF 页面尺寸无效。")
        }

        let targetRect: CGRect
        if let normalizedRect, !normalizedRect.isEmpty {
            targetRect = CGRect(
                x: bounds.minX + normalizedRect.x * bounds.width,
                y: bounds.minY + normalizedRect.y * bounds.height,
                width: normalizedRect.width * bounds.width,
                height: normalizedRect.height * bounds.height
            )
        } else {
            targetRect = bounds
        }

        let desiredScale = normalizedRect == nil
            ? min(Constants.regionRenderScale, Constants.maxRenderedLongEdge / max(targetRect.width, targetRect.height))
            : min(3.0, Constants.maxRenderedLongEdge / max(1, max(targetRect.width, targetRect.height)))
        let pixelWidth = max(16, Int((targetRect.width * desiredScale).rounded()))
        let pixelHeight = max(16, Int((targetRect.height * desiredScale).rounded()))
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let cgContext = CGContext(
            data: nil,
            width: pixelWidth,
            height: pixelHeight,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            throw AppError.fileStorage("无法创建 PDF 区域图像上下文。")
        }

        cgContext.setFillColor(NSColor.white.cgColor)
        cgContext.fill(CGRect(x: 0, y: 0, width: pixelWidth, height: pixelHeight))
        cgContext.scaleBy(x: CGFloat(pixelWidth) / targetRect.width, y: CGFloat(pixelHeight) / targetRect.height)
        cgContext.translateBy(x: -targetRect.minX, y: -targetRect.minY)
        page.draw(with: .mediaBox, to: cgContext)

        guard let cgImage = cgContext.makeImage() else {
            throw AppError.fileStorage("无法渲染 PDF 截图图像。")
        }
        let bitmap = NSBitmapImageRep(cgImage: cgImage)
        guard let png = bitmap.representation(using: .png, properties: [:]) else {
            throw AppError.fileStorage("无法编码 PDF 截图 PNG。")
        }
        let destinationURL = temporaryURL(extension: "png")
        try png.write(to: destinationURL, options: [.atomic])
        let regionSuffix = normalizedRect == nil ? "" : "（局部截图）"
        return PreparedVisualContextAsset(
            id: destinationURL.lastPathComponent,
            filePath: destinationURL.path,
            mimeType: "image/png",
            source: "\(attachment.fileName) 第 \(clampedPage + 1) 页\(regionSuffix)"
        )
    }

    private func temporaryURL(extension ext: String) -> URL {
        fileManager.temporaryDirectory
            .appendingPathComponent("PaperReaderVision-\(UUID().uuidString)")
            .appendingPathExtension(ext)
    }

    private func mimeType(forExtension ext: String) -> String {
        switch ext.lowercased() {
        case "jpg", "jpeg":
            return "image/jpeg"
        case "gif":
            return "image/gif"
        case "heic":
            return "image/heic"
        case "heif":
            return "image/heif"
        case "tif", "tiff":
            return "image/tiff"
        case "bmp":
            return "image/bmp"
        case "webp":
            return "image/webp"
        default:
            return "image/png"
        }
    }
}
