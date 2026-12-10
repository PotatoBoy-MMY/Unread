//
//  ImmersivePDFScrollbarTests.swift
//  PaperReaderCoreTests
//
//  作用：测试沉浸模式悬浮滚动条的纯几何滑块计算、双向滑动方向判定与延迟常量配置。
//  运行：安装完整 Xcode 后通过 `swift test --filter ImmersivePDFScrollbarTests` 运行。
//  输入：模拟的内容长度、视口尺寸、滚动偏移、增量向量与两轴可滚动状态。
//  输出：验证不可滚动隐藏、正反坐标映射、转角留白、回弹裁剪、拖拽反推、轨道点击与单向/斜向激活规则。
//  注意事项：缺失 XCTest 环境下通过 `#if canImport(XCTest)` 条件编译跳过，同名逻辑已同步覆盖于 PaperReaderSmokeTests。
//

import Foundation
@testable import PaperReaderCore

#if canImport(XCTest)
import XCTest

final class ImmersivePDFScrollbarTests: XCTestCase {
    func testGeometryHidesNonOverflowAndMapsFlippedUnflippedAndHorizontal() {
        let nonOverflow = ImmersivePDFScrollGeometry.compute(
            contentLength: 500,
            viewportLength: 500,
            origin: 0,
            isOriginAtStart: true
        )
        XCTAssertFalse(nonOverflow.isScrollable)

        let top = ImmersivePDFScrollGeometry.compute(
            contentLength: 1000,
            viewportLength: 200,
            origin: 0,
            isOriginAtStart: true,
            startInset: 6,
            endInset: 6,
            minThumbLength: 32
        )
        let middle = ImmersivePDFScrollGeometry.compute(
            contentLength: 1000,
            viewportLength: 200,
            origin: 400,
            isOriginAtStart: true,
            startInset: 6,
            endInset: 6,
            minThumbLength: 32
        )
        let bottom = ImmersivePDFScrollGeometry.compute(
            contentLength: 1000,
            viewportLength: 200,
            origin: 800,
            isOriginAtStart: true,
            startInset: 6,
            endInset: 6,
            minThumbLength: 32
        )

        XCTAssertTrue(top.isScrollable)
        // trackLength = 188, rawLength = 37.6, scrollableTrack = 150.4
        XCTAssertEqual(top.thumbStart, 6, accuracy: 0.01)
        XCTAssertEqual(top.thumbLength, 37.6, accuracy: 0.01)
        XCTAssertEqual(middle.thumbStart, 81.2, accuracy: 0.01)
        XCTAssertEqual(bottom.thumbStart + bottom.thumbLength, 194, accuracy: 0.01)

        // 非翻转坐标系（origin=800 在顶部，origin=0 在底部）
        let unflippedTop = ImmersivePDFScrollGeometry.compute(
            contentLength: 1000,
            viewportLength: 200,
            origin: 800,
            isOriginAtStart: false,
            startInset: 6,
            endInset: 6,
            minThumbLength: 32
        )
        XCTAssertEqual(unflippedTop.thumbStart, 6, accuracy: 0.01)

        // 转角留白（cornerClearanceInset = 16）
        let withCornerClearance = ImmersivePDFScrollGeometry.compute(
            contentLength: 2000,
            viewportLength: 400,
            origin: 1600,
            isOriginAtStart: true,
            startInset: 6,
            endInset: ImmersivePDFScrollGeometry.cornerClearanceInset,
            minThumbLength: 32
        )
        XCTAssertEqual(
            withCornerClearance.thumbStart + withCornerClearance.thumbLength,
            400 - ImmersivePDFScrollGeometry.cornerClearanceInset,
            accuracy: 0.01
        )
    }

