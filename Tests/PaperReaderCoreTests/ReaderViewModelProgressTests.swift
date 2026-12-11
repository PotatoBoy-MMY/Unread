//
//  ReaderViewModelProgressTests.swift
//  PaperReaderCoreTests
//
//  作用：验证阅读器对话进度提示文案与 SendChatMessageProgress 状态枚举的映射一致性。
//  运行：安装完整 Xcode 后通过 `swift test --filter ReaderViewModelProgressTests` 运行。
//  输入：SendChatMessageProgress 枚举各阶段状态。
//  输出：断言 readerProgressText 返回自然用户可读文案。
//  注意事项：缺失 XCTest 环境下通过 `#if canImport(XCTest)` 条件编译跳过。
//

@testable import PaperReaderCore

#if canImport(XCTest)
import XCTest

final class ReaderViewModelProgressTests: XCTestCase {
    func testGenerationProgressUsesNaturalUserFacingText() {
        XCTAssertEqual(SendChatMessageProgress.preparingContext.readerProgressText, "正在整理上下文")
        XCTAssertEqual(SendChatMessageProgress.submittingToModel.readerProgressText, "正在提交给模型")
        XCTAssertEqual(SendChatMessageProgress.thinking.readerProgressText, "正在思考")
        XCTAssertEqual(SendChatMessageProgress.readingContext.readerProgressText, "正在构建论文知识库")
        XCTAssertEqual(SendChatMessageProgress.organizingAnswer.readerProgressText, "正在组织回答")
    }
}
#endif
