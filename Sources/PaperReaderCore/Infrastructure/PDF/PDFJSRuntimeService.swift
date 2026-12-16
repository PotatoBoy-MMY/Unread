//
//  PDFJSRuntimeService.swift
//  PaperReaderCore
//
//  作用：准备并通过自定义 WKURLSchemeHandler 提供本地内嵌 PDF.js 深色阅读器静态资源。
//  运行：由 DarkPDFJSReaderRepresentable 在加载深色 PDF.js 阅读视图时使用。
//  输入：PaperReaderCore 资源包中的 pdfjs 目录、请求 URL 与沉浸模式开关。
//  输出：对应 JS/CSS/HTML 资源的 HTTP 响应流及携带初始沉浸参数的 viewer URL。
//  注意事项：资源路径解析优先使用 AppResourceBundle 以兼容独立 SwiftPM 运行与 .app 打包。
//

import Foundation

public final class PDFJSRuntimeService {
    public static let scheme = "paperreader-pdfjs"

    private let fileManager: FileManager
    private let bundle: Bundle
    private let temporaryStorage: LocalFileStorageService
    private let runtimePath: String
    private var bundledResources: LocalFileStorageService?

    public init(
        fileManager: FileManager = .default,
        bundle: Bundle = PDFJSRuntimeService.defaultResourceBundle(),
        temporaryDirectory: URL? = nil,
        runtimeID: UUID = UUID()
    ) {
        self.fileManager = fileManager
        self.bundle = bundle
        self.temporaryStorage = LocalFileStorageService(
            baseURL: temporaryDirectory ?? fileManager.temporaryDirectory, fileManager: fileManager
        )
        self.runtimePath = "PaperReaderPDFJS/\(runtimeID.uuidString)"
    }

    public var runtimeDirectory: URL {
        temporaryStorage.pdfJSDirectory(relativePath: runtimePath)
    }

    public func prepareViewer(
        documentURL: URL,
        currentPage: Int,
        zoomScale: Double,
        isImmersiveMode: Bool = false
    ) throws -> URL {
        guard let pdfjsRoot = bundle.url(forResource: "pdfjs", withExtension: nil) else {
            throw CocoaError(.fileNoSuchFile)
        }
        // 每个阅读器仅隔离自己的文档快照。静态脚本、字体和字符映射直接读取只读资源包。
        bundledResources = nil
        try temporaryStorage.replaceSnapshot(from: documentURL, relativePath: "\(runtimePath)/current.pdf")
        bundledResources = LocalFileStorageService(baseURL: pdfjsRoot, fileManager: fileManager)

        var components = URLComponents()
        components.scheme = Self.scheme
        components.host = "reader"
        components.path = "/viewer.html"
        components.queryItems = [
            URLQueryItem(name: "file", value: "current.pdf"),
            URLQueryItem(name: "page", value: "\(currentPage)"),
            URLQueryItem(name: "zoom", value: "\(zoomScale)"),
            URLQueryItem(name: "immersive", value: isImmersiveMode ? "1" : "0")
        ]

        guard let viewerURL = components.url else {
            throw CocoaError(.fileNoSuchFile)
        }
        return viewerURL
    }

    public func cleanupRuntimeFiles() {
        bundledResources = nil
        try? temporaryStorage.removeDirectory(relativePath: runtimePath)
    }

    public func resourceResponse(for requestURL: URL) throws -> PDFJSRuntimeResourceResponse {
        guard let bundledResources else {
            throw CocoaError(.fileNoSuchFile)
        }

        let relativePath = requestURL.path.isEmpty || requestURL.path == "/"
            ? "viewer.html"
            : String(requestURL.path.dropFirst())

        // 只有精确的 /current.pdf 可访问文档目录，其他请求始终限制在资源包的 pdfjs 下。
        let storage = requestURL.path == "/current.pdf"
            ? LocalFileStorageService(baseURL: runtimeDirectory, fileManager: fileManager)
            : bundledResources
        do {
            let maxBytes: UInt64 = requestURL.path == "/current.pdf"
                ? 512 * 1024 * 1024
                : 50 * 1024 * 1024
            let resource = try storage.mappedResource(
                relativePath: relativePath,
                maximumBytes: maxBytes
            )
            return PDFJSRuntimeResourceResponse(data: resource.data, mimeType: mimeType(for: resource.url))
        } catch AppError.fileStorage {
            throw CocoaError(.fileReadNoPermission)
        }
    }

    private func mimeType(for fileURL: URL) -> String {
        switch fileURL.pathExtension.lowercased() {
        case "html":
            "text/html"
        case "js", "mjs":
            "application/javascript"
        case "css":
            "text/css"
        case "pdf":
            "application/pdf"
        case "json", "map":
            "application/json"
        case "svg":
            "image/svg+xml"
        case "gif":
            "image/gif"
        case "png":
            "image/png"
        case "jpg", "jpeg":
            "image/jpeg"
        case "ttf":
            "font/ttf"
        case "otf":
            "font/otf"
        case "woff":
            "font/woff"
        case "woff2":
            "font/woff2"
        default:
            "application/octet-stream"
        }
    }

    public static func packagedResourceBundle(in mainBundle: Bundle = .main) -> Bundle? {
        AppResourceBundle.packagedResourceBundle(in: mainBundle)
    }

    public static func defaultResourceBundle(mainBundle: Bundle = .main) -> Bundle {
        AppResourceBundle.current(mainBundle: mainBundle)
    }
}

public struct PDFJSRuntimeResourceResponse {
    public let data: Data
    public let mimeType: String
}

private extension LocalFileStorageService {
    func pdfJSDirectory(relativePath: String) -> URL {
        baseURL.appendingPathComponent(relativePath, isDirectory: true)
    }
}
