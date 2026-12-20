import AppKit
import PDFKit
import SwiftUI
@testable import PaperReaderCore

#if canImport(Testing)
import Testing

/// 通过真实 PDFView 验证回跳，避免只核对导航模型而遗漏阅读器落后一页的情况。
@MainActor
struct ProjectReaderWorkflowTests {
    private final class Probe: ObservableObject {
        @Published var navigation = ProjectWorkspaceNavigation()
    }

    private struct Desk: View {
        @ObservedObject var probe: Probe
        let container: AppContainer
        let model: ProjectDetailViewModel
        @StateObject private var notes = BlockEditorController()
        var body: some View {
            HStack(spacing: 0) {
                ProjectReadingDesk(navigation: $probe.navigation, container: container, viewModel: model, tokens: .light)
                ProjectChatPanel(viewModel: model, navigation: $probe.navigation, noteEditor: notes, onUnresolvedPage: { _ in })
                    .frame(width: 340)
            }
        }
    }

    private actor DeferredGateway: LLMGateway {
        private var continuation: LLMStream.Continuation?

        func complete(request: LLMGatewayRequest) async throws -> LLMResponse {
            throw AppError.validation("测试只允许流式响应")
        }

        func stream(request: LLMGatewayRequest) async throws -> LLMStream {
            let (events, continuation) = LLMStream.makeStream()
            self.continuation = continuation
            continuation.yield(.textDelta("分析中"))
            return events
        }

        func finish() {
            continuation?.yield(.textDelta("，核对完成。"))
            continuation?.yield(.completed(LLMResponse(content: "分析中，核对完成。", finishReason: "stop")))
            continuation?.finish()
            continuation = nil
        }
    }

    private struct StubContext: ContextBuilder {
        func buildContext(request: ContextBuildRequest) async throws -> LLMContext {
            LLMContext(messages: [.init(role: .user, content: request.userMessage.content)], contextRefs: request.contextRefs)
        }
    }

    private func pdf() throws -> Data {
        let data = NSMutableData()
        let consumer = try #require(CGDataConsumer(data: data as CFMutableData))
        var box = CGRect(x: 0, y: 0, width: 448, height: 784)
        let drawing = try #require(CGContext(consumer: consumer, mediaBox: &box, nil))
        for page in 0..<6 {
            drawing.beginPDFPage(nil)
            drawing.fill(CGRect(x: 32, y: 620, width: 40 + 10 * page, height: 1))
            drawing.endPDFPage()
        }
        drawing.closePDF()
        return data as Data
    }

    private func findPDF(in view: NSView, attachmentID: String) -> PDFView? {
        if let pdf = view as? PDFView,
           pdf.document?.documentURL?.lastPathComponent == "\(attachmentID).pdf" { return pdf }
        for child in view.subviews {
            if let match = findPDF(in: child, attachmentID: attachmentID) { return match }
        }
        return nil
    }

    private func chatInput(in view: NSView) -> NSTextView? {
        if let input = view as? NSTextView, input.isEditable { return input }
        for child in view.subviews {
            if let match = chatInput(in: child) { return match }
        }
        return nil
    }

    private func waitFor(_ window: NSWindow, line: Int = #line, condition: () -> Bool) async throws {
        for _ in 0..<120 {
            window.layoutIfNeeded()
            if condition() { return }
            try await Task.sleep(for: .milliseconds(25))
        }
        try #require(condition(), "等待第 \(line) 行的异步状态超时")
    }

