//
//  PaperScrollView.swift
//  PaperReaderCore
//
//  作用：提供统一的无矩形轨道、可自动隐藏的悬浮滚动容器（PaperScrollView）及纯滑块几何计算（PaperScrollThumbGeometry）。
//  运行：在 SwiftUI 视图中替代默认 ScrollView，底层关闭系统默认指示条（showsIndicators: false）以屏蔽传统 15pt 厚重滚动条轨道，并通过 AppKit enclosingScrollView 监听滚动位置绘制细长圆角胶囊滑块。
//  输入：滚动指示器模式（scrollOnly / interactiveOverlay / hidden）与任意 SwiftUI 子视图内容。
//  输出：不挤压子视图宽度、初始静止与鼠标移开后自动消失的现代悬浮滚动体验。
//  注意事项：滑块更新直接通过 AppKit CALayer 完成，不在滚动过程中写 SwiftUI 状态，确保 LazyVStack 虚拟化、拖拽与悬停互不干扰。
//

import AppKit
import SwiftUI

/// `PaperScrollView` 的滚动指示器行为模式。
public enum PaperScrollIndicatorStyle: Sendable {
    /// 仅在主动滚动时显示极细圆角滑块，停止滚动后自动淡出；完全不拦截点击与悬停（适合侧边栏等窄面板）。
    case scrollOnly
    /// 滚动时显示细长圆角滑块，显示期间支持鼠标悬停微扩与拖拽定位；停止滚动或鼠标移开后自动淡出。
    case interactiveOverlay
    /// 完全隐藏滚动指示器，仅保留滚轮与触控板滚动。
    case hidden
}

/// 纯几何结果：描述自定义悬浮滚动滑块的可见性与纵向位置/尺寸。
public struct PaperScrollThumbMetrics: Equatable, Sendable {
    public let isScrollable: Bool
    public let thumbY: CGFloat
    public let thumbHeight: CGFloat

    public static let hidden = PaperScrollThumbMetrics(
        isScrollable: false,
        thumbY: 0,
        thumbHeight: 0
    )

    public init(isScrollable: Bool, thumbY: CGFloat, thumbHeight: CGFloat) {
        self.isScrollable = isScrollable
        self.thumbY = thumbY
        self.thumbHeight = thumbHeight
    }
}

/// 纯几何计算器：负责把 `NSScrollView` 文档尺寸、视口尺寸与偏移映射为悬浮滑块坐标与拖拽目标偏移。
public enum PaperScrollThumbGeometry {
    public static let defaultVerticalInset: CGFloat = 4
    public static let defaultMinThumbHeight: CGFloat = 24

    public static func compute(
        contentHeight: CGFloat,
        viewportHeight: CGFloat,
        originY: CGFloat,
        isFlipped: Bool,
        verticalInset: CGFloat = defaultVerticalInset,
        minThumbHeight: CGFloat = defaultMinThumbHeight
    ) -> PaperScrollThumbMetrics {
        let maxOffset = contentHeight - viewportHeight
        guard maxOffset > 1, viewportHeight > verticalInset * 2 + 4 else {
            return .hidden
        }

        let trackHeight = viewportHeight - verticalInset * 2
        let rawHeight = max(minThumbHeight, trackHeight * (viewportHeight / contentHeight))
        let baseHeight = min(trackHeight, rawHeight)

        let offsetFromTop = isFlipped ? originY : (maxOffset - originY)
        let overscrollTop = max(0, -offsetFromTop)
        let overscrollBottom = max(0, offsetFromTop - maxOffset)
        let overscroll = overscrollTop + overscrollBottom
        let minCompressedHeight: CGFloat = min(14, baseHeight)
        let compressedHeight = max(
            minCompressedHeight,
            baseHeight - min(overscroll * 0.5, max(0, baseHeight - minCompressedHeight))
        )

        let scrollableTrack = max(0, trackHeight - compressedHeight)
        let fraction = min(max(offsetFromTop / maxOffset, 0), 1)
        let thumbY: CGFloat
        if overscrollBottom > 0 {
            thumbY = verticalInset + scrollableTrack
        } else if overscrollTop > 0 {
            thumbY = verticalInset
        } else {
            thumbY = verticalInset + fraction * scrollableTrack
        }

        return PaperScrollThumbMetrics(
            isScrollable: true,
            thumbY: thumbY,
            thumbHeight: compressedHeight
        )
    }

