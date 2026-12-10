//
//  PaperRecognitionTests.swift
//  PaperReaderCoreTests
//
//  作用：验证标题、标识与学术题录的多阶段识别。
//  运行：由 SwiftPM 的 XCTest 目标运行。
//  输入：临时 PDF、合成版面行和题录服务替身。
//  输出：识别结果、查询顺序和入库行为的断言。
//  注意事项：在线查询与下载均使用替身。
//

#if canImport(XCTest)
import CoreGraphics
import CoreText
import Foundation
import XCTest
@testable import PaperReaderCore

final class PaperRecognitionTests: XCTestCase {
    func testArXivAndDOINormalization() {
        let examples = [
            "0704.0123": "0704.0123",
            "https://arxiv.org/abs/2405.00622v1": "2405.00622v1",
            "https://arxiv.org/pdf/2405.00622v1.pdf": "2405.00622v1",
            "https://arxiv.org/html/2405.00622v1": "2405.00622v1",
            "https://doi.org/10.48550/arXiv.2405.00622": "2405.00622",
            "https___arxiv.org_pdf_2405.00622v1.pdf": "2405.00622v1",
            "arxiv.org_pdf_hep-th_9901001v2.pdf": "hep-th/9901001v2",
            "a r X i v : 2 4 0 5 . 0 0 6 2 2 v 1": "2405.00622v1"
        ]
        for (input, expected) in examples {
            XCTAssertEqual(DefaultScholarlyMetadataLookupService.extractArXivID(from: input), expected)
            XCTAssertEqual(PDFKitPaperMetadataExtractionService.extractArXivID(from: input), expected)
        }
        for input in ["1998.12345", "2413.12345", "0605.12345", "4001.12345", "value 2405.00622", "arXiv:hep-th/9913001", "arXiv:2405.006221"] {
            XCTAssertNil(DefaultScholarlyMetadataLookupService.extractArXivID(from: input), input)
        }
        XCTAssertEqual(ScholarlyIdentifier.doi(in: "DOI: https://doi.org/10.1234/a%28b%29)."), "10.1234/a(b)")
        XCTAssertEqual(ScholarlyIdentifier.doi(inFileStem: "10.1234_article"), "10.1234/article")
        XCTAssertNil(ScholarlyIdentifier.doi(in: "110.1234/measurement"))
        XCTAssertNil(ScholarlyIdentifier.doi(in: "10.123/no-registrant"))
    }

    func testTitlePriorityAndNoise() {
        for override in ["arxiv.org/pdf/2405.00622", "notes.pdf", "未命名论文", "PII S0123456789012345", "10.1234/article", "hep-th/9901001"] {
            XCTAssertEqual(PaperTitleResolver.preferredTitle(extractedTitle: "Models", overrideTitle: override, fileStem: "filename"), "Models")
        }
        XCTAssertEqual(PaperTitleResolver.preferredTitle(extractedTitle: "Models", overrideTitle: "图神经网", fileStem: nil), "图神经网")
        XCTAssertEqual(PaperTitleResolver.trustedCandidate("Graph"), "Graph")
        XCTAssertEqual(PaperTitleResolver.preferredTitle(extractedTitle: nil, overrideTitle: nil, fileStem: "Graph_Models"), "Graph Models")
        XCTAssertTrue(PaperTitleResolver.looksGeneratedOrNoisyTitle("Graph Models", fileStem: "Graph_Models"))
        XCTAssertFalse(PaperTitleResolver.looksGeneratedOrNoisyTitle("Mining Social Graphs", fileStem: "Graph_Models"))
    }

