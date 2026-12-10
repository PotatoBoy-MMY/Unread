//
//  ImmersivePDFScrollbar.swift
//  PaperReaderCore
//
//  作用：提供阅读器沉浸模式下的纯几何滚动条计算、方向判定，以及浅色 PDFKit 模式使用的可悬停/拖拽无轨道悬浮滚动条与控制器。
//  运行：由 KeyboardWheelPDFView 持有 ImmersivePDFScrollbarController，在进入/退出沉浸模式时动态接管内部 NSScrollView 的原生滚动条显示。
//  输入：沉浸模式开关状态、PDFView 内部 NSScrollView 的文档尺寸/视口尺寸/滚动偏移，以及鼠标悬停、拖拽与滚轮增量。
//  输出：隐藏边缘常驻厚重滚动条，在用户上下滑动时仅显示右侧滑块、左右滑动时仅显示下侧滑块，并在充足延迟后淡出，支持鼠标移入捕获与拖拽定位。
//  注意事项：通过替换为透明且禁点透的 HiddenOverlayScroller 保留原生双向滚轮/触控板滚动与弹性回弹能力；全部 UI 状态更新限定在 @MainActor 执行。
//

import AppKit
import Foundation

/// 沉浸模式下悬浮滚动条的轴向。
public enum ImmersivePDFScrollAxis: Sendable {
    case vertical
    case horizontal
}

/// 沉浸模式悬浮滚动条的显示、保持与淡出时序常量。
public enum ImmersivePDFScrollTiming {
    /// 滚动停止后保持可见再开始淡出的延迟（秒），预留足够时间供鼠标移入边缘抓握。
    public static let idleHideDelay: TimeInterval = 1.6
    /// 鼠标移出可见滚动条区域后的延迟淡出时间（秒）。
    public static let hoverExitHideDelay: TimeInterval = 0.65
    /// 拖拽松手且鼠标已离开滚动条区域后的延迟淡出时间（秒）。
    public static let dragEndHideDelay: TimeInterval = 0.85
    /// 滑块淡入动画时长（秒）。
    public static let fadeInDuration: TimeInterval = 0.12
    /// 滑块淡出动画时长（秒）。
    public static let fadeOutDuration: TimeInterval = 0.32
    /// 判定某轴确实发生有效滑动的最小位移阈值（点 / 像素）。
    public static let scrollDeltaThreshold: CGFloat = 0.5
    /// 判定斜向滑动时次轴也应协同显示的比例阈值（次轴 >= 主轴 * 0.35）。
    public static let axisDominanceRatio: CGFloat = 0.35
}

/// 单轴悬浮滚动条的纯几何滑块结果。
public struct ImmersivePDFScrollThumbMetrics: Equatable, Sendable {
    public let isScrollable: Bool
    public let thumbStart: CGFloat
    public let thumbLength: CGFloat

    public static let hidden = ImmersivePDFScrollThumbMetrics(
        isScrollable: false,
        thumbStart: 0,
        thumbLength: 0
    )

    public init(isScrollable: Bool, thumbStart: CGFloat, thumbLength: CGFloat) {
        self.isScrollable = isScrollable
        self.thumbStart = thumbStart
        self.thumbLength = thumbLength
    }
}

/// 滑动时按方向与可滚动性计算出的两轴激活结果。
public struct ImmersivePDFScrollActiveAxes: Equatable, Sendable {
    public let vertical: Bool
    public let horizontal: Bool

    public init(vertical: Bool, horizontal: Bool) {
        self.vertical = vertical
        self.horizontal = horizontal
    }

    /// 根据当前两轴滚动增量与可滚动能力判定应当显示哪侧滚动条。
    public static func detect(
        deltaX: CGFloat,
        deltaY: CGFloat,
        canScrollVertical: Bool,
        canScrollHorizontal: Bool,
        threshold: CGFloat = ImmersivePDFScrollTiming.scrollDeltaThreshold,
        dominanceRatio: CGFloat = ImmersivePDFScrollTiming.axisDominanceRatio
    ) -> ImmersivePDFScrollActiveAxes {
        let dx = abs(deltaX)
        let dy = abs(deltaY)

        let activeVertical = canScrollVertical
            && dy >= threshold
            && (dx < threshold || dy >= dx * dominanceRatio)
        let activeHorizontal = canScrollHorizontal
            && dx >= threshold
            && (dy < threshold || dx >= dy * dominanceRatio)

        return ImmersivePDFScrollActiveAxes(
            vertical: activeVertical,
            horizontal: activeHorizontal
        )
    }
}