    /// 根据拖拽后的滑块顶部 Y 坐标反推 `NSClipView.bounds.origin.y`。
    public static func targetOriginY(
        forThumbTop thumbTop: CGFloat,
        thumbHeight: CGFloat,
        contentHeight: CGFloat,
        viewportHeight: CGFloat,
        isFlipped: Bool,
        verticalInset: CGFloat = defaultVerticalInset
    ) -> CGFloat {
        let maxOffset = max(0, contentHeight - viewportHeight)
        guard maxOffset > 0 else {
            return 0
        }

        let trackHeight = max(0, viewportHeight - verticalInset * 2)
        let scrollableTrack = max(1, trackHeight - thumbHeight)
        let clampedTop = min(max(thumbTop - verticalInset, 0), scrollableTrack)
        let fraction = min(max(clampedTop / scrollableTrack, 0), 1)
        let offsetFromTop = fraction * maxOffset

        return isFlipped ? offsetFromTop : (maxOffset - offsetFromTop)
    }
}

/// 统一的无矩形轨道、鼠标移开后自动消失的垂直滚动容器。
public struct PaperScrollView<Content: View>: View {
    @StateObject private var controller = PaperScrollIndicatorController()
    @Environment(\.colorScheme) private var colorScheme

    private let indicatorStyle: PaperScrollIndicatorStyle
    private let content: Content

    public init(
        indicatorStyle: PaperScrollIndicatorStyle = .interactiveOverlay,
        @ViewBuilder content: () -> Content
    ) {
        self.indicatorStyle = indicatorStyle
        self.content = content()
    }

    public var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            content
                .background {
                    PaperScrollBridgeRepresentable(controller: controller)
                }
        }
        .overlay(alignment: .trailing) {
            if indicatorStyle != .hidden {
                PaperScrollIndicatorRepresentable(
                    controller: controller,
                    style: indicatorStyle,
                    colorScheme: colorScheme
                )
                .frame(width: indicatorStyle == .interactiveOverlay ? 14 : 10)
                .frame(maxHeight: .infinity)
                .allowsHitTesting(indicatorStyle == .interactiveOverlay)
            }
        }
    }
}

// MARK: - AppKit 滚动监听与悬浮滑块绘制

@MainActor
private final class PaperScrollIndicatorController: ObservableObject {
    weak var scrollView: NSScrollView?
    weak var indicatorView: PaperOverlayScrollIndicatorView?

    private var boundsObserver: NSObjectProtocol?
    private var frameObserver: NSObjectProtocol?
    private var hasSeededGeometry = false
    private var lastOriginY: CGFloat = 0
    private var lastViewportSize: CGSize = .zero

    func attach(to bridgeView: NSView) {
        guard let enclosing = bridgeView.enclosingScrollView else {
            return
        }
        if scrollView === enclosing {
            sync(allowFlash: false)
            return
        }

        detach()
        scrollView = enclosing
        enclosing.contentView.postsBoundsChangedNotifications = true
        enclosing.documentView?.postsFrameChangedNotifications = true

        boundsObserver = NotificationCenter.default.addObserver(
            forName: NSView.boundsDidChangeNotification,
            object: enclosing.contentView,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.sync(allowFlash: true)
            }
        }

