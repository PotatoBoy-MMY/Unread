@testable import PaperReaderCore

#if canImport(XCTest)
import XCTest

final class ReaderViewModelProgressTests: XCTestCase {
    func testGenerationProgressUsesNaturalUserFacingText() {
        XCTAssertEqual(SendChatMessageProgress.preparingContext.readerProgressText, "正在整理上下文")
        XCTAssertEqual(SendChatMessageProgress.submittingToModel.readerProgressText, "正在提交给模型")
        XCTAssertEqual(SendChatMessageProgress.thinking.readerProgressText, "正在思考")
        XCTAssertEqual(SendChatMessageProgress.readingContext.readerProgressText, "正在查找相关上下文")
        XCTAssertEqual(SendChatMessageProgress.organizingAnswer.readerProgressText, "正在组织回答")
    }
}
#endif
