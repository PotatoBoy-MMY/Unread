import Foundation
@testable import PaperReaderCore

#if canImport(Testing)
import Testing

struct ProjectWorkspaceTests {
    private func makeFiles() throws -> [ProjectWorkspaceFile] {
        let projectID = UUID().uuidString
        let paperID = UUID().uuidString
        let mainID = UUID().uuidString
        let now = Date()
        return try [PaperTextSourceKind.paperPDF, .supplementaryPDF, .paperPDF, .markdown].enumerated().map { i, kind in
            let id = i == 0 ? mainID : UUID().uuidString
            let paper = Paper(
                id: i < 2 ? paperID : UUID().uuidString, title: "Paper \(i)", authors: [],
                year: nil, venue: nil, doi: nil, abstract: nil, tags: [],
                mainAttachmentID: i == 2 ? id : mainID, createdAt: now, updatedAt: now
            )
            let ref = ProjectPaperRef(
                projectID: projectID, paperID: paper.id, role: i < 2 ? .main : .related,
                orderIndex: i, createdAt: now, updatedAt: now
            )
            return try #require(ProjectWorkspaceFile(ProjectSourceIndexStatus(
                paper: paper, ref: ref, attachmentID: id, attachmentFileName: nil,
                sourceKind: kind, state: .ready, isExcluded: i == 3
            )))
        }
    }

    @Test func navigationRestoresPositionsAndSkipsScrollEvents() throws {
        let files = try makeFiles()
        var nav = ProjectWorkspaceNavigation()
        nav.updateFiles(files)
        #expect(nav.focusedID == files[0].id)
        for page in 1...5 { nav.recordPosition(files[0].location(page: page), in: files[0].id) }
        #expect(!nav.canGoBack)
        let destination = files[1].location(page: 8)
        let opened = nav.open(destination)
        #expect(opened)
        nav.recordPosition(files[1].location(page: 9), in: files[1].id)
        nav.navigateBack()
        #expect(nav.current == files[0].location(page: 5))
        nav.navigateForward()
        #expect(nav.current == files[1].location(page: 9))
        #expect(nav.turn(scope: .project).previous == files[0].location(page: 5))
        nav.navigateBack()
        nav.open(files[2].location())
        #expect(!nav.canGoForward)
        nav.open(ProjectReadingLocation(paperID: files[0].paperID, attachmentID: nil, pageIndex: 4))
        #expect(nav.openIDs.count == 3)
        #expect(nav.current == files[0].location(page: 4))
    }

    @Test func snapshotAndSplitDoNotDrift() throws {
        let files = try makeFiles()
        var nav = ProjectWorkspaceNavigation()
        nav.updateFiles(files, resume: files[2].id)
        nav.recordPosition(files[2].location(page: 3), in: files[2].id)
        nav.open(files[0].location(page: 7), alongside: true)
        #expect(nav.isComparing)
        nav.focus(files[0].id)
        let frozen = nav.turn(scope: .project)
        #expect(frozen.current == files[0].location(page: 7))
        #expect(frozen.comparison == files[2].location(page: 3))
        #expect(nav.turn(scope: .selectionsOnly) == ProjectTurnContext(scope: .selectionsOnly))
        nav.showNotes()
        #expect(nav.showingNotes)
        #expect(nav.current == nil)
        nav.navigateBack()
        #expect(nav.isComparing)
        #expect(nav.current == frozen.current)
        nav.toggleComparison()
        nav.open(files[1].location())
        #expect(!nav.isComparing)
        #expect(frozen.current == files[0].location(page: 7))
        #expect(nav.current?.attachmentID == files[1].id)
    }

    @Test func inaccessibleEvidenceCannotRedirectToAnotherPaper() throws {
        let files = try makeFiles()
        var nav = ProjectWorkspaceNavigation()
        nav.updateFiles(files)
        let mismatch = ProjectReadingLocation(paperID: files[2].paperID, attachmentID: files[0].id, pageIndex: 123)
        let opened = nav.open(mismatch)
        #expect(!opened)
        nav.open(files[3].location())
        #expect(nav.turn(scope: .project).current == nil)
        nav.open(files[2].location(page: 6))
        nav.updateFiles(Array(files.prefix(3)))
        nav.navigateBack()
        #expect(nav.current?.attachmentID == files[0].id)
        nav.finishClosing(files[0].id, saved: false)
        #expect(nav.openIDs.contains(files[0].id))
        nav.finishClosing(files[0].id, saved: true)
        #expect(!nav.openIDs.contains(files[0].id))
        #expect(nav.current?.attachmentID == files[2].id)
    }

    @Test func retriesCarryOriginalFocusAndScope() throws {
        let files = try makeFiles()
        let sessionID = UUID().uuidString
        let original = ProjectTurnContext(current: files[0].location(page: 4), comparison: files[1].location(page: 2))
        let question = ChatMessage(
            id: UUID().uuidString, sessionID: sessionID, role: .user,
            content: "这两处结论一致吗？", projectTurn: original, createdAt: Date()
        )
        let answer = ChatMessage(id: UUID().uuidString, sessionID: sessionID, role: .assistant, content: "回答", createdAt: Date())
        let retry = try #require(ChatTurn(retrying: answer.id, in: [question, answer]))
        #expect(retry.user.projectTurn == original)
        let edit = try #require(ChatTurn(retrying: question.id, in: [question, answer], editedContent: "实验条件呢？"))
        #expect(edit.user.projectTurn == original)
        #expect(edit.user.content == "实验条件呢？")
    }

    @Test func layoutKeepsRoomForBothDocuments() {
        for width in [CGFloat(980), 1100, 1440, 2000] {
            let split = ProjectDeskLayout(width: width, showsFiles: true, showsChat: true, comparing: true, preferredChatWidth: 800)
            #expect(split.filesWidth == 0)
            #expect(split.chatWidth >= 304)
            #expect(width - split.chatWidth > 550)
            let single = ProjectDeskLayout(width: width, showsFiles: true, showsChat: true, comparing: false, preferredChatWidth: 640)
            #expect(single.filesWidth >= 190)
            #expect(width - single.chatWidth - single.filesWidth >= 360)
        }
    }
}
#endif