/// 纯几何计算器：统一计算纵/横轴悬浮滑块坐标、拖拽目标偏移及轨道点击定位。
public enum ImmersivePDFScrollGeometry {
    public static let defaultStartInset: CGFloat = 6
    public static let defaultEndInset: CGFloat = 6
    public static let cornerClearanceInset: CGFloat = 16
    public static let defaultMinThumbLength: CGFloat = 32

    public static func compute(
        contentLength: CGFloat,
        viewportLength: CGFloat,
        origin: CGFloat,
        isOriginAtStart: Bool,
        startInset: CGFloat = defaultStartInset,
        endInset: CGFloat = defaultEndInset,
        minThumbLength: CGFloat = defaultMinThumbLength
    ) -> ImmersivePDFScrollThumbMetrics {
        let maxOffset = contentLength - viewportLength
        guard maxOffset > 1, viewportLength > startInset + endInset + 4 else {
            return .hidden
        }

        let trackLength = viewportLength - startInset - endInset
        let rawLength = max(minThumbLength, trackLength * (viewportLength / contentLength))
        let baseLength = min(trackLength, rawLength)

        let offsetFromStart = isOriginAtStart ? origin : (maxOffset - origin)
        let overscrollStart = max(0, -offsetFromStart)
        let overscrollEnd = max(0, offsetFromStart - maxOffset)
        let overscroll = overscrollStart + overscrollEnd
        let minCompressedLength = min(14, baseLength)
        let compressedLength = max(
            minCompressedLength,
            baseLength - min(overscroll * 0.5, max(0, baseLength - minCompressedLength))
        )

        let scrollableTrack = max(0, trackLength - compressedLength)
        let fraction = min(max(offsetFromStart / maxOffset, 0), 1)
        let thumbStart: CGFloat
        if overscrollEnd > 0 {
            thumbStart = startInset + scrollableTrack
        } else if overscrollStart > 0 {
            thumbStart = startInset
        } else {
            thumbStart = startInset + fraction * scrollableTrack
        }

        return ImmersivePDFScrollThumbMetrics(
            isScrollable: true,
            thumbStart: thumbStart,
            thumbLength: compressedLength
        )
    }

    /// 根据拖拽后的滑块起始坐标反推 `NSClipView.bounds.origin`（x 或 y）。
    public static func targetOrigin(
        forThumbStart thumbStart: CGFloat,
        thumbLength: CGFloat,
        contentLength: CGFloat,
        viewportLength: CGFloat,
        isOriginAtStart: Bool,
        startInset: CGFloat = defaultStartInset,
        endInset: CGFloat = defaultEndInset
    ) -> CGFloat {
        let maxOffset = max(0, contentLength - viewportLength)
        guard maxOffset > 0 else {
            return 0
        }

        let trackLength = max(0, viewportLength - startInset - endInset)
        let scrollableTrack = max(1, trackLength - thumbLength)
        let clampedStart = min(max(thumbStart - startInset, 0), scrollableTrack)
        let fraction = min(max(clampedStart / scrollableTrack, 0), 1)
        let offsetFromStart = fraction * maxOffset

        return isOriginAtStart ? offsetFromStart : (maxOffset - offsetFromStart)
    }

    /// 根据用户点击可见轨道的位置计算滑块居中后的目标起始坐标。
    public static func thumbStartForTrackClick(
        at position: CGFloat,
        thumbLength: CGFloat,
        viewportLength: CGFloat,
        startInset: CGFloat = defaultStartInset,
        endInset: CGFloat = defaultEndInset
    ) -> CGFloat {
        let trackLength = max(0, viewportLength - startInset - endInset)
        let maxThumbStart = startInset + max(0, trackLength - thumbLength)
        let centered = position - thumbLength / 2
        return min(max(centered, startInset), maxThumbStart)
    }
}

/// 沉浸模式下替代系统原生 scroller 的透明空实现：保留 NSScrollView 的滚轮/触控板滚动逻辑但不绘制、不拦截点击。
final class HiddenOverlayScroller: NSScroller {
    override class var isCompatibleWithOverlayScrollers: Bool { true }

    override var isOpaque: Bool { false }

    override var alphaValue: CGFloat {
        get { 0 }
        set { super.alphaValue = 0 }
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        configureHiddenState()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        configureHiddenState()
    }

    private func configureHiddenState() {
        scrollerStyle = .overlay
        super.alphaValue = 0
        setAccessibilityHidden(true)
    }

    override func draw(_ dirtyRect: NSRect) {}