    func testCJKLayoutUsesHeightWhenFontsAreUniformAndMergesShortLines() {
        typealias Line = PDFKitPaperMetadataExtractionService.LayoutLine
        let bounds = CGRect(x: 0, y: 0, width: 600, height: 800)
        let body = Line(text: "This paragraph provides enough characters to measure the typical body line height.",
                        rect: CGRect(x: 60, y: 240, width: 480, height: 10), fontSize: 12)
        let lines = [
            Line(text: "计算", rect: CGRect(x: 275, y: 335, width: 50, height: 22), fontSize: 12, isBold: true),
            Line(text: "语言学", rect: CGRect(x: 264, y: 307, width: 72, height: 20), fontSize: 12, isBold: true),
            Line(text: "a r X i v : 2 4 0 5 . 0 0 6 2 2 v 1",
                 rect: CGRect(x: 5, y: 295, width: 18, height: 280), fontSize: 12),
            body
        ]
        XCTAssertEqual(PDFKitPaperMetadataExtractionService.inferTitleFromLayout(lines: lines, pageBounds: bounds), "计算语言学")
        let shortTitle = Line(text: "Graph", rect: CGRect(x: 60, y: 620, width: 41, height: 20), fontSize: 0)
        XCTAssertEqual(PDFKitPaperMetadataExtractionService.inferTitleFromLayout(lines: [shortTitle, body], pageBounds: bounds), "Graph")
    }

    func testPDFExtractionReadsXMPAndIdentifiersThroughPageThree() async throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("scan.pdf")
        let xmp = """
        <x:xmpmeta xmlns:x="adobe:ns:meta/">
         <rdf:RDF xmlns:rdf="http://www.w3.org/1999/02/22-rdf-syntax-ns#">
          <rdf:Description rdf:about="" xmlns:dc="http://purl.org/dc/elements/1.1/"
             xmlns:prism="http://prismstandard.org/namespaces/basic/2.0/" prism:publicationName="Research Letters">
           <dc:title><rdf:Alt><rdf:li xml:lang="en">Translated Title</rdf:li><rdf:li xml:lang="x-default">计算语言学</rdf:li></rdf:Alt></dc:title>
           <dc:creator><rdf:Seq><rdf:li>García, Ana</rdf:li><rdf:li>李明</rdf:li></rdf:Seq></dc:creator>
           <prism:doi>10.1234/xmp-article</prism:doi>
          </rdf:Description>
         </rdf:RDF>
        </x:xmpmeta>
        """
        let pages = ["Measured values 1998.12345 and 2405.00999", "Unrelated decimal 2405.00621",
                     "a r X i v : 2 4 0 5 . 0 0 6 2 2 v 1"]
        try writePDF(to: url, pages: pages, xmp: xmp)
        let result = try await PDFKitPaperMetadataExtractionService().metadata(from: url)
        XCTAssertEqual(result.title, "计算语言学")
        XCTAssertEqual(result.authors, ["García, Ana", "李明"])
        XCTAssertEqual(result.doi, "10.1234/xmp-article")
        XCTAssertEqual(result.venue, "Research Letters")
        XCTAssertEqual(result.tags, ["arXiv:2405.00622v1"])

