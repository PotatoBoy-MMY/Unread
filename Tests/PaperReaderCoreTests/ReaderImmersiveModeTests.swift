//
//  ReaderImmersiveModeTests.swift
//  PaperReaderCoreTests
//
//  作用：测试阅读器沉浸模式的 Esc 退出策略、菜单命令拦截策略、右键退出菜单注入与执行以及 ReaderViewModel 的沉浸态状态流转与划词协同行为。
//  运行：在安装完整 Xcode 后通过 `swift test --filter ReaderImmersiveModeTests` 运行。
//  输入：构造的键码/修饰键/窗口条件矩阵、AppMenuCommand 列表、NSMenu/PaperReaderPDFJSWebView 实例与临时目录 SQLite 驱动的 ReaderViewModel。
//  输出：验证仅合法 Esc 按键可退出沉浸模式、沉浸模式下拦截所有切换面板菜单命令、右键菜单仅在沉浸模式下顶部注入可用退出项、进入与退出不破坏面板偏好并保留划词交互。
//  注意事项：缺失 XCTest 的环境下经 `#if canImport(XCTest)` 条件编译跳过，策略校验亦同步由 PaperReaderSmokeTests 覆盖。
//

import AppKit
import Foundation
import WebKit
@testable import PaperReaderCore

#if canImport(XCTest)
import XCTest

@MainActor
final class ReaderImmersiveModeTests: XCTestCase {
    func testShouldExitOnKeyDownCoversAllGuardConditions() {
        XCTAssertTrue(
            ReaderImmersiveModePolicy.shouldExitOnKeyDown(
                isImmersiveMode: true,
                keyCode: ReaderImmersiveModePolicy.escapeKeyCode,
                hasBlockingModifiers: false,
                isRepeat: false,
                matchesHostWindow: true,
                hasAttachedSheet: false,
                hasMarkedText: false
            )
        )

        XCTAssertFalse(
            ReaderImmersiveModePolicy.shouldExitOnKeyDown(
                isImmersiveMode: false,
                keyCode: ReaderImmersiveModePolicy.escapeKeyCode,
                hasBlockingModifiers: false,
                isRepeat: false,
                matchesHostWindow: true,
                hasAttachedSheet: false,
                hasMarkedText: false
            )
        )

        XCTAssertFalse(
            ReaderImmersiveModePolicy.shouldExitOnKeyDown(
                isImmersiveMode: true,
                keyCode: 36,
                hasBlockingModifiers: false,
                isRepeat: false,
                matchesHostWindow: true,
                hasAttachedSheet: false,
                hasMarkedText: false
            )
        )

        XCTAssertFalse(
            ReaderImmersiveModePolicy.shouldExitOnKeyDown(
                isImmersiveMode: true,
                keyCode: ReaderImmersiveModePolicy.escapeKeyCode,
                hasBlockingModifiers: true,
                isRepeat: false,
                matchesHostWindow: true,
                hasAttachedSheet: false,
                hasMarkedText: false
            )
        )

        XCTAssertFalse(
            ReaderImmersiveModePolicy.shouldExitOnKeyDown(
                isImmersiveMode: true,
                keyCode: ReaderImmersiveModePolicy.escapeKeyCode,
                hasBlockingModifiers: false,
                isRepeat: true,
                matchesHostWindow: true,
                hasAttachedSheet: false,
                hasMarkedText: false
            )
        )

        XCTAssertFalse(
            ReaderImmersiveModePolicy.shouldExitOnKeyDown(
                isImmersiveMode: true,
                keyCode: ReaderImmersiveModePolicy.escapeKeyCode,
                hasBlockingModifiers: false,
                isRepeat: false,
                matchesHostWindow: false,
                hasAttachedSheet: false,
                hasMarkedText: false
            )
        )

        XCTAssertFalse(
            ReaderImmersiveModePolicy.shouldExitOnKeyDown(
                isImmersiveMode: true,
                keyCode: ReaderImmersiveModePolicy.escapeKeyCode,
                hasBlockingModifiers: false,
                isRepeat: false,
                matchesHostWindow: true,
                hasAttachedSheet: true,
                hasMarkedText: false
            )
        )

        XCTAssertFalse(
            ReaderImmersiveModePolicy.shouldExitOnKeyDown(
                isImmersiveMode: true,
                keyCode: ReaderImmersiveModePolicy.escapeKeyCode,
                hasBlockingModifiers: false,
                isRepeat: false,
                matchesHostWindow: true,
                hasAttachedSheet: false,
                hasMarkedText: true
            )
        )
    }