    override func drawKnob() {}

    override func drawKnobSlot(in slotRect: NSRect, highlight flag: Bool) {}

    override func hitTest(_ point: NSPoint) -> NSView? {
        nil
    }
}

/// 沉浸模式下挂载在宿主边缘的单轴无轨道悬浮滚动条，支持渐隐中断悬停捕获、轨道点击跳转与精准拖拽。
@MainActor
final class ImmersivePDFOverlayScrollbarView: NSView {
    static let interactiveStripThickness: CGFloat = 18

    let axis: ImmersivePDFScrollAxis
    weak var scrollView: NSScrollView?
    var onDraggingChanged: ((ImmersivePDFScrollAxis, Bool) -> Void)?

    var startInset: CGFloat = ImmersivePDFScrollGeometry.defaultStartInset
    var endInset: CGFloat = ImmersivePDFScrollGeometry.defaultEndInset

    var isImmersiveEnabled = false {
        didSet {
            if !isImmersiveEnabled {
                hideImmediately()
            }
        }
    }

    private(set) var metrics: ImmersivePDFScrollThumbMetrics = .hidden
    private let thumbLayer = CALayer()
    private var trackingArea: NSTrackingArea?
    private var fadeWorkItem: DispatchWorkItem?
    private var animationGeneration: UInt64 = 0
    private var targetAlpha: CGFloat = 0
    private var isFadingOut = false
    private var isHovering = false
    private var isDragging = false
    private var dragStartCoord: CGFloat = 0
    private var dragStartThumbStart: CGFloat = 0

    override var isFlipped: Bool { true }

