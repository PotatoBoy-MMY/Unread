import CoreGraphics
import Foundation
import ImageIO

/// 只缓存已缩小的预览图。串行解码，避免同时打开整段历史中的原始截图。
actor ChatImageThumbnailCache {
    static let shared = ChatImageThumbnailCache()
    private let images = NSCache<NSURL, CGImage>()

    init() {
        images.countLimit = 64
        images.totalCostLimit = 16 * 1024 * 1024
    }

    func image(for url: URL) -> CGImage? {
        guard !Task.isCancelled else { return nil }
        if let cached = images.object(forKey: url as NSURL) { return cached }
        guard let image = LocalFileStorageService.chatThumbnail(at: url), !Task.isCancelled else { return nil }
        images.setObject(image, forKey: url as NSURL, cost: image.bytesPerRow * image.height)
        return image
    }
}

extension LocalFileStorageService {
    /// URL 已由 ChatImageAttachmentUseCase 经存储服务校验。最大显示宽度为 220pt。
    fileprivate static func chatThumbnail(at url: URL) -> CGImage? {
        guard url.isFileURL,
              let source = CGImageSourceCreateWithURL(
                url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary
              ) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 440,
            kCGImageSourceShouldCacheImmediately: true
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }
}
