//
//  ReaderTabBarLayoutTests.swift
//  PaperReaderCoreTests
//
//  作用：测试阅读器顶部标签栏浏览器式自适应布局计算器 ReaderTabBarLayout 的缩宽、滚动阈值及图标/关闭按钮显示策略。
//  运行：安装完整 Xcode 后通过 `swift test --filter ReaderTabBarLayoutTests` 运行。
//  输入：不同容器宽度、已打开标签页数量及极端非正/非有限边界值。
//  输出：校验空态回退、上限锁定、等比缩小总宽不溢出、紧凑态元素显隐阈值以及极多标签启用横向滚动。
//  注意事项：缺失 XCTest 环境下通过 `#if canImport(XCTest)` 条件编译跳过，同名校验同步包含于 PaperReaderSmokeTests。
//

import CoreGraphics
import Foundation
@testable import PaperReaderCore

#if canImport(XCTest)
import XCTest

final class ReaderTabBarLayoutTests: XCTestCase {
    func testEmptyTabsAndInvalidContainerWidthFallbacks() {
        let empty = ReaderTabBarLayout.compute(containerWidth: 980, tabCount: 0)
        XCTAssertEqual(empty.tabWidth, 0)
        XCTAssertFalse(empty.needsScroll)
        XCTAssertTrue(empty.showsIcon)
        XCTAssertTrue(empty.alwaysShowsCloseButton)

        let negativeCount = ReaderTabBarLayout.compute(containerWidth: 980, tabCount: -2)
        XCTAssertEqual(negativeCount.tabWidth, 0)
        XCTAssertFalse(negativeCount.needsScroll)

        for invalidWidth in [CGFloat(0), -200, .nan, .infinity] {
            let fallback = ReaderTabBarLayout.compute(containerWidth: invalidWidth, tabCount: 4)
            XCTAssertEqual(fallback.tabWidth, ReaderTabBarLayout.defaultMaxTabWidth)
            XCTAssertFalse(fallback.needsScroll)
            XCTAssertTrue(fallback.showsIcon)
            XCTAssertTrue(fallback.alwaysShowsCloseButton)
        }
    }

    func testFewTabsKeepMaxWidthWithoutScrolling() {
        for count in 1...4 {
            let metrics = ReaderTabBarLayout.compute(containerWidth: 980, tabCount: count)
            XCTAssertEqual(metrics.tabWidth, ReaderTabBarLayout.defaultMaxTabWidth)
            XCTAssertFalse(metrics.needsScroll)
            XCTAssertTrue(metrics.showsIcon)
            XCTAssertTrue(metrics.alwaysShowsCloseButton)
        }
    }

    func testIncreasingTabCountShrinksWidthMonotonicallyWithinContainer() {
        let containerWidth: CGFloat = 980
        let counts = [5, 6, 8, 10, 14]
        var previousWidth = ReaderTabBarLayout.defaultMaxTabWidth

        for count in counts {
            let metrics = ReaderTabBarLayout.compute(containerWidth: containerWidth, tabCount: count)
            XCTAssertLessThan(metrics.tabWidth, ReaderTabBarLayout.defaultMaxTabWidth)
            XCTAssertGreaterThanOrEqual(metrics.tabWidth, ReaderTabBarLayout.defaultMinTabWidth)
            XCTAssertFalse(metrics.needsScroll)
            XCTAssertLessThanOrEqual(metrics.tabWidth, previousWidth)
            previousWidth = metrics.tabWidth

            let usableWidth = containerWidth - metrics.horizontalPadding * 2
            let occupiedWidth = CGFloat(count) * metrics.tabWidth + CGFloat(count - 1) * metrics.spacing
            XCTAssertLessThanOrEqual(occupiedWidth, usableWidth)
        }
    }

    func testCompactThresholdsToggleIconAndAlwaysShowCloseButton() {
        // 980pt 容器下 8 个标签：floor((956 - 42) / 8) = 114（图标与关闭按钮均常驻）
        let eightTabs = ReaderTabBarLayout.compute(containerWidth: 980, tabCount: 8)
        XCTAssertEqual(eightTabs.tabWidth, 114)
        XCTAssertTrue(eightTabs.showsIcon)
        XCTAssertTrue(eightTabs.alwaysShowsCloseButton)

        // 980pt 容器下 10 个标签：floor((956 - 54) / 10) = 90（隐藏图标，仍常驻关闭按钮）
        let tenTabs = ReaderTabBarLayout.compute(containerWidth: 980, tabCount: 10)
        XCTAssertEqual(tenTabs.tabWidth, 90)
        XCTAssertFalse(tenTabs.showsIcon)
        XCTAssertTrue(tenTabs.alwaysShowsCloseButton)

        // 980pt 容器下 14 个标签：floor((956 - 78) / 14) = 62（隐藏图标，且默认隐藏关闭按钮）
        let fourteenTabs = ReaderTabBarLayout.compute(containerWidth: 980, tabCount: 14)
        XCTAssertEqual(fourteenTabs.tabWidth, 62)
        XCTAssertFalse(fourteenTabs.showsIcon)
        XCTAssertFalse(fourteenTabs.alwaysShowsCloseButton)
    }

    func testOverflowTabCountClampsToMinWidthAndEnablesScroll() {
        let metrics = ReaderTabBarLayout.compute(containerWidth: 980, tabCount: 20)
        XCTAssertEqual(metrics.tabWidth, ReaderTabBarLayout.defaultMinTabWidth)
        XCTAssertTrue(metrics.needsScroll)
        XCTAssertFalse(metrics.showsIcon)
        XCTAssertFalse(metrics.alwaysShowsCloseButton)
    }

    func testWiderWindowExpandsTabWidthUpToMaxCap() {
        let narrowTen = ReaderTabBarLayout.compute(containerWidth: 980, tabCount: 10)
        let wideTen = ReaderTabBarLayout.compute(containerWidth: 1440, tabCount: 10)
        XCTAssertGreaterThan(wideTen.tabWidth, narrowTen.tabWidth)
        XCTAssertFalse(narrowTen.showsIcon)
        XCTAssertTrue(wideTen.showsIcon)
        XCTAssertFalse(wideTen.needsScroll)

        let wideThree = ReaderTabBarLayout.compute(containerWidth: 1440, tabCount: 3)
        XCTAssertEqual(wideThree.tabWidth, ReaderTabBarLayout.defaultMaxTabWidth)
        XCTAssertFalse(wideThree.needsScroll)
    }
}
#endif