    init(axis: ImmersivePDFScrollAxis) {
        self.axis = axis
        super.init(frame: .zero)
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

    func update(metrics: ImmersivePDFScrollThumbMetrics, shouldFlash: Bool) {
        self.metrics = metrics
        guard isImmersiveEnabled, metrics.isScrollable else {
            hideImmediately()
            return
        }

        updateThumbFrame()
        if shouldFlash || isHovering || isDragging {
            showAndScheduleFade()
        }
    }

    func flashIfScrollable() {
        guard isImmersiveEnabled, metrics.isScrollable else {
            return
        }
        updateThumbFrame()
        showAndScheduleFade()
    }

    func hideImmediately() {
        fadeWorkItem?.cancel()
        fadeWorkItem = nil
        animationGeneration &+= 1
        let wasDragging = isDragging
        isDragging = false
        isHovering = false
        isFadingOut = false
        targetAlpha = 0
        alphaValue = 0
        layer?.opacity = 0
        updateThumbFrame()
        updateThumbAppearance(animated: false)
        if wasDragging {
            onDraggingChanged?(axis, false)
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
        guard isInteractiveNow else {
            return nil
        }
        let local = convert(point, from: superview)
        return bounds.contains(local) ? self : nil
    }

    override func scrollWheel(with event: NSEvent) {
        scrollView?.scrollWheel(with: event)
    }

    override func mouseEntered(with event: NSEvent) {
        handleHoverEvent(event)
    }

    override func mouseMoved(with event: NSEvent) {
        handleHoverEvent(event)
    }

    override func mouseExited(with event: NSEvent) {
        guard !isDragging else {
            return
        }
        setHovering(false, fadeDelay: ImmersivePDFScrollTiming.hoverExitHideDelay)
    }

    override func mouseDown(with event: NSEvent) {
        guard isInteractiveNow, metrics.isScrollable else {
            super.mouseDown(with: event)
            return
        }

        let local = convert(event.locationInWindow, from: nil)
        guard bounds.contains(local) else {
            super.mouseDown(with: event)
            return
        }

        let coord = axisCoordinate(for: local)
        let thumbHitStart = metrics.thumbStart - 4
        let thumbHitEnd = metrics.thumbStart + metrics.thumbLength + 4

        fadeWorkItem?.cancel()
        isDragging = true
        isHovering = true
        onDraggingChanged?(axis, true)
        setAlpha(1, duration: ImmersivePDFScrollTiming.fadeInDuration)

        if coord >= thumbHitStart && coord <= thumbHitEnd {
            dragStartCoord = coord
            dragStartThumbStart = metrics.thumbStart
        } else {
            let jumpedStart = ImmersivePDFScrollGeometry.thumbStartForTrackClick(
                at: coord,
                thumbLength: metrics.thumbLength,
                viewportLength: viewportLengthInHost,
                startInset: startInset,
                endInset: endInset
            )
            scrollToThumbStart(jumpedStart)
            dragStartCoord = coord
            dragStartThumbStart = jumpedStart
        }

        updateThumbFrame()
        updateThumbAppearance(animated: true)
    }

    override func mouseDragged(with event: NSEvent) {
        guard isDragging else {
            return
        }
        let local = convert(event.locationInWindow, from: nil)
        let coord = axisCoordinate(for: local)
        let delta = coord - dragStartCoord
        scrollToThumbStart(dragStartThumbStart + delta)
    }

    override func mouseUp(with event: NSEvent) {
        guard isDragging else {
            return
        }
        isDragging = false
        onDraggingChanged?(axis, false)

        let local = convert(event.locationInWindow, from: nil)
        let stillInside = bounds.contains(local)
        isHovering = stillInside
        updateThumbFrame()
        updateThumbAppearance(animated: true)

        if stillInside {
            fadeWorkItem?.cancel()
            setAlpha(1, duration: ImmersivePDFScrollTiming.fadeInDuration)
        } else {
            scheduleFade(delay: ImmersivePDFScrollTiming.dragEndHideDelay)
        }
    }

    // MARK: - 内部渲染、命中与计时

    private var isInteractiveNow: Bool {
        guard isImmersiveEnabled, metrics.isScrollable else {
            return false
        }
        if isDragging || targetAlpha > 0.01 || alphaValue > 0.05 {
            return true
        }
        if isFadingOut {
            let presentationOpacity = CGFloat(layer?.presentation()?.opacity ?? 0)
            return presentationOpacity > 0.04
        }
        return false
    }

    private var viewportLengthInHost: CGFloat {
        switch axis {
        case .vertical:
            return bounds.height
        case .horizontal:
            return bounds.width
        }
    }

    private func axisCoordinate(for localPoint: NSPoint) -> CGFloat {
        switch axis {
        case .vertical:
            return localPoint.y
        case .horizontal:
            return localPoint.x
        }
    }

    private func handleHoverEvent(_ event: NSEvent) {
        guard isInteractiveNow else {
            setHovering(false, fadeDelay: 0)
            return
        }
        let local = convert(event.locationInWindow, from: nil)
        let inside = bounds.contains(local)
        setHovering(inside, fadeDelay: ImmersivePDFScrollTiming.hoverExitHideDelay)
    }

    private func setHovering(_ hovering: Bool, fadeDelay: TimeInterval) {
        guard hovering != isHovering else {
            if hovering {
                fadeWorkItem?.cancel()
                if targetAlpha < 1 || isFadingOut {
                    setAlpha(1, duration: ImmersivePDFScrollTiming.fadeInDuration)
                }
            }
            return
        }

        isHovering = hovering
        updateThumbFrame()
        updateThumbAppearance(animated: true)

        if hovering {
            fadeWorkItem?.cancel()
            setAlpha(1, duration: ImmersivePDFScrollTiming.fadeInDuration)
        } else if !isDragging && fadeDelay > 0 {
            scheduleFade(delay: fadeDelay)
        }
    }

    private func scrollToThumbStart(_ proposedThumbStart: CGFloat) {
        guard let scrollView else {
            return
        }
        let clipView = scrollView.contentView
        let clipBounds = clipView.bounds
        let documentFrame = scrollView.documentView?.frame ?? .zero

        var proposedBounds = clipBounds
        switch axis {
        case .vertical:
            let isFlipped = scrollView.documentView?.isFlipped ?? true
            proposedBounds.origin.y = ImmersivePDFScrollGeometry.targetOrigin(
                forThumbStart: proposedThumbStart,
                thumbLength: metrics.thumbLength,
                contentLength: documentFrame.height,
                viewportLength: clipBounds.height,
                isOriginAtStart: isFlipped,
                startInset: startInset,
                endInset: endInset
            )
        case .horizontal:
            proposedBounds.origin.x = ImmersivePDFScrollGeometry.targetOrigin(
                forThumbStart: proposedThumbStart,
                thumbLength: metrics.thumbLength,
                contentLength: documentFrame.width,
                viewportLength: clipBounds.width,
                isOriginAtStart: true,
                startInset: startInset,
                endInset: endInset
            )
        }

        let constrained = clipView.constrainBoundsRect(proposedBounds)
        clipView.scroll(to: constrained.origin)
        scrollView.reflectScrolledClipView(clipView)
    }

    private var activeThumbThickness: CGFloat {
        (isHovering || isDragging) ? 8.0 : 5.0
    }

    private var activeEdgeInset: CGFloat {
        (isHovering || isDragging) ? 3.0 : 3.5
    }

    private func updateThumbFrame() {
        guard metrics.isScrollable, bounds.width > 0, bounds.height > 0 else {
            return
        }

        let thickness = activeThumbThickness
        let edgeInset = activeEdgeInset
        let thumbRect: CGRect
        switch axis {
        case .vertical:
            let x = max(0, bounds.width - thickness - edgeInset)
            thumbRect = CGRect(x: x, y: metrics.thumbStart, width: thickness, height: metrics.thumbLength)
        case .horizontal:
            let y = max(0, bounds.height - thickness - edgeInset)
            thumbRect = CGRect(x: metrics.thumbStart, y: y, width: metrics.thumbLength, height: thickness)
        }

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        thumbLayer.frame = thumbRect
        thumbLayer.cornerRadius = thickness / 2
        CATransaction.commit()
    }

    private func updateThumbAppearance(animated: Bool) {
        let isEmphasized = isHovering || isDragging
        let isDark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua

        let fillColor: NSColor
        let borderColor: NSColor
        if isDark {
            fillColor = NSColor(srgbRed: 0.894, green: 0.894, blue: 0.906, alpha: isEmphasized ? 0.68 : 0.38)
            borderColor = NSColor.black.withAlphaComponent(isEmphasized ? 0.50 : 0.42)
        } else {
            fillColor = NSColor.black.withAlphaComponent(isEmphasized ? 0.56 : 0.34)
            borderColor = NSColor.white.withAlphaComponent(isEmphasized ? 0.46 : 0.36)
        }

        let applyColors = {
            self.thumbLayer.backgroundColor = fillColor.cgColor
            self.thumbLayer.borderColor = borderColor.cgColor
            self.thumbLayer.borderWidth = 0.5
        }

        if animated && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            applyColors()
        } else {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            applyColors()
            CATransaction.commit()
        }
    }

    private func showAndScheduleFade() {
        fadeWorkItem?.cancel()
        setAlpha(1, duration: ImmersivePDFScrollTiming.fadeInDuration)
        if !isHovering && !isDragging {
            scheduleFade(delay: ImmersivePDFScrollTiming.idleHideDelay)
        }
    }

    private func scheduleFade(delay: TimeInterval) {
        fadeWorkItem?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self else {
                return
            }
            if self.isDragging {
                return
            }
            if self.isHovering && self.isCursorActuallyInside() {
                return
            }
            self.isHovering = false
            self.updateThumbFrame()
            self.updateThumbAppearance(animated: true)
            self.setAlpha(0, duration: ImmersivePDFScrollTiming.fadeOutDuration)
        }
        fadeWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    private func isCursorActuallyInside() -> Bool {
        guard let window else {
            return false
        }
        let pointInWindow = window.mouseLocationOutsideOfEventStream
        let local = convert(pointInWindow, from: nil)
        return bounds.contains(local)
    }

    private func setAlpha(_ alpha: CGFloat, duration: TimeInterval) {
        animationGeneration &+= 1
        let generation = animationGeneration
        targetAlpha = alpha
        isFadingOut = alpha <= 0.01

        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion || duration <= 0 {
            isFadingOut = false
            alphaValue = alpha
            layer?.opacity = Float(alpha)
            return
        }

        NSAnimationContext.runAnimationGroup({ context in
            context.duration = duration
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            self.animator().alphaValue = alpha
        }, completionHandler: { [weak self] in
            Task { @MainActor [weak self] in
                guard let self, self.animationGeneration == generation else {
                    return
                }
                self.isFadingOut = false
            }
        })
    }
}

/// 沉浸模式浅色 PDFView 悬浮滚动条控制器：接管内部 NSScrollView 样式并协调两轴定向显示与拖拽。
@MainActor
public final class ImmersivePDFScrollbarController {
    private weak var hostView: NSView?
    private weak var attachedScrollView: NSScrollView?
    private weak var observedDocumentView: NSView?

