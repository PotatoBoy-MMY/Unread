//
//  PaneResizeHandleTests.swift
//  PaperReaderCoreTests
//
//  作用：测试分栏拉伸手柄状态机（PaneResizeHandleState）及 AppKit 拉伸视图的悬停、拖拽、位移计算与停用清理逻辑。
//  运行：安装完整 Xcode 后通过 `swift test --filter PaneResizeHandleTests` 运行。
//  输入：模拟的悬停切换、拖拽起止屏幕横坐标与重置事件。
//  输出：断言拉伸指针可见性、高亮态、拖拽位移与状态清理均符合预期。
//  注意事项：缺失 XCTest 环境下通过 `#if canImport(XCTest)` 条件编译跳过，同名校验同步包含于 PaperReaderSmokeTests。
//

import CoreGraphics
import Foundation
@testable import PaperReaderCore

#if canImport(XCTest)
import XCTest

final class PaneResizeHandleTests: XCTestCase {
    func testHoverShowsAndHidesResizeCursorWhenIdle() {
        var state = PaneResizeHandleState()
        XCTAssertFalse(state.showsResizeCursor)
        XCTAssertFalse(state.isHighlighted)

        XCTAssertTrue(state.setHovering(true))
        XCTAssertFalse(state.setHovering(true))
        XCTAssertTrue(state.showsResizeCursor)
        XCTAssertTrue(state.isHighlighted)

        XCTAssertTrue(state.setHovering(false))
        XCTAssertFalse(state.showsResizeCursor)
        XCTAssertFalse(state.isHighlighted)
    }

    func testDragPreservesResizeCursorWhenPointerLeavesHandle() {
        var state = PaneResizeHandleState()
        state.beginDrag(atScreenX: 600)

        XCTAssertTrue(state.isDragging)
        XCTAssertTrue(state.showsResizeCursor)
        XCTAssertEqual(state.dragDelta(atScreenX: 540), -60)
        XCTAssertEqual(state.dragDelta(atScreenX: 685), 85)

        // 拖拽期间鼠标移出手柄宽度范围后，仍必须维持拉伸指针与高亮态
        state.setHovering(false)
        XCTAssertTrue(state.showsResizeCursor)
        XCTAssertTrue(state.isHighlighted)
        XCTAssertEqual(state.dragDelta(atScreenX: 520), -80)

        // 在手柄外松手后，拖拽与悬停均退出并允许恢复常规指针
        XCTAssertTrue(state.endDrag(pointerStillInside: false))
        XCTAssertFalse(state.isDragging)
        XCTAssertFalse(state.isHovering)
        XCTAssertFalse(state.showsResizeCursor)
        XCTAssertNil(state.dragDelta(atScreenX: 500))
    }

    func testEndDragInsideHandleKeepsHoverCursorActive() {
        var state = PaneResizeHandleState()
        state.beginDrag(atScreenX: 400)

        XCTAssertTrue(state.endDrag(pointerStillInside: true))
        XCTAssertFalse(state.isDragging)
        XCTAssertTrue(state.isHovering)
        XCTAssertTrue(state.showsResizeCursor)
        XCTAssertTrue(state.isHighlighted)
    }

    func testResetClearsHoverAndDragState() {
        var state = PaneResizeHandleState()
        state.beginDrag(atScreenX: 300)

        XCTAssertTrue(state.reset())
        XCTAssertFalse(state.isDragging)
        XCTAssertFalse(state.isHovering)
        XCTAssertFalse(state.showsResizeCursor)
        XCTAssertNil(state.dragStartScreenX)
        XCTAssertFalse(state.reset())
    }
}
#endif
