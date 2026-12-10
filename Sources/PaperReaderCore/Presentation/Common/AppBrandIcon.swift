//
//  AppBrandIcon.swift
//  PaperReaderCore
//
//  作用：从资源 Bundle 加载「不读论文」品牌 Logo，并生成符合 macOS Dock 安全留白比例的高清图标。
//  运行：由 RootView 侧边栏品牌区与 PaperReaderAppDelegate（非 .app 形态运行时）在主线程调用。
//  输入：Resources/branding/AppIcon.png 静态图片资源及可选目标像素尺寸。
//  输出：原始透明圆角品牌 NSImage，或带 macOS HIG 安全边距与轻投影的 Dock NSImage。
//  注意事项：图片统一经 AppResourceBundle.current() 解析并缓存于主线程，确保 SwiftPM 开发态与打包 .app 形态均可读取。
//

import AppKit
import Foundation

@MainActor
public enum AppBrandIcon {
    private static let cachedSourceImage: NSImage? = {
        guard let url = AppResourceBundle.current().url(
            forResource: "AppIcon",
            withExtension: "png",
            subdirectory: "branding"
        ) else {
            return nil
        }
        return NSImage(contentsOf: url)
    }()

    /// 读取原始 1024x1024 透明圆角品牌 Logo（供侧边栏品牌区展示）。
    public static func loadNSImage() -> NSImage? {
        cachedSourceImage
    }

    /// 按 macOS HIG 图标安全边距比例（824 / 1024）生成精确像素尺寸的 Dock 图标。
    public static func loadDockNSImage(pixelSize: Int = 512) -> NSImage? {
        guard pixelSize > 0, let source = loadNSImage() else {
            return nil
        }
        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: pixelSize,
            pixelsHigh: pixelSize,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ),
        let context = NSGraphicsContext(bitmapImageRep: rep) else {
            return nil
        }

        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        context.imageInterpolation = .high

        let canvasSize = CGFloat(pixelSize)
        let insetRatio: CGFloat = (1024.0 - 824.0) / (2.0 * 1024.0)
        let inset = canvasSize * insetRatio
        let drawRect = NSRect(
            x: inset,
            y: inset,
            width: canvasSize - inset * 2.0,
            height: canvasSize - inset * 2.0
        )

        let shadow = NSShadow()
        shadow.shadowOffset = NSSize(width: 0, height: -canvasSize * 0.012)
        shadow.shadowBlurRadius = canvasSize * 0.025
        shadow.shadowColor = NSColor.black.withAlphaComponent(0.24)
        shadow.set()

        source.draw(
            in: drawRect,
            from: .zero,
            operation: .sourceOver,
            fraction: 1.0
        )

        context.flushGraphics()
        NSGraphicsContext.restoreGraphicsState()

        let result = NSImage(size: NSSize(width: pixelSize, height: pixelSize))
        result.addRepresentation(rep)
        return result
    }
}