    private var originalVerticalScroller: NSScroller?
    private var originalHorizontalScroller: NSScroller?
    private var originalScrollerStyle: NSScroller.Style?
    private var originalAutohidesScrollers: Bool?
    private var didSwapScrollers = false

    private var boundsObserver: NSObjectProtocol?
    private var clipFrameObserver: NSObjectProtocol?
    private var documentFrameObserver: NSObjectProtocol?
    private var scrollerStyleObserver: NSObjectProtocol?

    private let verticalIndicatorView = ImmersivePDFOverlayScrollbarView(axis: .vertical)
    private let horizontalIndicatorView = ImmersivePDFOverlayScrollbarView(axis: .horizontal)

    private var hasSeededGeometry = false
    private var lastOrigin: CGPoint = .zero
    private var lastViewportSize: CGSize = .zero
    private var lastContentSize: CGSize = .zero
    private var draggingAxis: ImmersivePDFScrollAxis?

    public private(set) var isImmersiveMode = false
    public var isSuppressingFlash = false

    public init(hostView: NSView) {
        self.hostView = hostView
        verticalIndicatorView.onDraggingChanged = { [weak self] axis, isDragging in
            self?.handleDraggingChanged(axis: axis, isDragging: isDragging)
        }
        horizontalIndicatorView.onDraggingChanged = { [weak self] axis, isDragging in
            self?.handleDraggingChanged(axis: axis, isDragging: isDragging)
        }
    }

