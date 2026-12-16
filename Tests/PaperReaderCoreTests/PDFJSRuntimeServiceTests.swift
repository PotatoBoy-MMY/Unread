//
//  PDFJSRuntimeServiceTests.swift
//  PaperReaderCoreTests
//
//  作用：针对 Dark PDF.js 运行时服务（PDFJSRuntimeService）的单元测试，验证资源打包定位、静态资源响应、路径穿越拦截、临时目录清理与扫描页/指针选区门控/沉浸模式滚动条脚本支持。
//  运行：在安装 Xcode 工具链后通过 `swift test --filter PDFJSRuntimeServiceTests` 运行。
//  输入：临时测试目录、模拟 `.app` Bundle 结构及样例 PDF 文件。
//  输出：断言资源响应 MIME 类型、内容契约与安全校验均符合预期。
//  注意事项：缺失 XCTest 的环境下经 `#if canImport(XCTest)` 条件编译跳过，相关契约亦在 PaperReaderSmokeTests 中覆盖。
//

import Foundation
@testable import PaperReaderCore

#if canImport(XCTest)
import XCTest

final class PDFJSRuntimeServiceTests: XCTestCase {
    func testPackagedResourceBundleUsesAppContentsResources() throws {
        let root = try temporaryDirectory()
        let appURL = root.appendingPathComponent("Fixture.app", isDirectory: true)
        let contentsURL = appURL.appendingPathComponent("Contents", isDirectory: true)
        let resourcesURL = contentsURL.appendingPathComponent("Resources", isDirectory: true)
        let resourceBundleURL = resourcesURL.appendingPathComponent("PaperReader_PaperReaderCore.bundle", isDirectory: true)
        try FileManager.default.createDirectory(at: resourceBundleURL, withIntermediateDirectories: true)
        try minimalAppInfoPlist().write(
            to: contentsURL.appendingPathComponent("Info.plist"),
            atomically: true,
            encoding: .utf8
        )

        let appBundle = try XCTUnwrap(Bundle(url: appURL))
        let packagedBundle = try XCTUnwrap(PDFJSRuntimeService.packagedResourceBundle(in: appBundle))

        XCTAssertEqual(packagedBundle.bundleURL.standardizedFileURL, resourceBundleURL.standardizedFileURL)
    }

    func testPrepareViewerServesPDFJSResourceAndRuntimePDF() throws {
        let root = try temporaryDirectory()
        let documentURL = root.appendingPathComponent("source.pdf")
        let pdfData = Data("%PDF-1.7\nfixture".utf8)
        try pdfData.write(to: documentURL)
        let service = PDFJSRuntimeService(temporaryDirectory: root, runtimeID: UUID(uuidString: "00000000-0000-0000-0000-000000000001")!)
        defer { service.cleanupRuntimeFiles() }

        let viewerURL = try service.prepareViewer(documentURL: documentURL, currentPage: 2, zoomScale: 1.25)
        XCTAssertEqual(viewerURL.scheme, PDFJSRuntimeService.scheme)
        XCTAssertEqual(viewerURL.host, "reader")
        XCTAssertEqual(viewerURL.path, "/viewer.html")

        let viewerResponse = try service.resourceResponse(for: URL(string: "\(PDFJSRuntimeService.scheme)://reader/viewer.html")!)
        XCTAssertEqual(viewerResponse.mimeType, "text/html")
        XCTAssertFalse(viewerResponse.data.isEmpty)

        let pdfResponse = try service.resourceResponse(for: URL(string: "\(PDFJSRuntimeService.scheme)://reader/current.pdf")!)
        XCTAssertEqual(pdfResponse.mimeType, "application/pdf")
        XCTAssertEqual(pdfResponse.data, pdfData)
    }