    func testGeometryOverscrollRoundTripAndTrackClick() {
        let overscroll = ImmersivePDFScrollGeometry.compute(
            contentLength: 1000,
            viewportLength: 200,
            origin: 820,
            isOriginAtStart: true,
            startInset: 6,
            endInset: 6,
            minThumbLength: 32
        )
        XCTAssertLessThan(overscroll.thumbLength, 37.6)
        XCTAssertEqual(overscroll.thumbStart + overscroll.thumbLength, 194, accuracy: 0.01)

        let middle = ImmersivePDFScrollGeometry.compute(
            contentLength: 1000,
            viewportLength: 200,
            origin: 400,
            isOriginAtStart: true
        )
        let roundTrip = ImmersivePDFScrollGeometry.targetOrigin(
            forThumbStart: middle.thumbStart,
            thumbLength: middle.thumbLength,
            contentLength: 1000,
            viewportLength: 200,
            isOriginAtStart: true
        )
        XCTAssertEqual(roundTrip, 400, accuracy: 0.01)

        let clickNearStart = ImmersivePDFScrollGeometry.thumbStartForTrackClick(
            at: 2,
            thumbLength: 40,
            viewportLength: 200
        )
        XCTAssertEqual(clickNearStart, 6, accuracy: 0.01)

        let clickNearMiddle = ImmersivePDFScrollGeometry.thumbStartForTrackClick(
            at: 100,
            thumbLength: 40,
            viewportLength: 200
        )
        XCTAssertEqual(clickNearMiddle, 80, accuracy: 0.01)

        let clickNearEnd = ImmersivePDFScrollGeometry.thumbStartForTrackClick(
            at: 199,
            thumbLength: 40,
            viewportLength: 200
        )
        XCTAssertEqual(clickNearEnd, 154, accuracy: 0.01)
    }

    func testDirectionalActivationShowsOnlyMatchingScrollableAxes() {
        // 纯上下滑：仅右侧显示
        let verticalOnly = ImmersivePDFScrollActiveAxes.detect(
            deltaX: 0,
            deltaY: 14,
            canScrollVertical: true,
            canScrollHorizontal: true
        )
        XCTAssertEqual(verticalOnly, ImmersivePDFScrollActiveAxes(vertical: true, horizontal: false))

        // 上滑带轻微触控板横向漂移（1.2 < 14 * 0.35）：仍仅右侧显示
        let verticalWithSlightDrift = ImmersivePDFScrollActiveAxes.detect(
            deltaX: 1.2,
            deltaY: -14,
            canScrollVertical: true,
            canScrollHorizontal: true
        )
        XCTAssertEqual(verticalWithSlightDrift, ImmersivePDFScrollActiveAxes(vertical: true, horizontal: false))

        // 纯左右滑：仅下侧显示
        let horizontalOnly = ImmersivePDFScrollActiveAxes.detect(
            deltaX: -12,
            deltaY: 0,
            canScrollVertical: true,
            canScrollHorizontal: true
        )
        XCTAssertEqual(horizontalOnly, ImmersivePDFScrollActiveAxes(vertical: false, horizontal: true))

        // 左右滑带轻微纵向漂移（1.0 < 12 * 0.35）：仍仅下侧显示
        let horizontalWithSlightDrift = ImmersivePDFScrollActiveAxes.detect(
            deltaX: 12,
            deltaY: 1.0,
            canScrollVertical: true,
            canScrollHorizontal: true
        )
        XCTAssertEqual(horizontalWithSlightDrift, ImmersivePDFScrollActiveAxes(vertical: false, horizontal: true))

        // 明显斜向滑动且双轴可滚动：双侧同时显示
        let diagonal = ImmersivePDFScrollActiveAxes.detect(
            deltaX: 10,
            deltaY: 8,
            canScrollVertical: true,
            canScrollHorizontal: true
        )
        XCTAssertEqual(diagonal, ImmersivePDFScrollActiveAxes(vertical: true, horizontal: true))

        // 不可滚动轴永不显示
        let nonScrollableHorizontal = ImmersivePDFScrollActiveAxes.detect(
            deltaX: 12,
            deltaY: 8,
            canScrollVertical: true,
            canScrollHorizontal: false
        )
        XCTAssertEqual(nonScrollableHorizontal, ImmersivePDFScrollActiveAxes(vertical: true, horizontal: false))

        // 亚阈值微抖动：双侧都不显示
        let subThreshold = ImmersivePDFScrollActiveAxes.detect(
            deltaX: 0.3,
            deltaY: 0.4,
            canScrollVertical: true,
            canScrollHorizontal: true
        )
        XCTAssertEqual(subThreshold, ImmersivePDFScrollActiveAxes(vertical: false, horizontal: false))
    }

    func testTimingDelaysProvideMouseCaptureWindow() {
        XCTAssertGreaterThanOrEqual(ImmersivePDFScrollTiming.idleHideDelay, 1.2)
        XCTAssertGreaterThan(ImmersivePDFScrollTiming.hoverExitHideDelay, 0)
        XCTAssertGreaterThan(ImmersivePDFScrollTiming.dragEndHideDelay, 0)
    }
}
#endif
