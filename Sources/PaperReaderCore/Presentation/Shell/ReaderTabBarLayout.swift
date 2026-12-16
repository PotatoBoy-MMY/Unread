//
//  ReaderTabBarLayout.swift
//  PaperReaderCore
//
//  作用：提供阅读器顶部标签栏的浏览器式自适应宽度计算模型，在标签数量增多时于固定容器宽度内等比缩小单个标签宽度，并在触及最小可读宽度后切换为横向滚动。
//  运行：由 RootView 的 readerTabBar 与 ReaderTabPill 在布局渲染时调用，同时作为纯几何模型被单元测试与冒烟测试验证。
//  输入：标签栏可用容器宽度 containerWidth、已打开标签页数量 tabCount，以及可选的最大/最小标签宽度、间距和水平内边距参数。
//  输出：ReaderTabBarMetrics，包含单个标签宽度、间距、内边距、是否需要横向滚动，以及图标和常驻关闭按钮的显示策略。
//  注意事项：非自适应缩放分支对计算宽度向下取整，避免多个标签页累加亚像素进位导致溢出容器；本文件为纯计算逻辑，不依赖 AppKit 状态或具体视图层级。
//

import CoreGraphics
import Foundation

public struct ReaderTabBarMetrics: Equatable, Sendable {
    public let tabWidth: CGFloat
    public let spacing: CGFloat
    public let horizontalPadding: CGFloat
    public let needsScroll: Bool
    public let showsIcon: Bool
    public let alwaysShowsCloseButton: Bool

    public init(
        tabWidth: CGFloat,
        spacing: CGFloat,
        horizontalPadding: CGFloat,
        needsScroll: Bool,
        showsIcon: Bool,
        alwaysShowsCloseButton: Bool
    ) {
        self.tabWidth = tabWidth
        self.spacing = spacing
        self.horizontalPadding = horizontalPadding
        self.needsScroll = needsScroll
        self.showsIcon = showsIcon
        self.alwaysShowsCloseButton = alwaysShowsCloseButton
    }
}

public enum ReaderTabBarLayout {
    public static let defaultMaxTabWidth: CGFloat = 224
    public static let defaultMinTabWidth: CGFloat = 56
    public static let defaultSpacing: CGFloat = 6
    public static let defaultHorizontalPadding: CGFloat = 12
    public static let iconVisibilityThreshold: CGFloat = 104
    public static let alwaysShowCloseButtonThreshold: CGFloat = 84
    public static let barHeight: CGFloat = 36
    public static let pillHeight: CGFloat = 24

    public static func compute(
        containerWidth: CGFloat,
        tabCount: Int,
        maxTabWidth: CGFloat = defaultMaxTabWidth,
        minTabWidth: CGFloat = defaultMinTabWidth,
        spacing: CGFloat = defaultSpacing,
        horizontalPadding: CGFloat = defaultHorizontalPadding
    ) -> ReaderTabBarMetrics {
        let safeMax = max(1, maxTabWidth)
        let safeMin = min(safeMax, max(1, minTabWidth))
        let safeSpacing = max(0, spacing)
        let safePadding = max(0, horizontalPadding)

        guard tabCount > 0 else {
            return ReaderTabBarMetrics(
                tabWidth: 0,
                spacing: safeSpacing,
                horizontalPadding: safePadding,
                needsScroll: false,
                showsIcon: true,
                alwaysShowsCloseButton: true
            )
        }

        guard containerWidth.isFinite, containerWidth > 0 else {
            return ReaderTabBarMetrics(
                tabWidth: safeMax,
                spacing: safeSpacing,
                horizontalPadding: safePadding,
                needsScroll: false,
                showsIcon: safeMax >= iconVisibilityThreshold,
                alwaysShowsCloseButton: safeMax >= alwaysShowCloseButtonThreshold
            )
        }

        let usableWidth = max(0, containerWidth - safePadding * 2)
        let totalSpacing = CGFloat(max(0, tabCount - 1)) * safeSpacing
        let rawWidth = (usableWidth - totalSpacing) / CGFloat(tabCount)

        let tabWidth: CGFloat
        let needsScroll: Bool

        if rawWidth >= safeMax {
            tabWidth = safeMax
            needsScroll = false
        } else if rawWidth >= safeMin {
            tabWidth = max(safeMin, floor(rawWidth))
            needsScroll = false
        } else {
            tabWidth = safeMin
            needsScroll = true
        }

        return ReaderTabBarMetrics(
            tabWidth: tabWidth,
            spacing: safeSpacing,
            horizontalPadding: safePadding,
            needsScroll: needsScroll,
            showsIcon: tabWidth >= iconVisibilityThreshold,
            alwaysShowsCloseButton: tabWidth >= alwaysShowCloseButtonThreshold
        )
    }
}