    func testShouldAllowMenuCommandBlocksAllCommandsOnlyInImmersiveMode() {
        let allCommands: [AppMenuCommand] = [
            .importPDF,
            .newProject,
            .showLibrary,
            .showProjects,
            .showSettings,
            .toggleChatPanel,
            .findInPDF,
            .checkForUpdates
        ]

        for command in allCommands {
            XCTAssertTrue(
                ReaderImmersiveModePolicy.shouldAllowMenuCommand(command, isImmersiveMode: false),
                "Expected \(command.rawValue) to be allowed outside immersive mode"
            )
            XCTAssertFalse(
                ReaderImmersiveModePolicy.shouldAllowMenuCommand(command, isImmersiveMode: true),
                "Expected \(command.rawValue) to be blocked inside immersive mode"
            )
        }
    }

    func testReaderViewModelImmersiveModeLifecycleAndSelectionActions() async throws {
        let fixture = try await makeReaderViewModelFixture()
        defer { try? FileManager.default.removeItem(at: fixture.baseURL) }

        let viewModel = fixture.viewModel
        await viewModel.load()

        viewModel.isChatVisible = true
        viewModel.isLeftDrawerVisible = true
        viewModel.isSplitScreenVisible = true
        viewModel.openFindBar()
        viewModel.isRegionCropMode = true
        viewModel.isShowingReferencePreview = true
        viewModel.selectClickedAnnotation(
            id: fixture.existingAnnotationID,
            anchorRect: CGRect(x: 10, y: 10, width: 100, height: 20)
        )

        viewModel.enterImmersiveMode()

        XCTAssertTrue(viewModel.isImmersiveMode)
        XCTAssertFalse(viewModel.searchState.isVisible)
        XCTAssertFalse(viewModel.isRegionCropMode)
        XCTAssertFalse(viewModel.isShowingReferencePreview)
        XCTAssertNil(viewModel.activeAnnotationPopoverID)
        XCTAssertEqual(viewModel.noteActionNoticeMessage, ReaderViewModel.immersiveModeEntryHint)

        // 进入沉浸模式不改写用户进入前的面板显隐偏好
        XCTAssertTrue(viewModel.isChatVisible)
        XCTAssertTrue(viewModel.isLeftDrawerVisible)
        XCTAssertTrue(viewModel.isSplitScreenVisible)

        // 沉浸模式下划词「加入上下文」会记录上下文、清空选区并给出非阻塞提示，同时保持沉浸模式
        let selection = PDFSelectionContext(
            paperID: fixture.paperID,
            attachmentID: fixture.attachmentID,
            selectedText: "Attention is all you need.",
            pageRange: 0...0,
            selectionRects: [NormalizedPDFRect(x: 0.1, y: 0.7, width: 0.4, height: 0.03)],
            rendererKind: .pdfKit
        )
        viewModel.selectedContext = selection
        viewModel.selectionAnchorRect = CGRect(x: 40, y: 120, width: 140, height: 20)
        viewModel.askAboutSelection()

        XCTAssertTrue(viewModel.isImmersiveMode)
        XCTAssertEqual(viewModel.pendingContextRefs.count, 1)
        XCTAssertEqual(viewModel.pendingContextRefs.first?.quote, "Attention is all you need.")
        XCTAssertNil(viewModel.selectedContext)
        XCTAssertEqual(viewModel.noteActionNoticeMessage, "已加入对话上下文，按 Esc 退出沉浸模式查看")

        // 沉浸模式下带批注高亮不弹出左侧栏
        viewModel.isLeftDrawerVisible = false
        viewModel.selectedContext = selection
        await viewModel.createHighlightAnnotation(color: .yellow, comment: "关键结论")
        XCTAssertFalse(viewModel.isLeftDrawerVisible)
        XCTAssertEqual(viewModel.noteActionNoticeMessage, "已保存批注")

        // 再次进入（幂等）不覆盖已有非沉浸提示，退出后保留该提示
        viewModel.enterImmersiveMode()
        XCTAssertEqual(viewModel.noteActionNoticeMessage, "已保存批注")
        viewModel.exitImmersiveMode()
        XCTAssertFalse(viewModel.isImmersiveMode)
        XCTAssertEqual(viewModel.noteActionNoticeMessage, "已保存批注")

        // 重新进入沉浸模式并退出后，进入提示应被清空
        viewModel.enterImmersiveMode()
        XCTAssertEqual(viewModel.noteActionNoticeMessage, ReaderViewModel.immersiveModeEntryHint)
        viewModel.exitImmersiveMode()
        XCTAssertFalse(viewModel.isImmersiveMode)
        XCTAssertNil(viewModel.noteActionNoticeMessage)
        XCTAssertTrue(viewModel.isChatVisible)
        XCTAssertTrue(viewModel.isSplitScreenVisible)
    }