        if let documentView = enclosing.documentView {
            frameObserver = NotificationCenter.default.addObserver(
                forName: NSView.frameDidChangeNotification,
                object: documentView,
                queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.sync(allowFlash: false)
                }
            }
        }

        sync(allowFlash: false)
    }

    func detach() {
        if let boundsObserver {
            NotificationCenter.default.removeObserver(boundsObserver)
        }
        if let frameObserver {
            NotificationCenter.default.removeObserver(frameObserver)
        }
        boundsObserver = nil
        frameObserver = nil
        scrollView = nil
    }

    func sync(allowFlash: Bool) {
        guard let scrollView else {
            indicatorView?.update(metrics: .hidden, shouldFlash: false)
            return
        }

        let clipBounds = scrollView.contentView.bounds
        let contentHeight = scrollView.documentView?.frame.height ?? 0
        let isFlipped = scrollView.documentView?.isFlipped ?? true
        let metrics = PaperScrollThumbGeometry.compute(
            contentHeight: contentHeight,
            viewportHeight: clipBounds.height,
            originY: clipBounds.origin.y,
            isFlipped: isFlipped
        )

        let didViewportSizeChange = abs(clipBounds.width - lastViewportSize.width) > 0.5
            || abs(clipBounds.height - lastViewportSize.height) > 0.5
        let didScrollVertically = abs(clipBounds.origin.y - lastOriginY) > 0.5
        let shouldFlash = hasSeededGeometry
            && allowFlash
            && didScrollVertically
            && !didViewportSizeChange

        hasSeededGeometry = true
        lastOriginY = clipBounds.origin.y
        lastViewportSize = clipBounds.size

        indicatorView?.update(metrics: metrics, shouldFlash: shouldFlash)
    }
}

private struct PaperScrollBridgeRepresentable: NSViewRepresentable {
    let controller: PaperScrollIndicatorController

    final class Coordinator {
        weak var controller: PaperScrollIndicatorController?
    }

    func makeCoordinator() -> Coordinator {
        let coordinator = Coordinator()
        coordinator.controller = controller
        return coordinator
    }

    func makeNSView(context: Context) -> NSView {
        let view = NSView(frame: .zero)
        view.setAccessibilityHidden(true)
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        context.coordinator.controller = controller
        DispatchQueue.main.async { [weak controller, weak nsView] in
            guard let controller, let nsView else { return }
            controller.attach(to: nsView)
        }
    }

    static func dismantleNSView(_ nsView: NSView, coordinator: Coordinator) {
        coordinator.controller?.detach()
    }
}

private struct PaperScrollIndicatorRepresentable: NSViewRepresentable {
    let controller: PaperScrollIndicatorController
    let style: PaperScrollIndicatorStyle
    let colorScheme: ColorScheme

    func makeNSView(context: Context) -> PaperOverlayScrollIndicatorView {
        let view = PaperOverlayScrollIndicatorView(frame: .zero)
        view.controller = controller
        view.style = style
        view.colorScheme = colorScheme
        controller.indicatorView = view
        return view
    }

    func updateNSView(_ nsView: PaperOverlayScrollIndicatorView, context: Context) {
        nsView.controller = controller
        nsView.style = style
        nsView.colorScheme = colorScheme
        controller.indicatorView = nsView
        controller.sync(allowFlash: false)
    }

    static func dismantleNSView(_ nsView: PaperOverlayScrollIndicatorView, coordinator: ()) {
        nsView.prepareForTeardown()
    }
}

@MainActor
private final class PaperOverlayScrollIndicatorView: NSView {
    weak var controller: PaperScrollIndicatorController?
    var style: PaperScrollIndicatorStyle = .interactiveOverlay {
        didSet {
            if oldValue != style {
                if style != .interactiveOverlay {
                    isHoveringThumb = false
                    isDragging = false
                }
                updateThumbAppearance(animated: false)
                updateThumbFrame()
            }
        }
    }
    var colorScheme: ColorScheme = .dark {
        didSet {
            if oldValue != colorScheme {
                updateThumbAppearance(animated: false)
            }
        }
    }

