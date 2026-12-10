// 作用：提供侧边栏的原生玻璃背景、边缘高光和导航行反馈。
// 运行：由 SwiftUI 挂载 AppKit 视觉效果视图，并在外观变化时更新。
// 输入：主题令牌、系统配色、降低透明度设置和交互状态。
// 输出：带模糊、染色、渐变和方向性描边的表面。
// 注意事项：侧边栏需保持背景透明，降低透明度时改用实色。

import AppKit
import SwiftUI

struct VisualEffectBackdropView: NSViewRepresentable {
    let material: NSVisualEffectView.Material
    let blendingMode: NSVisualEffectView.BlendingMode
    @Environment(\.colorScheme) private var colorScheme

    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        configure(view)
        return view
    }

    func updateNSView(_ view: NSVisualEffectView, context: Context) {
        configure(view)
    }

    private func configure(_ view: NSVisualEffectView) {
        view.appearance = NSAppearance(named: colorScheme == .dark ? .darkAqua : .aqua)
        view.material = material
        view.blendingMode = blendingMode
        view.state = .active
    }
}

struct DeepFrostedSidebarBackdrop: View {
    let tokens: ThemeTokens
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        let isDark = colorScheme == .dark

        ZStack {
            if reduceTransparency {
                tokens.sidebarTint
            } else {
                VisualEffectBackdropView(material: isDark ? .hudWindow : .sidebar, blendingMode: .behindWindow)
                tokens.sidebarTint.opacity(isDark ? 0.62 : 0.48)
                LinearGradient(
                    colors: isDark ? [Color.white.opacity(0.06), Color.black.opacity(0.16)]
                        : [Color.white.opacity(0.42), Color.white.opacity(0.12)],
                    startPoint: .top,
                    endPoint: .bottom
                )
            }
        }
        .overlay(alignment: .top) {
            if !reduceTransparency {
                LinearGradient(
                    colors: [Color.white.opacity(isDark ? 0.17 : 0.70), Color.white.opacity(isDark ? 0.04 : 0.26)],
                    startPoint: .leading,
                    endPoint: .trailing
                )
                .frame(height: 1)
            }
        }
        .overlay(alignment: .trailing) {
            if !reduceTransparency {
                LinearGradient(
                    colors: [
                        Color.white.opacity(isDark ? 0.20 : 0.74),
                        isDark ? Color.white.opacity(0.035) : Color.black.opacity(0.08)
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .frame(width: 1)
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

struct LiquidGlassRimStroke<Outline: InsettableShape>: View {
    let shape: Outline
    let base: Color
    var highlightOpacity: Double? = nil
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        shape
            .strokeBorder(
                LinearGradient(
                    stops: [
                        .init(color: .white.opacity(highlightOpacity ?? (colorScheme == .dark ? 0.18 : 0.64)), location: 0),
                        .init(color: base, location: 0.55),
                        .init(color: base.opacity(0.72), location: 1)
                    ],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                ),
                lineWidth: 1
            )
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

struct SidebarGlassRow: ViewModifier {
    let tokens: ThemeTokens
    var isSelected = false
    var isTargeted = false
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @State private var isHovering = false

    func body(content: Content) -> some View {
        let shape = Capsule(style: .continuous)
        let isDark = colorScheme == .dark
        let isActive = isSelected || isTargeted

        content
            .background {
                if isActive || isHovering {
                    if reduceTransparency {
                        shape.fill(tokens.accentSoft.opacity(isActive ? (isHovering ? 0.72 : 0.56) : 0.34))
                    } else {
                        // 用低浓度单色透光叠色替代 .ultraThinMaterial + accentSoft 叠层，保留侧边栏底层透色
                        shape.fill(
                            tokens.accent.opacity(
                                isActive
                                    ? (isHovering ? (isDark ? 0.14 : 0.10) : (isDark ? 0.10 : 0.065))
                                    : (isDark ? 0.055 : 0.04)
                            )
                        )
                    }
                    LiquidGlassRimStroke(
                        shape: shape,
                        base: isActive ? tokens.borderDefault : tokens.borderSubtle,
                        highlightOpacity: isDark ? (isActive ? 0.14 : 0.08) : (isActive ? 0.45 : 0.30)
                    )
                }
            }
            .contentShape(shape)
            .onHover { isHovering = $0 }
            .paperAnimation(PaperMotion.quick, value: isHovering)
            .paperAnimation(PaperMotion.quick, value: isActive)
    }
}