    func testViewerResourcesContainScannedPageDarkModeSupport() throws {
        let root = try temporaryDirectory()
        let documentURL = root.appendingPathComponent("source.pdf")
        try Data("%PDF-1.7\nfixture".utf8).write(to: documentURL)
        let service = PDFJSRuntimeService(temporaryDirectory: root)
        defer { service.cleanupRuntimeFiles() }

        _ = try service.prepareViewer(documentURL: documentURL, currentPage: 1, zoomScale: 1)

        let viewerResponse = try service.resourceResponse(for: URL(string: "\(PDFJSRuntimeService.scheme)://reader/viewer.html")!)
        let viewerHTML = try XCTUnwrap(String(data: viewerResponse.data, encoding: .utf8))
        XCTAssertTrue(viewerHTML.contains("paperReaderScannedDarkPage"))
        XCTAssertTrue(viewerHTML.contains("filter: invert(1) hue-rotate(180deg) saturate(0.85) contrast(0.92)"))

        let scriptResponse = try service.resourceResponse(for: URL(string: "\(PDFJSRuntimeService.scheme)://reader/viewer.js")!)
        XCTAssertEqual(scriptResponse.mimeType, "application/javascript")
        let viewerScript = try XCTUnwrap(String(data: scriptResponse.data, encoding: .utf8))
        XCTAssertTrue(viewerScript.contains("SCANNED_DARK_PAGE_CLASS"))
        XCTAssertTrue(viewerScript.contains("SCANNED_PAGE_SAMPLE_SIZE = 32"))
        XCTAssertTrue(viewerScript.contains("SCANNED_PAGE_AVERAGE_LUMINANCE_THRESHOLD = 0.70"))
        XCTAssertTrue(viewerScript.contains("eventBus.on(\"pagerendered\""))
        XCTAssertTrue(viewerScript.contains("updateScannedDarkPageClass"))
    }

    func testViewerResourcesContainPointerSelectionGatingSupport() throws {
        let root = try temporaryDirectory()
        let documentURL = root.appendingPathComponent("source.pdf")
        try Data("%PDF-1.7\nfixture".utf8).write(to: documentURL)
        let service = PDFJSRuntimeService(temporaryDirectory: root)
        defer { service.cleanupRuntimeFiles() }

        _ = try service.prepareViewer(documentURL: documentURL, currentPage: 1, zoomScale: 1)

        let scriptResponse = try service.resourceResponse(for: URL(string: "\(PDFJSRuntimeService.scheme)://reader/viewer.js")!)
        let viewerScript = try XCTUnwrap(String(data: scriptResponse.data, encoding: .utf8))
        XCTAssertTrue(viewerScript.contains("isPointerSelecting"))
        XCTAssertTrue(viewerScript.contains("selectionGestureBegan"))
        XCTAssertTrue(viewerScript.contains("selectionGestureEnded"))
        XCTAssertTrue(viewerScript.contains("paperReaderFinishPointerSelection"))
        XCTAssertTrue(viewerScript.contains("finishPointerSelection"))
    }