    func testImmersiveContextMenuControllerInjectsAndExecutesExitItemOnlyInImmersiveMode() throws {
        if NSApp == nil {
            let app = NSApplication.shared
            app.setActivationPolicy(.prohibited)
        }
        var exitCallCount = 0
        let controller = ReaderImmersiveContextMenuController(isImmersiveMode: false) {
            exitCallCount += 1
        }

        // 非沉浸模式下：nil 菜单保持 nil，已有菜单不增删项，且 action 与校验均被阻止
        XCTAssertNil(controller.menuByApplyingExitItemIfNeeded(to: nil))
        let nonImmersiveMenu = NSMenu()
        let copyItem = NSMenuItem(title: "拷贝", action: nil, keyEquivalent: "")
        nonImmersiveMenu.addItem(copyItem)
        let returnedNonImmersive = controller.menuByApplyingExitItemIfNeeded(to: nonImmersiveMenu)
        XCTAssertTrue(returnedNonImmersive === nonImmersiveMenu)
        XCTAssertEqual(nonImmersiveMenu.items.count, 1)
        XCTAssertEqual(nonImmersiveMenu.items.first?.title, "拷贝")

        let syntheticExitItem = NSMenuItem(
            title: ReaderImmersiveContextMenuController.exitMenuItemTitle,
            action: #selector(ReaderImmersiveContextMenuController.handleExitImmersiveMode(_:)),
            keyEquivalent: ""
        )
        XCTAssertFalse(controller.validateMenuItem(syntheticExitItem))
        controller.handleExitImmersiveMode(syntheticExitItem)
        XCTAssertEqual(exitCallCount, 0)

        // 沉浸模式下：空基础菜单新建菜单并只插入「退出沉浸模式」，不附加多余分隔线
        controller.isImmersiveMode = true
        let emptyResult = try XCTUnwrap(controller.menuByApplyingExitItemIfNeeded(to: nil))
        XCTAssertEqual(emptyResult.items.count, 1)
        let soloItem = try XCTUnwrap(emptyResult.items.first)
        XCTAssertEqual(soloItem.identifier, ReaderImmersiveContextMenuController.exitMenuItemIdentifier)
        XCTAssertEqual(soloItem.title, ReaderImmersiveContextMenuController.exitMenuItemTitle)
        XCTAssertEqual(soloItem.keyEquivalent, "")
        XCTAssertTrue(soloItem.isEnabled)
        XCTAssertTrue(soloItem.target === controller)
        XCTAssertTrue(controller.validateMenuItem(soloItem))

        // 沉浸模式下：已有菜单则在索引 0 插入退出项、索引 1 插入分隔线，且重复调用幂等
        let richMenu = NSMenu()
        richMenu.addItem(NSMenuItem(title: "拷贝", action: nil, keyEquivalent: ""))
        controller.applyExitItemIfNeeded(to: richMenu)
        controller.applyExitItemIfNeeded(to: richMenu)
        XCTAssertEqual(richMenu.items.count, 3)
        XCTAssertEqual(richMenu.items[0].identifier, ReaderImmersiveContextMenuController.exitMenuItemIdentifier)
        XCTAssertTrue(richMenu.items[1].isSeparatorItem)
        XCTAssertEqual(richMenu.items[2].title, "拷贝")

        // 触发退出菜单项 action，回调应递增
        richMenu.performActionForItem(at: 0)
        XCTAssertEqual(exitCallCount, 1)
    }

