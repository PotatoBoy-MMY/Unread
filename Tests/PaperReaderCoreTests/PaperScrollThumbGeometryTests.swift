//
//  PaperScrollThumbGeometryTests.swift
//  PaperReaderCoreTests
//
//  作用：测试 PaperScrollView 所用悬浮滚动滑块纯几何计算器 PaperScrollThumbGeometry 的坐标映射与边界处理。
//  运行：安装完整 Xcode 后通过 `swift test --filter PaperScrollThumbGeometryTests` 运行。
//  输入：模拟的文档高度、视口高度、当前滚动偏移与坐标翻转标志。
//  输出：校验不溢出时隐藏、正反坐标映射、回弹压缩及拖拽目标偏移反推的正确性。
//  注意事项：缺失 XCTest 环境下通过 `#if canImport(XCTest)` 条件编译跳过，同名用例已同步覆盖于 PaperReaderSmokeTests。
//

import Foundation
@testable import PaperReaderCore

#if canImport(XCTest)
import XCTest

final class PaperScrollThumbGeometryTests: XCTestCase {
    func testNonOverflowContentReturnsHidden() {
        let exact = PaperScrollThumbGeometry.compute(
            contentHeight: 200,
            viewportHeight: 200,
            originY: 0,
            isFlipped: true
        )
        let shorter = PaperScrollThumbGeometry.compute(
            contentHeight: 120,
            viewportHeight: 300,
            originY: 0,
            isFlipped: true
        )

        XCTAssertFalse(exact.isScrollable)
        XCTAssertFalse(shorter.isScrollable)
    }

    func testFlippedCoordinatesMapTopMiddleAndBottom() {
        let top = PaperScrollThumbGeometry.compute(
            contentHeight: 1000,
            viewportHeight: 200,
            originY: 0,
            isFlipped: true
        )
        let middle = PaperScrollThumbGeometry.compute(
            contentHeight: 1000,
            viewportHeight: 200,
            originY: 400,
            isFlipped: true
        )
        let bottom = PaperScrollThumbGeometry.compute(
            contentHeight: 1000,
            viewportHeight: 200,
            originY: 800,
            isFlipped: true
        )

        XCTAssertTrue(top.isScrollable)
        XCTAssertEqual(top.thumbY, 4, accuracy: 0.01)
        XCTAssertEqual(top.thumbHeight, 38.4, accuracy: 0.01)
        XCTAssertEqual(middle.thumbY, 80.8, accuracy: 0.01)
        XCTAssertEqual(bottom.thumbY, 157.6, accuracy: 0.01)
    }

    func testUnflippedCoordinatesMapTopAndBottom() {
        let top = PaperScrollThumbGeometry.compute(
            contentHeight: 1000,
            viewportHeight: 200,
            originY: 800,
            isFlipped: false
        )
        let bottom = PaperScrollThumbGeometry.compute(
            contentHeight: 1000,
            viewportHeight: 200,
            originY: 0,
            isFlipped: false
        )

        XCTAssertEqual(top.thumbY, 4, accuracy: 0.01)
        XCTAssertEqual(bottom.thumbY, 157.6, accuracy: 0.01)
    }

    func testOverscrollCompressesAndClampsThumbWithinInsets() {
        let topBounce = PaperScrollThumbGeometry.compute(
            contentHeight: 1000,
            viewportHeight: 200,
            originY: -20,
            isFlipped: true
        )
        let bottomBounce = PaperScrollThumbGeometry.compute(
            contentHeight: 1000,
            viewportHeight: 200,
            originY: 820,
            isFlipped: true
        )

        XCTAssertEqual(topBounce.thumbY, 4, accuracy: 0.01)
        XCTAssertLessThan(topBounce.thumbHeight, 38.4)
        XCTAssertEqual(bottomBounce.thumbY + bottomBounce.thumbHeight, 196, accuracy: 0.01)
    }

    func testTargetOriginYRoundTripsForThumbDrag() {
        let metrics = PaperScrollThumbGeometry.compute(
            contentHeight: 1000,
            viewportHeight: 200,
            originY: 400,
            isFlipped: true
        )
        let flippedTarget = PaperScrollThumbGeometry.targetOriginY(
            forThumbTop: metrics.thumbY,
            thumbHeight: metrics.thumbHeight,
            contentHeight: 1000,
            viewportHeight: 200,
            isFlipped: true
        )
        let unflippedTarget = PaperScrollThumbGeometry.targetOriginY(
            forThumbTop: 4,
            thumbHeight: metrics.thumbHeight,
            contentHeight: 1000,
            viewportHeight: 200,
            isFlipped: false
        )

        XCTAssertEqual(flippedTarget, 400, accuracy: 0.01)
        XCTAssertEqual(unflippedTarget, 800, accuracy: 0.01)
    }
}
#endif