        let bodyOnly = directory.appendingPathComponent("body.pdf")
        try writePDF(to: bodyOnly, pages: [pages[0], pages[1], "DOI: 10.5678/page-three"])
        let bodyResult = try await PDFKitPaperMetadataExtractionService().metadata(from: bodyOnly)
        XCTAssertEqual(bodyResult.doi, "10.5678/page-three")
        XCTAssertTrue(bodyResult.tags.isEmpty)
    }

    func testLayoutFallsBackToPageAfterCover() async throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("cover.pdf")
        var bounds = CGRect(x: 0, y: 0, width: 612, height: 792)
        let context = try XCTUnwrap(CGContext(url as CFURL, mediaBox: &bounds, nil))
        context.beginPDFPage(nil)
        context.endPDFPage()
        context.beginPDFPage(nil)
        draw("Graph", in: context, at: CGPoint(x: 72, y: 705), fontSize: 24)
        draw("Abstract", in: context, at: CGPoint(x: 72, y: 635), fontSize: 10)
        draw("This article provides an analysis of graph structures and their uses.", in: context,
             at: CGPoint(x: 72, y: 605), fontSize: 10)
        context.endPDFPage()
        context.closePDF()

        let metadata = try await PDFKitPaperMetadataExtractionService().metadata(from: url)
        XCTAssertEqual(metadata.title, "Graph")
    }

    func testOnlineTitleRerankingAndSimilarityGuard() {
        let wrong = ScholarlyMetadataMatch(metadata: PaperMetadata(title: "An Introduction to Molecular Biology"), sourceName: "test")
        let close = ScholarlyMetadataMatch(metadata: PaperMetadata(title: "Graph Learning for Scientific Text"), sourceName: "test")
        let exact = ScholarlyMetadataMatch(metadata: PaperMetadata(title: "GRÁPH LEARNING FOR SCIENTIFIC TEXTS."), sourceName: "test")
        let query = "Graph learning for scientific texts"
        XCTAssertEqual(DefaultScholarlyMetadataLookupService.bestTitleMatch(for: query, among: [wrong, close, exact]), exact)
        XCTAssertNil(DefaultScholarlyMetadataLookupService.bestTitleMatch(for: query, among: [wrong]))
        XCTAssertEqual(DefaultScholarlyMetadataLookupService.titleSimilarity("计算语言学", "计算·语言学"), 1)
    }

    func testImportLookupOrderOfflineFallbackAndSkip() async throws {
        let library = try TestLibrary(directory: temporaryDirectory())
        defer { try? FileManager.default.removeItem(at: library.directory) }
        let url = library.directory.appendingPathComponent("2405.00622v1.pdf")
        try writePDF(to: url, pages: ["DOI: 10.1234/local"])
        let local = RecognitionExtractionStub(metadata: PaperMetadata(title: "Local PDF Title", authors: ["Local Author"], doi: "10.1234/local"))
        let lookup = RecognitionLookupStub(responses: [
            "Local PDF Title": ScholarlyMetadataMatch(metadata: PaperMetadata(title: "Published Paper Title", year: 2025), sourceName: "test")
        ])
        let useCase = library.importer(extraction: local, lookup: lookup)
        let paper = try await useCase.execute(sourceURL: url, metadataOverride: PaperMetadata(title: "未命名论文"))
        let queries = await lookup.queries
        XCTAssertEqual(queries, ["10.1234/local", "arXiv:2405.00622v1", "Local PDF Title"])
        XCTAssertEqual(paper.title, "Published Paper Title")
        XCTAssertEqual(paper.authors, ["Local Author"])
        XCTAssertEqual(paper.year, 2025)

        let offline = RecognitionLookupStub()
        let offlineImporter = library.importer(extraction: local, lookup: offline)
        let offlinePaper = try await offlineImporter.execute(sourceURL: url, metadataOverride: PaperMetadata(title: "Trusted Captured Title"), allowDuplicate: true)
        XCTAssertEqual(offlinePaper.title, "Trusted Captured Title")
        XCTAssertEqual(offlinePaper.doi, "10.1234/local")
        let attempted = await offline.queries
        _ = try await offlineImporter.execute(sourceURL: url, allowDuplicate: true, skipOnlineLookup: true)
        let afterSkip = await offline.queries
        XCTAssertEqual(afterSkip, attempted)
    }

    func testBrowserCaptureAndEnrichmentRepairOnlineAndOffline() async throws {
        let library = try TestLibrary(directory: temporaryDirectory())
        defer { try? FileManager.default.removeItem(at: library.directory) }
        let asset = library.directory.appendingPathComponent("Generic_Download.pdf")
        try writePDF(to: asset, pages: ["Graph", "DOI: 10.1234/local"])
        let captured = try await ImportPaperFromBrowserConnectorUseCase(
            downloadService: RecognitionDownloadStub(url: asset),
            importPaperUseCase: library.importer()
        ).execute(capture: BrowserConnectorCapture(
            pageURL: URL(string: "https://doi.org/10.1234/captured"),
            pdfURL: try XCTUnwrap(URL(string: "https://arxiv.org/pdf/2405.00622v1")),
            metadata: PaperMetadata(title: "arxiv.org/pdf/2405.00622v1")
        ))
        XCTAssertEqual(captured.tags, ["arXiv:2405.00622v1"])
        XCTAssertEqual(captured.doi, "10.1234/captured")
        XCTAssertEqual(captured.title, "Generic Download")

        let online = RecognitionLookupStub(responses: [
            "arXiv:2405.00622v1": ScholarlyMetadataMatch(metadata: PaperMetadata(title: "Canonical Graph Learning"), sourceName: "arXiv")
        ])
        let extracted = RecognitionExtractionStub(metadata: PaperMetadata(title: "Graph", doi: "10.1234/local"))
        let repaired = try await library.enricher(lookup: online, extraction: extracted).execute(paperID: captured.id)
        XCTAssertEqual(repaired.paper.title, "Canonical Graph Learning")
        XCTAssertEqual(repaired.sourceName, "arXiv")

        let offlinePaper = try await library.importer().execute(sourceURL: asset, allowDuplicate: true)
        let offline = try await library.enricher(lookup: RecognitionLookupStub(), extraction: extracted).execute(paperID: offlinePaper.id)
        XCTAssertEqual(offline.sourceName, "本地 PDF 解析")
        XCTAssertEqual(offline.paper.title, "Graph")
        XCTAssertEqual(offline.paper.doi, "10.1234/local")
        let stored = try await library.papers.find(id: offlinePaper.id)
        XCTAssertEqual(stored?.title, "Graph")
    }

    func testMixedFontColonPrefixLayoutAndTwoColumnSplit() {
        typealias Line = PDFKitPaperMetadataExtractionService.LayoutLine
        let bounds = CGRect(x: 0, y: 0, width: 612, height: 792)
        let lines = [
            Line(text: "P", rect: CGRect(x: 110, y: 698, width: 12, height: 17), fontSize: 17, isBold: true),
            Line(text: "aper2", rect: CGRect(x: 122.2, y: 698, width: 42, height: 17), fontSize: 17, isBold: true),
            Line(text: "Agent", rect: CGRect(x: 164.4, y: 698, width: 46, height: 17), fontSize: 17, isBold: true),
            Line(text: ":", rect: CGRect(x: 214, y: 695.5, width: 5, height: 18.5), fontSize: 18.5, isBold: true),
            Line(text: "Reimagining Research Papers As", rect: CGRect(x: 223, y: 695.5, width: 250, height: 18.5), fontSize: 18.5, isBold: true),
            Line(text: "Interactive and Reliable AI Agents", rect: CGRect(x: 130, y: 672, width: 320, height: 18.5), fontSize: 18.5, isBold: true),
            Line(text: "a r X i v : 2 5 0 9 . 0 6 9 1 7 v 1", rect: CGRect(x: 5, y: 295, width: 18, height: 280), fontSize: 12),
            Line(text: "Static research papers remain passive artifacts across scientific disciplines.",
                 rect: CGRect(x: 60, y: 300, width: 210, height: 11), fontSize: 11),
            Line(text: "Right column text should never merge into left column line.",
                 rect: CGRect(x: 320, y: 300, width: 220, height: 11), fontSize: 11)
        ]

        XCTAssertEqual(
            PDFKitPaperMetadataExtractionService.inferTitleFromLayout(lines: lines, pageBounds: bounds),
            "Paper2Agent: Reimagining Research Papers As Interactive and Reliable AI Agents"
        )

        let mergedColumns = PDFKitPaperMetadataExtractionService.mergeBaselineFragments([
            Line(text: "Left column text", rect: CGRect(x: 60, y: 300, width: 210, height: 11), fontSize: 11),
            Line(text: "Right column text", rect: CGRect(x: 320, y: 300, width: 220, height: 11), fontSize: 11)
        ])
        XCTAssertEqual(mergedColumns.count, 2)
    }

    func testOnlineTitlePreservesModelPrefixAndArXivDOIRouting() async throws {
        let baseTitle = "Reimagining research papers as interactive and reliable AI agents"
        let fullTitle = "Paper2Agent: Reimagining Research Papers As Interactive and Reliable AI Agents"
        XCTAssertEqual(
            PaperTitleResolver.resolveTitle(
                authoritative: baseTitle,
                extractedTitle: fullTitle,
                overrideTitle: nil,
                fileStem: "2509.06917"
            ),
            fullTitle
        )
        XCTAssertEqual(
            PaperTitleResolver.resolveTitle(
                authoritative: baseTitle,
                extractedTitle: "Article: Reimagining Research Papers As Interactive and Reliable AI Agents",
                overrideTitle: nil,
                fileStem: "nature"
            ),
            baseTitle
        )

        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [RecognitionURLProtocol.self]
        let session = URLSession(configuration: config)
        defer {
            RecognitionURLProtocol.handler = nil
            session.invalidateAndCancel()
        }
        RecognitionURLProtocol.handler = { request in
            guard let url = request.url,
                  let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil) else {
                throw URLError(.badURL)
            }
            XCTAssertEqual(url.host, "export.arxiv.org")
            let atom = """
            <?xml version="1.0" encoding="UTF-8"?>
            <feed xmlns="http://www.w3.org/2005/Atom">
              <entry>
                <title>Paper2Agent: Reimagining Research Papers As Interactive and Reliable AI Agents</title>
                <published>2025-09-09T00:00:00Z</published>
              </entry>
            </feed>
            """
            return (response, Data(atom.utf8))
        }
        let lookupService = DefaultScholarlyMetadataLookupService(urlSession: session)
        let arXivDOIMatch = try await lookupService.lookup(identifierOrTitle: "10.48550/arXiv.2509.06917")
        XCTAssertEqual(arXivDOIMatch?.sourceName, "arXiv")
        XCTAssertEqual(arXivDOIMatch?.metadata.title, fullTitle)

        let library = try TestLibrary(directory: temporaryDirectory())
        defer { try? FileManager.default.removeItem(at: library.directory) }
        let pdfURL = library.directory.appendingPathComponent("paper2agent.pdf")
        try writePDF(to: pdfURL, pages: [fullTitle])

        let local = RecognitionExtractionStub(metadata: PaperMetadata(title: fullTitle, doi: "10.1038/s41586-026-11044-y"))
        let lookup = RecognitionLookupStub(responses: [
            "10.1038/s41586-026-11044-y": ScholarlyMetadataMatch(
                metadata: PaperMetadata(title: baseTitle, year: 2026, venue: "Nature", doi: "10.1038/s41586-026-11044-y"),
                sourceName: "OpenAlex"
            )
        ])
        let imported = try await library.importer(extraction: local, lookup: lookup).execute(sourceURL: pdfURL)
        XCTAssertEqual(imported.title, fullTitle)

        var truncatedPaper = imported
        truncatedPaper.title = baseTitle
        try await library.papers.update(truncatedPaper)
        let repaired = try await library.enricher(lookup: lookup, extraction: local).execute(paperID: imported.id)
        XCTAssertEqual(repaired.paper.title, fullTitle)
    }

    @MainActor
    func testFolderImportDeduplicationAndHierarchyVisibility() async throws {
        let library = try TestLibrary(directory: temporaryDirectory())
        defer { try? FileManager.default.removeItem(at: library.directory) }

        let pdfURL = library.directory.appendingPathComponent("sample.pdf")
        try writePDF(to: pdfURL, pages: ["Sample Research Paper"])

        let createFolder = CreateFolderUseCase(folderRepository: library.folders)
        let root = try await createFolder.execute(name: "Root", parentFolderID: nil)
        let child = try await createFolder.execute(name: "Child", parentFolderID: root.id)
        let grandchild = try await createFolder.execute(name: "Grandchild", parentFolderID: child.id)
        let otherRoot = try await createFolder.execute(name: "Other", parentFolderID: nil)

        let importer = library.importer()
        let imported = try await importer.execute(sourceURL: pdfURL, skipOnlineLookup: true, targetFolderID: grandchild.id)

        let listInFolder = ListPapersInFolderUseCase(
            paperRepository: library.papers,
            attachmentRepository: library.attachments,
            folderRepository: library.folders
        )
        let allFolderIDs = try await listInFolder.execute(folderID: nil).map(\.id)
        let grandchildIDs = try await listInFolder.execute(folderID: grandchild.id).map(\.id)
        let childIDs = try await listInFolder.execute(folderID: child.id).map(\.id)
        let rootIDs = try await listInFolder.execute(folderID: root.id).map(\.id)
        let otherRootItems = try await listInFolder.execute(folderID: otherRoot.id)
        XCTAssertEqual(allFolderIDs, [imported.id])
        XCTAssertEqual(grandchildIDs, [imported.id])
        XCTAssertEqual(childIDs, [imported.id])
        XCTAssertEqual(rootIDs, [imported.id])
        XCTAssertTrue(otherRootItems.isEmpty)

        // 相同 PDF 拖入另一个独立文件夹：复用唯一物理文件，不复制副本
        let reused = try await importer.execute(sourceURL: pdfURL, skipOnlineLookup: true, targetFolderID: otherRoot.id)
        XCTAssertEqual(reused.id, imported.id)
        let paperCountAfterReuse = try await library.papers.list().count
        let otherRootIDsAfterReuse = try await listInFolder.execute(folderID: otherRoot.id).map(\.id)
        XCTAssertEqual(paperCountAfterReuse, 1)
        XCTAssertEqual(otherRootIDsAfterReuse, [imported.id])

        let storedPDFs = FileManager.default.enumerator(at: library.directory.appendingPathComponent("Library/papers"), includingPropertiesForKeys: nil)?
            .allObjects.compactMap { $0 as? URL }.filter { $0.pathExtension.lowercased() == "pdf" } ?? []
        XCTAssertEqual(storedPDFs.count, 1)

        // 同子树重复导入仍阻止
        do {
            _ = try await importer.execute(sourceURL: pdfURL, skipOnlineLookup: true, targetFolderID: root.id)
            XCTFail("Expected duplicate rejection within same subtree")
        } catch AppError.validation {}

        let treeVM = FolderTreeViewModel(
            listFoldersUseCase: ListFoldersUseCase(folderRepository: library.folders),
            createFolderUseCase: createFolder,
            renameFolderUseCase: RenameFolderUseCase(folderRepository: library.folders),
            deleteFolderUseCase: DeleteFolderUseCase(folderRepository: library.folders),
            movePaperToFolderUseCase: MovePaperToFolderUseCase(folderRepository: library.folders),
            removePaperFromFolderUseCase: RemovePaperFromFolderUseCase(folderRepository: library.folders)
        )
        await treeVM.load()

        // 从父级拖入子级，父级仍保留可见
        treeVM.selectedFolderID = root.id
        await treeVM.movePaper(paperID: imported.id, toFolderID: child.id)
        let rootIDsAfterChildMove = try await listInFolder.execute(folderID: root.id).map(\.id)
        let childIDsAfterChildMove = try await listInFolder.execute(folderID: child.id).map(\.id)
        XCTAssertEqual(rootIDsAfterChildMove, [imported.id])
        XCTAssertEqual(childIDsAfterChildMove, [imported.id])

        // 跨分支移出到 otherRoot
        treeVM.selectedFolderID = root.id
        await treeVM.movePaper(paperID: imported.id, toFolderID: otherRoot.id)
        let rootAfterMoveOut = try await listInFolder.execute(folderID: root.id)
        let childAfterMoveOut = try await listInFolder.execute(folderID: child.id)
        let grandchildAfterMoveOut = try await listInFolder.execute(folderID: grandchild.id)
        let otherRootIDsAfterMoveOut = try await listInFolder.execute(folderID: otherRoot.id).map(\.id)
        XCTAssertTrue(rootAfterMoveOut.isEmpty)
        XCTAssertTrue(childAfterMoveOut.isEmpty)
        XCTAssertTrue(grandchildAfterMoveOut.isEmpty)
        XCTAssertEqual(otherRootIDsAfterMoveOut, [imported.id])

        // Option 拖拽保留来源（多文件夹共享同一份文件）
        treeVM.selectedFolderID = otherRoot.id
        await treeVM.movePaper(paperID: imported.id, toFolderID: root.id, keepInSource: true)
        let finalOtherRootIDs = try await listInFolder.execute(folderID: otherRoot.id).map(\.id)
        let finalRootIDs = try await listInFolder.execute(folderID: root.id).map(\.id)
        let finalPaperCount = try await library.papers.list().count
        XCTAssertEqual(finalOtherRootIDs, [imported.id])
        XCTAssertEqual(finalRootIDs, [imported.id])
        XCTAssertEqual(finalPaperCount, 1)
    }

    private func temporaryDirectory() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func writePDF(to url: URL, pages: [String], xmp: String? = nil) throws {
        var bounds = CGRect(x: 0, y: 0, width: 612, height: 792)
        let context = try XCTUnwrap(CGContext(url as CFURL, mediaBox: &bounds, nil))
        if let xmp { context.addDocumentMetadata(Data(xmp.utf8) as CFData) }
        for text in pages {
            context.beginPDFPage(nil)
            draw(text, in: context, at: CGPoint(x: 72, y: 700), fontSize: 12)
            context.endPDFPage()
        }
        context.closePDF()
    }

    private func draw(_ text: String, in context: CGContext, at position: CGPoint, fontSize: CGFloat) {
        let font = CTFontCreateWithName("Helvetica" as CFString, fontSize, nil)
        let attributes = [kCTFontAttributeName as NSAttributedString.Key: font]
        context.textPosition = position
        CTLineDraw(CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: attributes)), context)
    }
}