    func testViewerResourcesServeDarkColorMapperAndWireIntoPDFJS() throws {
        let root = try temporaryDirectory()
        let documentURL = root.appendingPathComponent("source.pdf")
        try Data("%PDF-1.7\nfixture".utf8).write(to: documentURL)
        let service = PDFJSRuntimeService(temporaryDirectory: root)
        defer { service.cleanupRuntimeFiles() }

        _ = try service.prepareViewer(documentURL: documentURL, currentPage: 1, zoomScale: 1)
        // 替换文档快照后仍应从资源包提供同一套脚本
        _ = try service.prepareViewer(documentURL: documentURL, currentPage: 1, zoomScale: 1)

        let mapperResponse = try service.resourceResponse(for: URL(string: "\(PDFJSRuntimeService.scheme)://reader/build/dark_color_mapper.mjs")!)
        XCTAssertEqual(mapperResponse.mimeType, "application/javascript")
        let mapperSource = try XCTUnwrap(String(data: mapperResponse.data, encoding: .utf8))
        XCTAssertTrue(mapperSource.contains("PAPER_READER_DARK_BACKGROUND"))
        XCTAssertTrue(mapperSource.contains("PAPER_READER_DARK_FOREGROUND"))
        XCTAssertTrue(mapperSource.contains("paperReaderMapDarkRGBTuple"))
        XCTAssertTrue(mapperSource.contains("paperReaderMapDarkRGBColor"))
        XCTAssertTrue(mapperSource.contains("paperReaderMapDarkCSSColor"))
        XCTAssertTrue(mapperSource.contains("paperReaderSetActiveTheme"))
        XCTAssertTrue(mapperSource.contains("paperReaderGetActiveForegroundHex"))

        let pdfJSResponse = try service.resourceResponse(for: URL(string: "\(PDFJSRuntimeService.scheme)://reader/build/pdf.mjs")!)
        XCTAssertEqual(pdfJSResponse.mimeType, "application/javascript")
        let pdfJSSource = try XCTUnwrap(String(data: pdfJSResponse.data, encoding: .utf8))
        XCTAssertTrue(pdfJSSource.contains("./dark_color_mapper.mjs"))
        XCTAssertTrue(pdfJSSource.contains("PAPER_READER_DARK_FOREGROUND_HEX"))
        XCTAssertTrue(pdfJSSource.contains("_paperReaderLuminositySMaskDepth"))
        XCTAssertTrue(pdfJSSource.contains("paperReaderMapDarkCSSColor"))

        let viewerHTMLResponse = try service.resourceResponse(for: URL(string: "\(PDFJSRuntimeService.scheme)://reader/viewer.html")!)
        let viewerHTML = try XCTUnwrap(String(data: viewerHTMLResponse.data, encoding: .utf8))
        XCTAssertTrue(viewerHTML.contains(#"data-paper-polarity="light""#))
        XCTAssertTrue(viewerHTML.contains("paperReaderScannedLightPage"))

        let viewerJSResponse = try service.resourceResponse(for: URL(string: "\(PDFJSRuntimeService.scheme)://reader/viewer.js")!)
        let viewerJS = try XCTUnwrap(String(data: viewerJSResponse.data, encoding: .utf8))
        XCTAssertTrue(viewerJS.contains("paperReaderApplyTheme"))
        XCTAssertTrue(viewerJS.contains("paperReaderScannedLightPage"))
        XCTAssertTrue(viewerJS.contains("blankSpaceClicked"))
        XCTAssertTrue(viewerJS.contains("viewportScrolled"))
    }

    func testViewerResourcesContainImmersiveScrollbarSupport() throws {
        let root = try temporaryDirectory()
        let documentURL = root.appendingPathComponent("source.pdf")
        try Data("%PDF-1.7\nfixture".utf8).write(to: documentURL)
        let service = PDFJSRuntimeService(temporaryDirectory: root)
        defer { service.cleanupRuntimeFiles() }

        let viewerURL = try service.prepareViewer(
            documentURL: documentURL,
            currentPage: 0,
            zoomScale: 1,
            isImmersiveMode: true
        )
        XCTAssertTrue(viewerURL.query?.contains("immersive=1") == true)

        let viewerResponse = try service.resourceResponse(for: URL(string: "\(PDFJSRuntimeService.scheme)://reader/viewer.html")!)
        let viewerHTML = try XCTUnwrap(String(data: viewerResponse.data, encoding: .utf8))
        XCTAssertTrue(viewerHTML.contains("paperReaderImmersive"))
        XCTAssertTrue(viewerHTML.contains("::-webkit-scrollbar"))
        XCTAssertTrue(viewerHTML.contains("prScrollbarVertical"))
        XCTAssertTrue(viewerHTML.contains("prScrollbarHorizontal"))

        let scriptResponse = try service.resourceResponse(for: URL(string: "\(PDFJSRuntimeService.scheme)://reader/viewer.js")!)
        let viewerScript = try XCTUnwrap(String(data: scriptResponse.data, encoding: .utf8))
        XCTAssertTrue(viewerScript.contains("paperReaderSetImmersiveMode"))
        XCTAssertTrue(viewerScript.contains("SCROLLBAR_IDLE_HIDE_DELAY_MS"))
        XCTAssertTrue(viewerScript.contains("detectActiveScrollbarAxes"))
    }

    func testReadersShareStaticAssetsAndKeepSeparatePDFSnapshots() throws {
        let root = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let source = root.appendingPathComponent("sample.pdf")
        let first = PDFJSRuntimeService(temporaryDirectory: root)
        let second = PDFJSRuntimeService(temporaryDirectory: root)
        let pdf = try XCTUnwrap(URL(string: "\(PDFJSRuntimeService.scheme)://reader/current.pdf"))
        let script = try XCTUnwrap(URL(string: "\(PDFJSRuntimeService.scheme)://reader/viewer.js"))
        let original = Data("%PDF-1.7\nfirst".utf8)
        let replacement = Data("%PDF-1.7\nsecond".utf8)
        try original.write(to: source)
        _ = try first.prepareViewer(documentURL: source, currentPage: 0, zoomScale: 1)
        try replacement.write(to: source, options: .atomic)
        _ = try second.prepareViewer(documentURL: source, currentPage: 1, zoomScale: 1)
        XCTAssertEqual(try first.resourceResponse(for: pdf).data, original)
        XCTAssertEqual(try second.resourceResponse(for: pdf).data, replacement)
        let files = try FileManager.default.contentsOfDirectory(atPath: first.runtimeDirectory.path)
        XCTAssertEqual(files, ["current.pdf"])
        let viewer = try first.resourceResponse(for: script)
        first.cleanupRuntimeFiles()
        XCTAssertThrowsError(try first.resourceResponse(for: script))
        XCTAssertThrowsError(try first.resourceResponse(for: pdf))
        XCTAssertEqual(try second.resourceResponse(for: script).data, viewer.data)
        XCTAssertEqual(try second.resourceResponse(for: pdf).data, replacement)
        second.cleanupRuntimeFiles()
    }

    func testResourceResponseRejectsPathTraversalOutsideRuntimeRoot() throws {
        let root = try temporaryDirectory()
        let documentURL = root.appendingPathComponent("source.pdf")
        try Data("%PDF-1.7\nfixture".utf8).write(to: documentURL)
        let service = PDFJSRuntimeService(temporaryDirectory: root)
        defer { service.cleanupRuntimeFiles() }

        _ = try service.prepareViewer(documentURL: documentURL, currentPage: 1, zoomScale: 1)
        let traversalURL = URL(string: "\(PDFJSRuntimeService.scheme)://reader/../outside.txt")!

        XCTAssertThrowsError(try service.resourceResponse(for: traversalURL)) { error in
            XCTAssertEqual((error as? CocoaError)?.code, .fileReadNoPermission)
        }
    }

    func testCleanupRemovesRuntimeDirectory() throws {
        let root = try temporaryDirectory()
        let documentURL = root.appendingPathComponent("source.pdf")
        try Data("%PDF-1.7\nfixture".utf8).write(to: documentURL)
        let service = PDFJSRuntimeService(temporaryDirectory: root)

        _ = try service.prepareViewer(documentURL: documentURL, currentPage: 1, zoomScale: 1)
        XCTAssertTrue(FileManager.default.fileExists(atPath: service.runtimeDirectory.path))

        service.cleanupRuntimeFiles()
        XCTAssertFalse(FileManager.default.fileExists(atPath: service.runtimeDirectory.path))
    }

    private func temporaryDirectory() throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("PaperReaderPDFJSRuntimeServiceTests", isDirectory: true)
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func minimalAppInfoPlist() -> String {
        """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
        <plist version="1.0">
        <dict>
            <key>CFBundleExecutable</key>
            <string>Fixture</string>
            <key>CFBundleIdentifier</key>
            <string>com.example.fixture</string>
            <key>CFBundlePackageType</key>
            <string>APPL</string>
        </dict>
        </plist>
        """
    }
}
#endif