    func testPaperReaderPDFJSWebViewWillOpenMenuInjectsExitItemInImmersiveMode() throws {
        if NSApp == nil {
            let app = NSApplication.shared
            app.setActivationPolicy(.prohibited)
        }
        var exitCallCount = 0
        let webView = PaperReaderPDFJSWebView(frame: .zero, configuration: WKWebViewConfiguration())
        webView.onExitImmersiveMode = {
            exitCallCount += 1
        }
        let event = try XCTUnwrap(NSEvent.mouseEvent(
            with: .rightMouseDown,
            location: .zero,
            modifierFlags: [],
            timestamp: 0,
            windowNumber: 0,
            context: nil,
            eventNumber: 0,
            clickCount: 1,
            pressure: 1
        ))

        webView.isImmersiveMode = false
        let nonImmersiveMenu = NSMenu()
        nonImmersiveMenu.addItem(NSMenuItem(title: "拷贝", action: nil, keyEquivalent: ""))
        webView.willOpenMenu(nonImmersiveMenu, with: event)
        XCTAssertEqual(nonImmersiveMenu.items.count, 1)
        XCTAssertFalse(
            nonImmersiveMenu.items.contains {
                $0.identifier == ReaderImmersiveContextMenuController.exitMenuItemIdentifier
            }
        )

        webView.isImmersiveMode = true
        let immersiveMenu = NSMenu()
        immersiveMenu.addItem(NSMenuItem(title: "拷贝", action: nil, keyEquivalent: ""))
        webView.willOpenMenu(immersiveMenu, with: event)
        XCTAssertEqual(immersiveMenu.items.count, 3)
        XCTAssertEqual(immersiveMenu.items[0].identifier, ReaderImmersiveContextMenuController.exitMenuItemIdentifier)
        XCTAssertTrue(immersiveMenu.items[1].isSeparatorItem)
        XCTAssertEqual(immersiveMenu.items[2].title, "拷贝")

        immersiveMenu.performActionForItem(at: 0)
        XCTAssertEqual(exitCallCount, 1)
    }

    private struct ReaderViewModelFixture {
        let baseURL: URL
        let paperID: String
        let attachmentID: String
        let existingAnnotationID: String
        let viewModel: ReaderViewModel
    }