    public func setImmersiveMode(_ enabled: Bool, scrollView: NSScrollView?) {
        let modeChanged = (isImmersiveMode != enabled)
        isImmersiveMode = enabled
        verticalIndicatorView.isImmersiveEnabled = enabled
        horizontalIndicatorView.isImmersiveEnabled = enabled

        guard enabled else {
            verticalIndicatorView.hideImmediately()
            horizontalIndicatorView.hideImmediately()
            detachAndRestoreScrollView()
            return
        }

        ensureIndicatorsInstalled()
        if let scrollView {
            attachIfNeeded(to: scrollView)
            enforceImmersiveScrollViewStyleIfNeeded(scrollView)
            if modeChanged {
                hasSeededGeometry = false
                sync(allowFlash: false)
            }
        }
        layoutIndicators()
    }

    public func enforceImmersiveScrollViewStyleIfNeeded(_ scrollView: NSScrollView?) {
        guard isImmersiveMode, let scrollView else {
            return
        }
        attachIfNeeded(to: scrollView)

        if !didSwapScrollers {
            if let currentVertical = scrollView.verticalScroller, !(currentVertical is HiddenOverlayScroller) {
                originalVerticalScroller = currentVertical
            }
            if let currentHorizontal = scrollView.horizontalScroller, !(currentHorizontal is HiddenOverlayScroller) {
                originalHorizontalScroller = currentHorizontal
            }
            originalScrollerStyle = scrollView.scrollerStyle
            originalAutohidesScrollers = scrollView.autohidesScrollers
            didSwapScrollers = true
        }

        if scrollView.scrollerStyle != .overlay {
            scrollView.scrollerStyle = .overlay
        }
        if !scrollView.autohidesScrollers {
            scrollView.autohidesScrollers = true
        }
        if !scrollView.hasVerticalScroller {
            scrollView.hasVerticalScroller = true
        }
        if !scrollView.hasHorizontalScroller {
            scrollView.hasHorizontalScroller = true
        }
        if !(scrollView.verticalScroller is HiddenOverlayScroller) {
            scrollView.verticalScroller = HiddenOverlayScroller()
        }
        if !(scrollView.horizontalScroller is HiddenOverlayScroller) {
            scrollView.horizontalScroller = HiddenOverlayScroller()
        }
        ensureObservedDocumentView(for: scrollView)
    }

    public func layoutIndicators() {
        guard let hostView else {
            return
        }

        if isImmersiveMode {
            ensureIndicatorsInstalled()
        }

        let bounds = hostView.bounds
        let stripThickness = ImmersivePDFOverlayScrollbarView.interactiveStripThickness
        guard bounds.width > 0, bounds.height > 0 else {
            verticalIndicatorView.frame = .zero
            horizontalIndicatorView.frame = .zero
            return
        }

        verticalIndicatorView.frame = CGRect(
            x: max(0, bounds.width - stripThickness),
            y: 0,
            width: min(stripThickness, bounds.width),
            height: bounds.height
        )

        let horizontalY: CGFloat = hostView.isFlipped ? max(0, bounds.height - stripThickness) : 0
        horizontalIndicatorView.frame = CGRect(
            x: 0,
            y: horizontalY,
            width: bounds.width,
            height: min(stripThickness, bounds.height)
        )

        if isImmersiveMode {
            hostView.addSubview(verticalIndicatorView, positioned: .above, relativeTo: nil)
            hostView.addSubview(horizontalIndicatorView, positioned: .above, relativeTo: nil)
        }
    }