    @Test func livePagesAndStreamingQuestionStayIndependent() async throws {
        _ = NSApplication.shared
        let scratch = LocalFileStorageService(baseURL: FileManager.default.temporaryDirectory)
        let key = UUID().uuidString
        defer { try? scratch.removeDirectory(relativePath: key) }
        let storage = LocalFileStorageService(baseURL: try scratch.resolve(relativePath: key))
        let database = try SQLiteDatabase(url: storage.resolve(relativePath: "paperreader.sqlite"))
        let projectRepo = SQLiteProjectRepository(database: database)
        let chats = SQLiteChatRepository(database: database)
        let bytes = try pdf()
        let now = Date()
        var locations = [ProjectReadingLocation]()
        for i in 0..<2 {
            let paperID = UUID().uuidString
            let id = UUID().uuidString
            let paper = Paper(
                id: paperID, title: "Study \(i)", authors: [], year: nil, venue: nil, doi: nil, abstract: nil,
                tags: [], mainAttachmentID: id, createdAt: now, updatedAt: now
            )
            let path = "Library/papers/\(paperID)/paper/\(id).pdf"
            _ = try storage.saveData(bytes, relativePath: path)
            try await SQLitePaperRepository(database: database).insert(paper)
            try await SQLiteAttachmentRepository(database: database).insert(Attachment(
                id: id, paperID: paperID, fileName: "\(id).pdf", fileType: .pdf, role: .paper,
                relativePath: path, fileSize: Int64(bytes.count), checksum: nil, createdAt: now
            ))
            locations.append(ProjectReadingLocation(paperID: paperID, attachmentID: id, pageIndex: i))
        }
        let project = try await CreateProjectUseCase(projectRepository: projectRepo)
            .execute(name: "交互测试", description: nil, mainPaperID: locations[0].paperID)
        try await AddPapersToProjectUseCase(projectRepository: projectRepo)
            .execute(projectID: project.id, paperIDs: [locations[1].paperID])
        // 通过模型选择器的真实发送条件，所有请求由下方的 DeferredGateway 在内存中处理。
        let profile = ModelProfile(
            id: UUID().uuidString, displayName: "离线测试", providerKind: .localOpenAI,
            baseURL: nil, modelName: "mock", apiKeyRef: nil, temperature: nil, maxTokens: nil,
            isDefault: true, createdAt: now, updatedAt: now
        )
        try await SQLiteModelProfileRepository(database: database).upsert(profile)
        try await chats.createSession(ChatSession(
            id: UUID().uuidString, paperID: "", projectID: project.id, sessionScope: .project,
            title: "工作台测试", modelProfileID: profile.id, createdAt: now, updatedAt: now
        ))
        let container = try AppContainer.makeLive(storage: storage)
        defer { container.shutdown() }
        let gateway = DeferredGateway()
        let sender = SendChatMessageUseCase(chatRepository: chats, contextBuilder: StubContext(), llmGateway: gateway)
        let model = ProjectDetailViewModel(projectID: project.id, container: container, sender: sender)
        await model.load()
        let session = try #require(model.chatSession)
        let probe = Probe()
        probe.navigation.updateFiles(model.workspaceFiles)
        probe.navigation.open(locations[1], alongside: true)
        let defaults = try #require(UserDefaults(suiteName: key))
        defer { defaults.removePersistentDomain(forName: key) }
        let manager = ThemeManager(userDefaults: defaults)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 980, height: 560),
                              styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.appearance = NSAppearance(named: .aqua)
        let root = NSHostingView(rootView: Desk(probe: probe, container: container, model: model)
            .environmentObject(manager).environment(\.colorScheme, .light))
        window.contentView = root
        func page(_ i: Int) -> Int? {
            guard let id = locations[i].attachmentID, let pdf = findPDF(in: root, attachmentID: id),
                  let current = pdf.currentPage else { return nil }
            return pdf.document?.index(for: current)
        }
        try await waitFor(window) { page(0) == 0 && page(1) == 1 && probe.navigation.current?.pageIndex == 0 }
        for location in locations {
            model.addProjectSelection(PDFSelectionContext(
                paperID: location.paperID, attachmentID: location.attachmentID,
                selectedText: "待比较的文字", pageRange: 0...0, rendererKind: .pdfKit
            ))
        }
        let original = probe.navigation.turn(scope: .project)
        let input = try #require(chatInput(in: root))
        func enter(_ flags: NSEvent.ModifierFlags = []) throws {
            let event = try #require(NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: window.windowNumber,
                context: nil, characters: "\r", charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36
            ))
            input.keyDown(with: event)
        }
        input.setMarkedText("pin", selectedRange: NSRange(location: 3, length: 0), replacementRange: input.selectedRange())
        try await waitFor(window) { input.hasMarkedText() }
        try enter()
        #expect(!model.isSending)
        input.unmarkText()
        input.insertText("比较这两篇", replacementRange: NSRange(location: 0, length: input.string.utf16.count))
        try await waitFor(window) { model.chatInput == "比较这两篇" }
        try enter(.shift)
        try await waitFor(window) { model.chatInput.hasSuffix("\n") }
        #expect(!model.isSending)
        try enter()
        try await waitFor(window) { model.chatMessages.last?.content == "分析中" }
        let third = ProjectReadingLocation(paperID: locations[0].paperID, attachmentID: locations[0].attachmentID, pageIndex: 2)
        probe.navigation.open(third)
        try await waitFor(window) { page(0) == 2 && page(1) == 1 }
        model.chatInput = "下一条草稿"
        probe.navigation.focus(try #require(locations[1].attachmentID))
        probe.navigation.toggleComparison()
        let fourth = ProjectReadingLocation(paperID: third.paperID, attachmentID: third.attachmentID, pageIndex: 3)
        probe.navigation.open(fourth)
        try await waitFor(window) { page(0) == 3 && probe.navigation.current == fourth }
        probe.navigation.navigateBack()
        try await waitFor(window) { page(1) == 1 && probe.navigation.current == locations[1] }
        #expect(model.isSending)
        #expect(model.chatSession?.id == session.id)
        await gateway.finish()
        try await waitFor(window) { !model.isSending }
        let saved = try await chats.messages(for: session.id)
        #expect(saved.first?.projectTurn == original)
        #expect(saved.first?.contextRefs.count == 2)
        #expect(saved.last?.content == "分析中，核对完成。")
        #expect(model.chatInput == "下一条草稿")
        model.addProjectSelection(PDFSelectionContext(
            paperID: fourth.paperID, attachmentID: fourth.attachmentID, selectedText: "后续问题",
            pageRange: 3...3, rendererKind: .pdfKit
        ))
        model.draft.scope = .selectionsOnly
        await model.startNewProjectChat()
        #expect(model.draft.isEmpty)
        await model.switchProjectChatSession(session.id)
        #expect(model.draft.references.count == 1)
        #expect(model.draft.scope == .selectionsOnly)
        await container.flushPendingStateBeforeTerminate()
    }
}
#endif