private struct TestLibrary {
    let directory: URL
    let papers: SQLitePaperRepository
    let attachments: SQLiteAttachmentRepository
    let folders: SQLiteFolderRepository
    let storage: LocalFileStorageService

    init(directory: URL) throws {
        self.directory = directory
        let database = try SQLiteDatabase(url: directory.appendingPathComponent("library.sqlite"))
        papers = SQLitePaperRepository(database: database)
        attachments = SQLiteAttachmentRepository(database: database)
        folders = SQLiteFolderRepository(database: database)
        storage = LocalFileStorageService(baseURL: directory)
    }

    func importer(extraction: PaperMetadataExtractionService? = nil, lookup: ScholarlyMetadataLookupService? = nil) -> ImportPaperUseCase {
        ImportPaperUseCase(paperRepository: papers, attachmentRepository: attachments, fileStorageService: storage,
                           metadataExtractionService: extraction, scholarlyMetadataLookupService: lookup,
                           folderRepository: folders)
    }

    func enricher(lookup: ScholarlyMetadataLookupService, extraction: PaperMetadataExtractionService) -> EnrichPaperMetadataUseCase {
        EnrichPaperMetadataUseCase(paperRepository: papers, lookupService: lookup, attachmentRepository: attachments,
                                   fileStorageService: storage, metadataExtractionService: extraction)
    }
}