    private var metrics: PaperScrollThumbMetrics = .hidden
    private let thumbLayer = CALayer()
    private var trackingArea: NSTrackingArea?
    private var fadeWorkItem: DispatchWorkItem?
    private var targetAlpha: CGFloat = 0
    private var isHoveringThumb = false
    private var isDragging = false
    private var dragStartLocalY: CGFloat = 0
    private var dragStartThumbY: CGFloat = 0

    override var isFlipped: Bool { true }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.masksToBounds = false
        layer?.addSublayer(thumbLayer)
        alphaValue = 0
        setAccessibilityHidden(true)
        updateThumbAppearance(animated: false)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func prepareForTeardown() {
        fadeWorkItem?.cancel()
        fadeWorkItem = nil
        isDragging = false
        isHoveringThumb = false
        if controller?.indicatorView === self {
            controller?.indicatorView = nil
        }
    }

    func update(metrics: PaperScrollThumbMetrics, shouldFlash: Bool) {
        self.metrics = metrics
        guard metrics.isScrollable, style != .hidden else {
            hideImmediately()
            return
        }

        updateThumbFrame()
        if shouldFlash {
            showAndScheduleFade()
        }
    }

    override func layout() {
        super.layout()
        updateThumbFrame()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateThumbAppearance(animated: false)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingArea {
            removeTrackingArea(trackingArea)
        }
        guard style == .interactiveOverlay else {
            trackingArea = nil
            return
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .mouseMoved, .activeInKeyWindow, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingArea = area
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard style == .interactiveOverlay,
              metrics.isScrollable,
              (targetAlpha > 0.01 || alphaValue > 0.05 || isDragging) else {
            return nil
        }
        let local = convert(point, from: superview)
        return thumbHitRect.contains(local) ? self : nil
    }

    override func scrollWheel(with event: NSEvent) {
        controller?.scrollView?.scrollWheel(with: event)
    }

    override func mouseMoved(with event: NSEvent) {
        guard style == .interactiveOverlay, metrics.isScrollable else {
            return
        }
        let local = convert(event.locationInWindow, from: nil)
        let isInside = thumbHitRect.contains(local)
        let canEngage = targetAlpha > 0.01 || alphaValue > 0.05 || isHoveringThumb
        setHovering(canEngage && isInside)
    }

    override func mouseExited(with event: NSEvent) {
        guard !isDragging else { return }
        setHovering(false)
    }

    override func mouseDown(with event: NSEvent) {
        guard style == .interactiveOverlay, metrics.isScrollable else {
            super.mouseDown(with: event)
            return
        }
        let local = convert(event.locationInWindow, from: nil)
        guard thumbHitRect.contains(local) else {
            super.mouseDown(with: event)
            return
        }
        fadeWorkItem?.cancel()
        isDragging = true
        dragStartLocalY = local.y
        dragStartThumbY = metrics.thumbY
        updateThumbFrame()
        updateThumbAppearance(animated: true)
    }

    override func mouseDragged(with event: NSEvent) {
        guard isDragging, let scrollView = controller?.scrollView else {
            return
        }
        let local = convert(event.locationInWindow, from: nil)
        let deltaY = local.y - dragStartLocalY
        let clipBounds = scrollView.contentView.bounds
        let contentHeight = scrollView.documentView?.frame.height ?? 0
        let isFlipped = scrollView.documentView?.isFlipped ?? true

        let targetY = PaperScrollThumbGeometry.targetOriginY(
            forThumbTop: dragStartThumbY + deltaY,
            thumbHeight: metrics.thumbHeight,
            contentHeight: contentHeight,
            viewportHeight: clipBounds.height,
            isFlipped: isFlipped
        )
        scrollView.contentView.scroll(to: NSPoint(x: clipBounds.origin.x, y: targetY))
        scrollView.reflectScrolledClipView(scrollView.contentView)
    }

    override func mouseUp(with event: NSEvent) {
        guard isDragging else { return }
        isDragging = false
        let local = convert(event.locationInWindow, from: nil)
        let isStillHovering = thumbHitRect.contains(local)
        isHoveringThumb = isStillHovering
        updateThumbFrame()
        updateThumbAppearance(animated: true)
        if !isStillHovering {
            scheduleFade(delay: 0.22)
        }
    }

    // MARK: - 内部渲染与计时

    private var activeThumbWidth: CGFloat {
        switch style {
        case .hidden:
            return 0
        case .scrollOnly:
            return 3.5
        case .interactiveOverlay:
            return (isHoveringThumb || isDragging) ? 6.0 : 4.0
        }
    }

    private var thumbHitRect: CGRect {
        guard metrics.isScrollable else { return .zero }
        return CGRect(
            x: 0,
            y: max(0, metrics.thumbY - 6),
            width: bounds.width,
            height: min(bounds.height, metrics.thumbHeight + 12)
        )
    }

    private func setHovering(_ hovering: Bool) {
        guard hovering != isHoveringThumb else { return }
        isHoveringThumb = hovering
        updateThumbFrame()
        updateThumbAppearance(animated: true)
        if hovering {
            fadeWorkItem?.cancel()
            setAlpha(1, duration: 0.10)
        } else if !isDragging {
            scheduleFade(delay: 0.22)
        }
    }

    private func updateThumbFrame() {
        guard metrics.isScrollable, bounds.width > 0 else { return }
        let width = activeThumbWidth
        let trailingInset: CGFloat = style == .scrollOnly ? 2.5 : 3.0
        let x = max(0, bounds.width - width - trailingInset)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        thumbLayer.frame = CGRect(x: x, y: metrics.thumbY, width: width, height: metrics.thumbHeight)
        thumbLayer.cornerRadius = width / 2
        CATransaction.commit()
    }

    private func updateThumbAppearance(animated: Bool) {
        let isEmphasized = isHoveringThumb || isDragging
        let baseColor: NSColor = colorScheme == .dark
            ? NSColor.white.withAlphaComponent(isEmphasized ? 0.50 : 0.30)
            : NSColor.black.withAlphaComponent(isEmphasized ? 0.42 : 0.24)

        if animated && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            thumbLayer.backgroundColor = baseColor.cgColor
        } else {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            thumbLayer.backgroundColor = baseColor.cgColor
            CATransaction.commit()
        }
    }

