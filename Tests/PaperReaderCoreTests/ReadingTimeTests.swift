import Foundation
import SwiftUI
@testable import PaperReaderCore

#if canImport(Testing)
import Testing

@MainActor
struct ReadingTimeTests {
    @Test func idleLimitAppliesToWholeGapAndPreservesPriorActivity() {
        var session = PaperReadingSession(paperID: UUID().uuidString, at: 0)
        session.record(at: 299.75)
        #expect(session.takeConfirmedTime() == 299.75)
        session.record(at: 599.75)
        session.record(at: 1500)
        #expect(session.confirmed == 0)
        session.record(at: 1510)
        session.record(at: 1520)
        session.record(at: 1820)
        #expect(session.confirmed == 20)
    }

    @Test func onlyFocusedPaneAccumulatesAndLateEventsAreIgnored() async {
        let tracker = ReadingTimeTracker(recorder: RecordReadingTimeUseCase(repository: MemoryRepository()))
        let a = UUID().uuidString, b = UUID().uuidString
        let reader = UUID(), next = UUID()
        tracker.start(owner: reader, paperID: a, at: 0)
        tracker.start(owner: reader, paperID: a, at: 240)
        tracker.activity(owner: reader, paperID: a, at: 301) // 重绘不能重新开始计时
        tracker.activity(owner: reader, paperID: b, at: 310)
        tracker.start(owner: next, paperID: a, at: 360)
        tracker.activity(owner: reader, paperID: b, at: 370)
        tracker.stop(owner: reader, at: 380)
        tracker.stop(owner: next, at: 390)
        tracker.start(owner: next, paperID: a, at: 500)
        await tracker.finish(at: 521)
        await tracker.finish(at: 590)
        #expect(tracker.totals == [a: 60, b: 50])
    }

    @Test func failedWriteRetriedOnceWithoutDuplicatingTime() async {
        let repository = MemoryRepository(failFirst: true)
        let tracker = ReadingTimeTracker(recorder: RecordReadingTimeUseCase(repository: repository))
        let id = UUID().uuidString
        tracker.start(owner: UUID(), paperID: id, at: 100)
        await tracker.finish(at: 142)
        #expect(tracker.totals[id] == 42)
        #expect(await repository.attempts == 2)
    }

    @Test func displayUsesCompletedMinutes() {
        #expect(ReadingTimeFormatter.string(0) == "0分")
        #expect(ReadingTimeFormatter.string(59.99) == "0分")
        #expect(ReadingTimeFormatter.string(60) == "1分")
        #expect(ReadingTimeFormatter.string(3599) == "59分")
        #expect(ReadingTimeFormatter.string(3600) == "1小时0分")
        #expect(ReadingTimeFormatter.string(90060) == "25小时1分")
    }

    @Test func sliderAndDurationFitOnOneLineInNarrowInspector() {
        _ = NSApplication.shared
        let tracker = ReadingTimeTracker(recorder: RecordReadingTimeUseCase(repository: MemoryRepository()))
        let paper = Paper(
            id: UUID().uuidString, title: "Study", authors: [], year: nil, venue: nil, doi: nil,
            abstract: nil, tags: [], mainAttachmentID: nil, readingTime: 12 * 3600 + 59 * 60,
            createdAt: Date(), updatedAt: Date()
        )
        let host = NSHostingView(rootView: HStack(spacing: PaperSpacing.sm) {
            PaperReadingStatusSlider(status: .reading, tokens: .light) { _ in }
            PaperReadingTimeLabel(paper: paper, tokens: .light)
        }.environmentObject(tracker).fixedSize())
        let width = LibraryView.inspectorWidth(preferred: 260, available: 620)
        #expect(host.fittingSize.width <= width - PaperSpacing.md * 2)
        #expect(host.fittingSize.height == PaperReadingStatusSliderGeometry.trackHeight)
    }

    private actor MemoryRepository: PaperReadingTimeRepository {
        private var values: [String: TimeInterval] = [:]
        private(set) var attempts = 0
        private let failFirst: Bool

        init(failFirst: Bool = false) { self.failFirst = failFirst }

        func addReadingTime(paperID: String, seconds: TimeInterval) throws -> TimeInterval? {
            attempts += 1
            if failFirst && attempts == 1 { throw AppError.database("写入失败") }
            values[paperID, default: 0] += seconds
            return values[paperID]
        }
    }
}
#endif
