//
//  LibrarySelectionTests.swift
//  PaperReaderCoreTests
//
//  作用：测试 LibraryViewModel 的论文条目选中状态解析与回退规则。
//  运行：安装完整 Xcode 后通过 `swift test --filter LibrarySelectionTests` 运行。
//  输入：构造的 PaperLibraryItem 列表、当前选中 ID 与期望优先 ID。
//  输出：验证优先选中、保持现有选中、首项回退与空列表返回 nil 的确定性行为。
//  注意事项：缺失 XCTest 的环境下经 `#if canImport(XCTest)` 条件编译跳过。
//

import Foundation
@testable import PaperReaderCore

#if canImport(XCTest)
import XCTest

final class LibrarySelectionTests: XCTestCase {
    func testResolveSelectionPrefersPreferredIDWhenPresent() {
        let items = [makeItem(id: "p1"), makeItem(id: "p2"), makeItem(id: "p3")]

        let resolved = LibraryViewModel.resolveSelection(
            currentID: "p1",
            in: items,
            preferredID: "p3"
        )

        XCTAssertEqual(resolved, "p3")
    }

    func testResolveSelectionPreservesCurrentIDWhenPreferredMissing() {
        let items = [makeItem(id: "p1"), makeItem(id: "p2")]

        let resolved = LibraryViewModel.resolveSelection(
            currentID: "p2",
            in: items,
            preferredID: "missing"
        )

        XCTAssertEqual(resolved, "p2")
    }

    func testResolveSelectionFallsBackToFirstItemWhenCurrentMissingOrNil() {
        let items = [makeItem(id: "p1"), makeItem(id: "p2")]

        XCTAssertEqual(
            LibraryViewModel.resolveSelection(currentID: nil, in: items),
            "p1"
        )
        XCTAssertEqual(
            LibraryViewModel.resolveSelection(currentID: "deleted", in: items),
            "p1"
        )
    }

    func testResolveSelectionReturnsNilWhenItemsEmpty() {
        XCTAssertNil(
            LibraryViewModel.resolveSelection(
                currentID: "p1",
                in: [],
                preferredID: "p2"
            )
        )
    }

    private func makeItem(id: String) -> PaperLibraryItem {
        let now = Date()
        let paper = Paper(
            id: id,
            title: "Paper \(id)",
            authors: ["Author"],
            year: 2026,
            venue: nil,
            doi: nil,
            abstract: nil,
            tags: [],
            mainAttachmentID: nil,
            createdAt: now,
            updatedAt: now
        )
        return PaperLibraryItem(
            paper: paper,
            paperAttachment: nil,
            supplementaryAttachments: [],
            readerState: nil
        )
    }
}
#endif