    private func makeReaderViewModelFixture() async throws -> ReaderViewModelFixture {
        let baseURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("ReaderImmersiveModeTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: baseURL, withIntermediateDirectories: true)

        let database = try SQLiteDatabase(url: baseURL.appendingPathComponent("paperreader.sqlite"))
        let storage = LocalFileStorageService(baseURL: baseURL)
        let paperRepository = SQLitePaperRepository(database: database)
        let attachmentRepository = SQLiteAttachmentRepository(database: database)
        let readerStateRepository = SQLiteReaderStateRepository(database: database)
        let chatRepository = SQLiteChatRepository(database: database)
        let projectRepository = SQLiteProjectRepository(database: database)
        let modelProfileRepository = SQLiteModelProfileRepository(database: database)
        let translationSettingsRepository = SQLiteTranslationSettingsRepository(database: database)
        let paperTextIndexRepository = SQLitePaperTextIndexRepository(database: database)
        let paperNoteRepository = SQLitePaperNoteRepository(database: database)
        let paperNoteStorage = LocalPaperNoteStorage(fileStorageService: storage)
        let skillRepository = SQLiteSkillRepository(database: database)
        let paperAnnotationRepository = SQLitePaperAnnotationRepository(database: database)
        let keychain = ImmersiveTestKeychainService()

        let paperID = "immersive-paper-\(UUID().uuidString)"
        let attachmentID = "immersive-att-\(UUID().uuidString)"
        let sourcePDFURL = baseURL.appendingPathComponent("sample.pdf")
        try Data("%PDF-1.7\n".utf8).write(to: sourcePDFURL)
        let stored = try storage.importAttachment(
            sourceURL: sourcePDFURL,
            paperID: paperID,
            attachmentID: attachmentID,
            role: .paper
        )
        let now = Date()
        try await paperRepository.insert(Paper(
            id: paperID,
            title: "Immersive Reading Paper",
            authors: [],
            year: nil,
            venue: nil,
            doi: nil,
            abstract: nil,
            tags: [],
            mainAttachmentID: attachmentID,
            createdAt: now,
            updatedAt: now
        ))
        try await attachmentRepository.insert(Attachment(
            id: attachmentID,
            paperID: paperID,
            fileName: "sample.pdf",
            fileType: .pdf,
            role: .paper,
            relativePath: stored.relativePath,
            fileSize: stored.fileSize,
            checksum: nil,
            createdAt: now
        ))
        let existingAnnotationID = "existing-ann-\(UUID().uuidString)"
        try await paperAnnotationRepository.insert(PaperAnnotation(
            id: existingAnnotationID,
            paperID: paperID,
            attachmentID: attachmentID,
            kind: .highlight,
            color: .yellow,
            pageIndex: 0,
            rects: [NormalizedPDFRect(x: 0.1, y: 0.5, width: 0.2, height: 0.02)],
            quote: "Existing quote"
        ))

        let textExtractor = PDFKitTextExtractionService()
        let ensureIndex = EnsurePaperTextIndexUseCase(
            attachmentRepository: attachmentRepository,
            fileStorageService: storage,
            textExtractionService: textExtractor,
            indexRepository: paperTextIndexRepository
        )
        let warmPaper = WarmPaperTextIndexUseCase(
            paperRepository: paperRepository,
            ensureIndexUseCase: ensureIndex
        )
        let listProjectIndexStatus = ListProjectSourceIndexStatusUseCase(
            projectRepository: projectRepository,
            attachmentRepository: attachmentRepository,
            fileStorageService: storage,
            indexRepository: paperTextIndexRepository
        )
        let warmProject = WarmProjectTextIndexesUseCase(
            projectRepository: projectRepository,
            listStatusUseCase: listProjectIndexStatus,
            warmIndexUseCase: warmPaper
        )
        let contextBuilder = ImmersiveTestContextBuilder()
        let llmGateway = ImmersiveTestLLMGateway()
        let importSupplementary = ImportSupplementaryAttachmentUseCase(
            paperRepository: paperRepository,
            attachmentRepository: attachmentRepository,
            fileStorageService: storage,
            warmIndexUseCase: warmPaper
        )

        let viewModel = ReaderViewModel(
            paperID: paperID,
            attachmentID: attachmentID,
            projectID: nil,
            loadPaperForReadingUseCase: LoadPaperForReadingUseCase(
                paperRepository: paperRepository,
                attachmentRepository: attachmentRepository,
                readerStateRepository: readerStateRepository,
                fileStorageService: storage
            ),
            saveReaderStateUseCase: SaveReaderStateUseCase(readerStateRepository: readerStateRepository),
            loadChatUseCase: LoadChatUseCase(chatRepository: chatRepository),
            createChatSessionUseCase: CreateChatSessionUseCase(chatRepository: chatRepository),
            saveChatSessionConfigurationUseCase: SaveChatSessionConfigurationUseCase(chatRepository: chatRepository),
            sendChatMessageUseCase: SendChatMessageUseCase(
                chatRepository: chatRepository,
                contextBuilder: contextBuilder,
                llmGateway: llmGateway
            ),
            listChatSessionsUseCase: ListChatSessionsUseCase(chatRepository: chatRepository),
            switchChatSessionUseCase: SwitchChatSessionUseCase(chatRepository: chatRepository),
            loadModelProfilesUseCase: LoadModelProfilesUseCase(
                repository: modelProfileRepository,
                keychainService: keychain
            ),
            resolveReaderProjectContextUseCase: ResolveReaderProjectContextUseCase(projectRepository: projectRepository),
            translateSelectionUseCase: TranslateSelectionUseCase(translationProvider: ImmersiveTestTranslationProvider()),
            translatePaperFullTextUseCase: TranslatePaperFullTextUseCase(
                paperRepository: paperRepository,
                attachmentRepository: attachmentRepository,
                fileStorageService: storage,
                layoutExtractionService: ImmersiveTestLayoutExtractionService(),
                translationEngine: ImmersiveTestDocumentTranslationEngine(),
                composer: ImmersiveTestTranslatedPDFComposer(),
                importSupplementaryAttachmentUseCase: importSupplementary,
                workspace: SystemTranslationWorkspace(),
                translationSettingsRepository: translationSettingsRepository
            ),
            loadTranslationSettingsUseCase: LoadTranslationSettingsUseCase(
                repository: translationSettingsRepository,
                keychainService: keychain
            ),
            warmPaperTextIndexUseCase: warmPaper,
            warmProjectTextIndexesUseCase: warmProject,
            listPaperNotesUseCase: ListPaperNotesUseCase(paperNoteRepository: paperNoteRepository),
            createPaperNoteUseCase: CreatePaperNoteUseCase(
                paperNoteRepository: paperNoteRepository,
                paperNoteStorage: paperNoteStorage,
                paperRepository: paperRepository
            ),
            updatePaperNoteUseCase: UpdatePaperNoteUseCase(
                paperNoteRepository: paperNoteRepository,
                paperNoteStorage: paperNoteStorage
            ),
            deletePaperNoteUseCase: DeletePaperNoteUseCase(
                paperNoteRepository: paperNoteRepository,
                paperNoteStorage: paperNoteStorage
            ),
            loadPaperNoteContentUseCase: LoadPaperNoteContentUseCase(
                paperNoteRepository: paperNoteRepository,
                paperNoteStorage: paperNoteStorage
            ),
            generatePaperNoteWithSkillUseCase: GeneratePaperNoteWithSkillUseCase(
                paperRepository: paperRepository,
                paperNoteRepository: paperNoteRepository,
                paperNoteStorage: paperNoteStorage,
                skillRepository: skillRepository,
                contextBuilder: contextBuilder,
                llmGateway: llmGateway
            ),
            listSkillsUseCase: ListSkillsUseCase(repository: skillRepository),
            listPaperAnnotationsUseCase: ListPaperAnnotationsUseCase(repository: paperAnnotationRepository),
            createPaperAnnotationUseCase: CreatePaperAnnotationUseCase(repository: paperAnnotationRepository),
            updatePaperAnnotationUseCase: UpdatePaperAnnotationUseCase(repository: paperAnnotationRepository),
            deletePaperAnnotationUseCase: DeletePaperAnnotationUseCase(repository: paperAnnotationRepository)
        )

        return ReaderViewModelFixture(
            baseURL: baseURL,
            paperID: paperID,
            attachmentID: attachmentID,
            existingAnnotationID: existingAnnotationID,
            viewModel: viewModel
        )
    }
}

private final class ImmersiveTestKeychainService: KeychainService, @unchecked Sendable {
    func saveSecret(_ secret: String, service: String, account: String) throws {}
    func readSecret(service: String, account: String) throws -> String? { nil }
    func deleteSecret(service: String, account: String) throws {}
}

private struct ImmersiveTestContextBuilder: ContextBuilder {
    func buildContext(request: ContextBuildRequest) async throws -> LLMContext {
        LLMContext(messages: [], contextRefs: [])
    }
}

private struct ImmersiveTestLLMGateway: LLMGateway {
    func complete(request: LLMGatewayRequest) async throws -> LLMResponse {
        LLMResponse(content: "")
    }

    func stream(request: LLMGatewayRequest) async throws -> LLMStream {
        AsyncThrowingStream { continuation in
            continuation.finish()
        }
    }
}

private struct ImmersiveTestTranslationProvider: TranslationProvider {
    func translate(request: TranslationRequest) async throws -> TranslationResult {
        TranslationResult(
            sourceText: request.text,
            sourceLanguage: "en",
            targetLanguage: request.targetLanguage,
            translatedText: "翻译结果"
        )
    }
}

private struct ImmersiveTestLayoutExtractionService: PDFLayoutExtractionService {
    func extractPageLayouts(from url: URL) async throws -> [PDFTranslationPageLayout] { [] }
}

private struct ImmersiveTestDocumentTranslationEngine: DocumentTranslationEngine {
    func translate(texts: [String], targetLanguage: String) async throws -> [String?] {
        texts.map { $0 }
    }
}

private struct ImmersiveTestTranslatedPDFComposer: TranslatedPDFComposer {
    func compose(sourceURL: URL, pages: [PDFTranslationPageLayout]) async throws -> URL { sourceURL }
    func removeComposedDocument(at url: URL) {}
}
#endif
