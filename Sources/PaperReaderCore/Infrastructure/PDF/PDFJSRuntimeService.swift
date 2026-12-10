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
    private let runtimeRoot: URL
    private var resourceRoot: URL?

    public init(
        fileManager: FileManager = .default,
        bundle: Bundle = PDFJSRuntimeService.defaultResourceBundle(),
        temporaryDirectory: URL? = nil,
        runtimeID: UUID = UUID()
    ) {
        self.fileManager = fileManager
        self.bundle = bundle
        self.runtimeRoot = (temporaryDirectory ?? fileManager.temporaryDirectory)
            .appendingPathComponent("PaperReaderPDFJS", isDirectory: true)
            .appendingPathComponent(runtimeID.uuidString, isDirectory: true)
    }

    public var runtimeDirectory: URL {
        runtimeRoot
    }

    public func prepareViewer(
        documentURL: URL,
        currentPage: Int,
        zoomScale: Double,
        isImmersiveMode: Bool = false
    ) throws -> URL {
        let pdfjsRoot = runtimeRoot.appendingPathComponent("pdfjs", isDirectory: true)
        try fileManager.createDirectory(at: runtimeRoot, withIntermediateDirectories: true)
        try ensurePDFJSResources(at: pdfjsRoot)

        let runtimePDFURL = pdfjsRoot.appendingPathComponent("current.pdf")
        if fileManager.fileExists(atPath: runtimePDFURL.path) {
            try fileManager.removeItem(at: runtimePDFURL)
        }
        try fileManager.copyItem(at: documentURL, to: runtimePDFURL)
        resourceRoot = pdfjsRoot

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
        resourceRoot = nil
        try? fileManager.removeItem(at: runtimeRoot)
    }

    public func resourceResponse(for requestURL: URL) throws -> PDFJSRuntimeResourceResponse {
        let fileURL = try resourceURL(for: requestURL)

        // 检查文件大小，防止读取超大文件导致内存耗尽（上限 50MB）
        let fileAttributes = try FileManager.default.attributesOfItem(atPath: fileURL.path)
        let fileSize = fileAttributes[.size] as? UInt64 ?? 0
        guard fileSize <= 50 * 1024 * 1024 else {
            throw CocoaError(.fileReadTooLarge)
        }

        let data = try Data(contentsOf: fileURL)
        return PDFJSRuntimeResourceResponse(
            data: data,
            mimeType: mimeType(for: fileURL)
        )
    }

    private func resourceURL(for requestURL: URL) throws -> URL {
        guard let resourceRoot else {
            throw CocoaError(.fileNoSuchFile)
        }

        let relativePath = requestURL.path.isEmpty || requestURL.path == "/"
            ? "viewer.html"
            : String(requestURL.path.dropFirst())

        let rootPath = resourceRoot
            .standardizedFileURL
            .resolvingSymlinksInPath()
            .path
        let fileURL = resourceRoot
            .appendingPathComponent(relativePath)
            .standardizedFileURL
            .resolvingSymlinksInPath()

        guard fileURL.path == rootPath || fileURL.path.hasPrefix(rootPath + "/") else {
            throw CocoaError(.fileReadNoPermission)
        }

        return fileURL
    }

    private func ensurePDFJSResources(at pdfjsRoot: URL) throws {
        guard let bundledPDFJSRoot = bundle.url(forResource: "pdfjs", withExtension: nil) else {
            throw CocoaError(.fileNoSuchFile)
        }

        if !fileManager.fileExists(atPath: pdfjsRoot.path) {
            try fileManager.copyItem(at: bundledPDFJSRoot, to: pdfjsRoot)
            return
        }

        try replaceResource(named: "viewer.html", from: bundledPDFJSRoot, to: pdfjsRoot)
        try replaceResource(named: "viewer.js", from: bundledPDFJSRoot, to: pdfjsRoot)
        try replaceResource(named: "build/pdf.mjs", from: bundledPDFJSRoot, to: pdfjsRoot)
        try replaceResource(named: "build/dark_color_mapper.mjs", from: bundledPDFJSRoot, to: pdfjsRoot)
    }

    private func replaceResource(named name: String, from sourceRoot: URL, to destinationRoot: URL) throws {
        let sourceURL = sourceRoot.appendingPathComponent(name)
        let destinationURL = destinationRoot.appendingPathComponent(name)

        try fileManager.createDirectory(
            at: destinationURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        if fileManager.fileExists(atPath: destinationURL.path) {
            try fileManager.removeItem(at: destinationURL)
        }
        try fileManager.copyItem(at: sourceURL, to: destinationURL)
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