    private func showAndScheduleFade() {
        fadeWorkItem?.cancel()
        setAlpha(1, duration: 0.12)
        if !isHoveringThumb && !isDragging {
            let delay: TimeInterval = style == .scrollOnly ? 0.65 : 0.80
            scheduleFade(delay: delay)
        }
    }

    private func scheduleFade(delay: TimeInterval) {
        fadeWorkItem?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            if self.isDragging { return }
            if self.isHoveringThumb && self.isCursorActuallyInsideThumb() {
                return
            }
            self.isHoveringThumb = false
            self.updateThumbFrame()
            self.updateThumbAppearance(animated: true)
            self.setAlpha(0, duration: 0.28)
        }
        fadeWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    private func isCursorActuallyInsideThumb() -> Bool {
        guard let window else { return false }
        let pointInWindow = window.mouseLocationOutsideOfEventStream
        let local = convert(pointInWindow, from: nil)
        return bounds.contains(local) && thumbHitRect.contains(local)
    }

    private func hideImmediately() {
        fadeWorkItem?.cancel()
        isDragging = false
        isHoveringThumb = false
        targetAlpha = 0
        alphaValue = 0
    }

    private func setAlpha(_ alpha: CGFloat, duration: TimeInterval) {
        targetAlpha = alpha
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion || duration <= 0 {
            alphaValue = alpha
            return
        }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = duration
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            self.animator().alphaValue = alpha
        }
    }
}