private actor RecognitionLookupStub: ScholarlyMetadataLookupService {
    private let responses: [String: ScholarlyMetadataMatch]
    private(set) var queries: [String] = []

    init(responses: [String: ScholarlyMetadataMatch] = [:]) {
        self.responses = responses
    }

    func lookup(identifierOrTitle: String) async throws -> ScholarlyMetadataMatch? {
        queries.append(identifierOrTitle)
        guard let match = responses[identifierOrTitle] else { throw URLError(.notConnectedToInternet) }
        return match
    }
}

private struct RecognitionExtractionStub: PaperMetadataExtractionService {
    let metadata: PaperMetadata

    func metadata(from url: URL) async throws -> PaperMetadata { metadata }
}

private struct RecognitionDownloadStub: PaperAssetDownloadService {
    let url: URL

    func downloadPDF(from url: URL, suggestedFileName: String?) async throws -> DownloadedPaperAsset {
        DownloadedPaperAsset(localURL: self.url, originalFileName: self.url.lastPathComponent)
    }

    func removeTemporaryAsset(_ asset: DownloadedPaperAsset) {}
}

private final class RecognitionURLProtocol: URLProtocol {
    nonisolated(unsafe) static var handler: ((URLRequest) throws -> (HTTPURLResponse, Data))?

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let handler = Self.handler else {
            client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
            return
        }
        do {
            let (response, data) = try handler(request)
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        } catch {
            client?.urlProtocol(self, didFailWithError: error)
        }
    }

    override func stopLoading() {}
}
#endif