    public func sync(allowFlash: Bool) {
        guard isImmersiveMode, let scrollView = attachedScrollView else {
            verticalIndicatorView.hideImmediately()
            horizontalIndicatorView.hideImmediately()
            return
        }

        ensureObservedDocumentView(for: scrollView)
        let clipBounds = scrollView.contentView.bounds
        let documentFrame = scrollView.documentView?.frame ?? .zero
        let isVerticalOriginAtStart = scrollView.documentView?.isFlipped ?? true

        let canScrollVertical = (documentFrame.height - clipBounds.height) > 1
        let canScrollHorizontal = (documentFrame.width - clipBounds.width) > 1
        let verticalEndInset = canScrollHorizontal
            ? ImmersivePDFScrollGeometry.cornerClearanceInset
            : ImmersivePDFScrollGeometry.defaultEndInset
        let horizontalEndInset = canScrollVertical
            ? ImmersivePDFScrollGeometry.cornerClearanceInset
            : ImmersivePDFScrollGeometry.defaultEndInset

        verticalIndicatorView.endInset = verticalEndInset
        horizontalIndicatorView.endInset = horizontalEndInset

        let verticalMetrics = ImmersivePDFScrollGeometry.compute(
            contentLength: documentFrame.height,
            viewportLength: clipBounds.height,
            origin: clipBounds.origin.y,
            isOriginAtStart: isVerticalOriginAtStart,
            startInset: ImmersivePDFScrollGeometry.defaultStartInset,
            endInset: verticalEndInset
        )
        let horizontalMetrics = ImmersivePDFScrollGeometry.compute(
            contentLength: documentFrame.width,
            viewportLength: clipBounds.width,
            origin: clipBounds.origin.x,
            isOriginAtStart: true,
            startInset: ImmersivePDFScrollGeometry.defaultStartInset,
            endInset: horizontalEndInset
        )

        let didViewportChange = abs(clipBounds.width - lastViewportSize.width) > 0.5
            || abs(clipBounds.height - lastViewportSize.height) > 0.5
        let didContentChange = abs(documentFrame.width - lastContentSize.width) > 0.5
            || abs(documentFrame.height - lastContentSize.height) > 0.5
        let deltaX = clipBounds.origin.x - lastOrigin.x
        let deltaY = clipBounds.origin.y - lastOrigin.y

        let activeAxes: ImmersivePDFScrollActiveAxes
        if !hasSeededGeometry || !allowFlash || isSuppressingFlash || didViewportChange || didContentChange || draggingAxis != nil {
            activeAxes = ImmersivePDFScrollActiveAxes(vertical: false, horizontal: false)
        } else {
            activeAxes = ImmersivePDFScrollActiveAxes.detect(
                deltaX: deltaX,
                deltaY: deltaY,
                canScrollVertical: verticalMetrics.isScrollable,
                canScrollHorizontal: horizontalMetrics.isScrollable
            )
        }

        hasSeededGeometry = true
        lastOrigin = clipBounds.origin
        lastViewportSize = clipBounds.size
        lastContentSize = documentFrame.size

        verticalIndicatorView.update(metrics: verticalMetrics, shouldFlash: activeAxes.vertical)
        horizontalIndicatorView.update(metrics: horizontalMetrics, shouldFlash: activeAxes.horizontal)
    }

    public func noteScrollWheelInput(deltaX: CGFloat, deltaY: CGFloat, isShiftPressed: Bool) {
        guard isImmersiveMode, !isSuppressingFlash else {
            return
        }
        let effectiveDX: CGFloat
        let effectiveDY: CGFloat
        if isShiftPressed && abs(deltaX) < 0.01 {
            effectiveDX = deltaY
            effectiveDY = 0
        } else {
            effectiveDX = deltaX
            effectiveDY = deltaY
        }

        let activeAxes = ImmersivePDFScrollActiveAxes.detect(
            deltaX: effectiveDX,
            deltaY: effectiveDY,
            canScrollVertical: verticalIndicatorView.metrics.isScrollable,
            canScrollHorizontal: horizontalIndicatorView.metrics.isScrollable
        )
        if activeAxes.vertical {
            verticalIndicatorView.flashIfScrollable()
        }
        if activeAxes.horizontal {
            horizontalIndicatorView.flashIfScrollable()
        }
    }

    public func tearDown() {
        isImmersiveMode = false
        verticalIndicatorView.isImmersiveEnabled = false
        horizontalIndicatorView.isImmersiveEnabled = false
        verticalIndicatorView.hideImmediately()
        horizontalIndicatorView.hideImmediately()
        detachAndRestoreScrollView()
        verticalIndicatorView.removeFromSuperview()
        horizontalIndicatorView.removeFromSuperview()
    }

