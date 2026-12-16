//
//  VisionPDFOCRService.swift
//  PaperReaderCore
//
//  作用：利用 macOS 原生 Vision 框架对扫描版或少文本 PDF 页面执行离线 OCR 文字与版面坐标识别。
//  运行：由 PDFKitPageTextExtractionService 与 PDFKitLayoutExtractionService 在页面嵌入文本不足时自动回退调用。
//  输入：PDFPage 对象及其页面边界。
//  输出：按阅读顺序排好序的识别文本或 PDFLayoutLine 版面行列表。
//  注意事项：Vision 归一化边界框同样以左下角为原点，与 PDFKit mediaBox 坐标天然一致；仅在文本稀疏页触发以避免多余开销。
//

import AppKit
import Foundation
import ImageIO
import PDFKit
import Vision

public enum VisionPDFOCRService {
    public static let sparseTextThreshold = 20

    public static func isSparseText(_ rawText: String?) -> Bool {
        let stripped = (rawText ?? "")
            .components(separatedBy: .whitespacesAndNewlines)
            .joined()
        return stripped.count < sparseTextThreshold
    }

    public static func recognizeLines(on page: PDFPage) -> [PDFLayoutLine] {
        let mediaBox = page.bounds(for: .mediaBox)
        guard mediaBox.width > 10, mediaBox.height > 10 else {
            return []
        }

        let maxLongEdge: CGFloat = 1_800
        let scale = min(2.5, maxLongEdge / max(mediaBox.width, mediaBox.height))
        let pixelWidth = max(32, Int((mediaBox.width * scale).rounded()))
        let pixelHeight = max(32, Int((mediaBox.height * scale).rounded()))
        let colorSpace = CGColorSpaceCreateDeviceRGB()

        guard let context = CGContext(
            data: nil,
            width: pixelWidth,
            height: pixelHeight,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return []
        }

        context.setFillColor(NSColor.white.cgColor)
        context.fill(CGRect(x: 0, y: 0, width: pixelWidth, height: pixelHeight))
        context.scaleBy(x: CGFloat(pixelWidth) / mediaBox.width, y: CGFloat(pixelHeight) / mediaBox.height)
        context.translateBy(x: -mediaBox.minX, y: -mediaBox.minY)
        page.draw(with: .mediaBox, to: context)

        guard let cgImage = context.makeImage() else {
            return []
        }

        return (try? recognizeLines(in: cgImage, mediaBox: mediaBox)) ?? []
    }

    /// 只解码第一帧的有界缩略图，应用 EXIF 方向后交给本机 Vision。
    static func recognizeImage(_ data: Data) throws -> String {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 2400
        ]
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
            throw AppError.validation("无法读取图片附件。")
        }
        let bounds = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        return try recognizeLines(in: image, mediaBox: bounds).map(\.text).joined(separator: "\n")
    }

    private static func recognizeLines(in cgImage: CGImage, mediaBox: CGRect) throws -> [PDFLayoutLine] {
        try Task.checkCancellation()
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.recognitionLanguages = ["zh-Hans", "en-US"]
        request.usesLanguageCorrection = true

        let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
        try handler.perform([request])
        try Task.checkCancellation()

        guard let observations = request.results, !observations.isEmpty else {
            return []
        }

        let lines: [PDFLayoutLine] = observations.compactMap { observation in
            guard let candidate = observation.topCandidates(1).first else {
                return nil
            }
            let text = candidate.string.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else {
                return nil
            }
            let box = observation.boundingBox
            let rect = PDFLayoutRect(
                x: mediaBox.minX + Double(box.minX) * Double(mediaBox.width),
                y: mediaBox.minY + Double(box.minY) * Double(mediaBox.height),
                width: max(4.0, Double(box.width) * Double(mediaBox.width)),
                height: max(6.0, Double(box.height) * Double(mediaBox.height))
            )
            return PDFLayoutLine(text: text, rect: rect)
        }

        return lines.sorted { lhs, rhs in
            if abs(lhs.rect.y - rhs.rect.y) > 4.0 {
                return lhs.rect.y > rhs.rect.y
            }
            return lhs.rect.x < rhs.rect.x
        }
    }

    public static func recognizeText(on page: PDFPage) -> String {
        recognizeLines(on: page).map(\.text).joined(separator: "\n")
    }
}