    static func isOverlayScrollbarView(_ view: NSView) -> Bool {
        view is ImmersivePDFOverlayScrollbarView
    }

    // MARK: - 内部挂载与通知管理

    private func handleDraggingChanged(axis: ImmersivePDFScrollAxis, isDragging: Bool) {
        if isDragging {
            draggingAxis = axis
        } else if draggingAxis == axis {
            draggingAxis = nil
        }
    }

    private func ensureIndicatorsInstalled() {
        guard let hostView else {
            return
        }
        if verticalIndicatorView.superview !== hostView {
            hostView.addSubview(verticalIndicatorView)
        }
        if horizontalIndicatorView.superview !== hostView {
            hostView.addSubview(horizontalIndicatorView)
        }
    }

    private func attachIfNeeded(to scrollView: NSScrollView) {
        if attachedScrollView === scrollView {
            verticalIndicatorView.scrollView = scrollView
            horizontalIndicatorView.scrollView = scrollView
            ensureObservedDocumentView(for: scrollView)
            return
        }

        detachAndRestoreScrollView()
        attachedScrollView = scrollView
        verticalIndicatorView.scrollView = scrollView
        horizontalIndicatorView.scrollView = scrollView

        let clipView = scrollView.contentView
        clipView.postsBoundsChangedNotifications = true
        clipView.postsFrameChangedNotifications = true

        boundsObserver = NotificationCenter.default.addObserver(
            forName: NSView.boundsDidChangeNotification,
            object: clipView,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.sync(allowFlash: true)
            }
        }

        clipFrameObserver = NotificationCenter.default.addObserver(
            forName: NSView.frameDidChangeNotification,
            object: clipView,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.sync(allowFlash: false)
            }
        }

        scrollerStyleObserver = NotificationCenter.default.addObserver(
            forName: NSScroller.preferredScrollerStyleDidChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.enforceImmersiveScrollViewStyleIfNeeded(self.attachedScrollView)
                self.sync(allowFlash: false)
            }
        }

        ensureObservedDocumentView(for: scrollView)
    }

    private func ensureObservedDocumentView(for scrollView: NSScrollView) {
        let documentView = scrollView.documentView
        guard observedDocumentView !== documentView else {
            return
        }
        if let documentFrameObserver {
            NotificationCenter.default.removeObserver(documentFrameObserver)
            self.documentFrameObserver = nil
        }
        observedDocumentView = documentView
        guard let documentView else {
            return
        }
        documentView.postsFrameChangedNotifications = true
        documentFrameObserver = NotificationCenter.default.addObserver(
            forName: NSView.frameDidChangeNotification,
            object: documentView,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.sync(allowFlash: false)
            }
        }
    }

    private func detachAndRestoreScrollView() {
        if let boundsObserver {
            NotificationCenter.default.removeObserver(boundsObserver)
            self.boundsObserver = nil
        }
        if let clipFrameObserver {
            NotificationCenter.default.removeObserver(clipFrameObserver)
            self.clipFrameObserver = nil
        }
        if let documentFrameObserver {
            NotificationCenter.default.removeObserver(documentFrameObserver)
            self.documentFrameObserver = nil
        }
        if let scrollerStyleObserver {
            NotificationCenter.default.removeObserver(scrollerStyleObserver)
            self.scrollerStyleObserver = nil
        }

        if let scrollView = attachedScrollView, didSwapScrollers {
            if let originalVerticalScroller {
                scrollView.verticalScroller = originalVerticalScroller
            } else if scrollView.verticalScroller is HiddenOverlayScroller {
                scrollView.verticalScroller = NSScroller()
            }
            if let originalHorizontalScroller {
                scrollView.horizontalScroller = originalHorizontalScroller
            } else if scrollView.horizontalScroller is HiddenOverlayScroller {
                scrollView.horizontalScroller = NSScroller()
            }
            scrollView.scrollerStyle = originalScrollerStyle ?? NSScroller.preferredScrollerStyle
            if let originalAutohidesScrollers {
                scrollView.autohidesScrollers = originalAutohidesScrollers
            }
        }

        didSwapScrollers = false
        originalVerticalScroller = nil
        originalHorizontalScroller = nil
        originalScrollerStyle = nil
        originalAutohidesScrollers = nil
        observedDocumentView = nil
        attachedScrollView = nil
        verticalIndicatorView.scrollView = nil
        horizontalIndicatorView.scrollView = nil
        hasSeededGeometry = false
        draggingAxis = nil
    }
}
