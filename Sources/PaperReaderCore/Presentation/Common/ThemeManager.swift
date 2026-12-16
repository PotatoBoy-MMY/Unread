// 作用：定义单色主题令牌、外观偏好、阅读纸面配色持久化与共用玻璃按钮样式。
// 运行：由 AppContainer 创建，在 SwiftUI 场景和界面中使用。
// 输入：系统配色、用户外观偏好、阅读背景预设与微调设置及按钮状态。
// 输出：当前首选配色、主题颜色、解析后的阅读纸面配色及按钮交互反馈。
// 注意事项：强调色上的前景统一使用 accentForeground，外观偏好与阅读背景设置存于 UserDefaults。

import Foundation
import SwiftUI

public enum AppAppearanceMode: String, CaseIterable, Sendable {
    case system
    case light
    case dark

    public var displayName: String {
        switch self {
        case .system: return "跟随系统"
        case .light: return "浅色"
        case .dark: return "深色"
        }
    }

    public var systemImage: String {
        switch self {
        case .system: return "circle.lefthalf.filled"
        case .light: return "sun.max"
        case .dark: return "moon"
        }
    }

    public var colorScheme: ColorScheme? {
        switch self {
        case .system: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }

    fileprivate init(colorScheme: ColorScheme?) {
        guard let colorScheme else {
            self = .system
            return
        }
        self = colorScheme == .dark ? .dark : .light
    }
}

public struct ThemeTokens: Sendable {
    public let backgroundPrimary: Color
    public let backgroundSecondary: Color
    public let backgroundElevated: Color
    public let textPrimary: Color
    public let textSecondary: Color
    public let textTertiary: Color
    public let border: Color
    public let accent: Color
    public let accentForeground: Color
    public let accentSoft: Color
    public let accentMuted: Color
    public let sidebarTint: Color
    public let shadow: Color
    public let success: Color
    public let warning: Color
    public let danger: Color
    public let dangerFill: Color
    public let dangerForeground: Color
    public let reasoningAccent: Color

    public static let light = ThemeTokens(
        backgroundPrimary: Color.white,
        backgroundSecondary: Color(red: 0.961, green: 0.961, blue: 0.969),
        backgroundElevated: Color(red: 0.980, green: 0.980, blue: 0.984),
        textPrimary: Color(red: 0.067, green: 0.067, blue: 0.075),
        textSecondary: Color(red: 0.361, green: 0.361, blue: 0.400),
        textTertiary: Color(red: 0.557, green: 0.557, blue: 0.596),
        border: Color.black.opacity(0.14),
        accent: Color(red: 0.078, green: 0.078, blue: 0.086),
        accentForeground: Color.white,
        accentSoft: Color(red: 0.851, green: 0.859, blue: 0.878),
        accentMuted: Color(red: 0.361, green: 0.369, blue: 0.400),
        sidebarTint: Color(red: 0.945, green: 0.953, blue: 0.965),
        shadow: Color.black.opacity(0.08),
        success: Color(red: 0.180, green: 0.520, blue: 0.320),
        warning: Color(red: 0.700, green: 0.460, blue: 0.120),
        danger: Color(red: 0.760, green: 0.220, blue: 0.220),
        dangerFill: Color(red: 0.760, green: 0.220, blue: 0.220),
        dangerForeground: Color.white,
        reasoningAccent: Color(red: 0.140, green: 0.470, blue: 0.960)
    )

    public static let dark = ThemeTokens(
        backgroundPrimary: Color(red: 0.067, green: 0.067, blue: 0.075),
        backgroundSecondary: Color(red: 0.094, green: 0.094, blue: 0.106),
        backgroundElevated: Color(red: 0.125, green: 0.129, blue: 0.149),
        textPrimary: Color(red: 0.961, green: 0.961, blue: 0.969),
        textSecondary: Color(red: 0.608, green: 0.608, blue: 0.639),
        textTertiary: Color(red: 0.424, green: 0.424, blue: 0.459),
        border: Color.white.opacity(0.16),
        accent: Color(red: 0.980, green: 0.980, blue: 0.980),
        accentForeground: Color(red: 0.059, green: 0.059, blue: 0.067),
        accentSoft: Color(red: 0.278, green: 0.278, blue: 0.302),
        accentMuted: Color(red: 0.678, green: 0.678, blue: 0.722),
        sidebarTint: Color(red: 0.082, green: 0.086, blue: 0.102),
        shadow: Color.black.opacity(0.42),
        success: Color(red: 0.450, green: 0.780, blue: 0.560),
        warning: Color(red: 0.900, green: 0.700, blue: 0.360),
        danger: Color(red: 0.920, green: 0.430, blue: 0.420),
        dangerFill: Color(red: 0.780, green: 0.240, blue: 0.245),
        dangerForeground: Color.white,
        reasoningAccent: Color(red: 0.250, green: 0.580, blue: 1.000)
    )

    public static func forColorScheme(_ colorScheme: ColorScheme) -> ThemeTokens {
        colorScheme == .dark ? .dark : .light
    }
}

// MARK: - 描边强度语义化

/// 描边强度档位。替代散落在各视图里的 border.opacity(0.18…0.85) 共 18 种魔法数字。
public enum PaperBorderStrength: Sendable {
    /// 极弱分隔：列表内部分隔线
    case subtle
    /// 默认描边：卡片、输入框、面板边界
    case standard
    /// 强调描边：hover、选中、拖拽落点、焦点
    case strong
}

public extension ThemeTokens {
    /// 弱分隔线颜色（原 border.opacity(0.32)）
    var borderSubtle: Color { border.opacity(0.32) }
    /// 默认描边颜色（原 border.opacity(0.48)）
    var borderDefault: Color { border.opacity(0.48) }
    /// 强调描边颜色（原 border.opacity(0.72)）
    var borderStrong: Color { border.opacity(0.72) }

    func border(_ strength: PaperBorderStrength) -> Color {
        switch strength {
        case .subtle: return borderSubtle
        case .standard: return borderDefault
        case .strong: return borderStrong
        }
    }
}

@MainActor
public final class ThemeManager: ObservableObject {
    private static let appearanceModeKey = "PaperReader.appearanceMode"
    private static let readerAppearanceKey = "PaperReader.readerAppearance"
    private let userDefaults: UserDefaults

    @Published public var preferredColorScheme: ColorScheme? {
        didSet {
            userDefaults.set(appearanceMode.rawValue, forKey: Self.appearanceModeKey)
        }
    }

    @Published public var readerAppearance: ReaderAppearanceSettings {
        didSet {
            let sanitized = readerAppearance.sanitized()
            if sanitized != readerAppearance {
                readerAppearance = sanitized
                return
            }
            persistReaderAppearance(sanitized)
        }
    }

    public var appearanceMode: AppAppearanceMode {
        get { AppAppearanceMode(colorScheme: preferredColorScheme) }
        set { preferredColorScheme = newValue.colorScheme }
    }

    public convenience init(preferredColorScheme: ColorScheme? = nil) {
        self.init(preferredColorScheme: preferredColorScheme, userDefaults: .standard)
    }

    public init(preferredColorScheme: ColorScheme? = nil, userDefaults: UserDefaults) {
        self.userDefaults = userDefaults
        let storedMode = userDefaults.string(forKey: Self.appearanceModeKey)
            .flatMap(AppAppearanceMode.init(rawValue:))
        self.preferredColorScheme = preferredColorScheme ?? storedMode?.colorScheme
        self.readerAppearance = Self.loadReaderAppearance(from: userDefaults)
    }

    public func tokens(for colorScheme: ColorScheme) -> ThemeTokens {
        ThemeTokens.forColorScheme(colorScheme)
    }

    public func resolvedPaperPalette(for colorScheme: ColorScheme) -> ReaderResolvedPaperPalette {
        readerAppearance.resolvedPalette(forDarkAppearance: colorScheme == .dark)
    }

    private func persistReaderAppearance(_ settings: ReaderAppearanceSettings) {
        guard let data = try? JSONEncoder().encode(settings) else {
            return
        }
        userDefaults.set(data, forKey: Self.readerAppearanceKey)
    }

    private static func loadReaderAppearance(from userDefaults: UserDefaults) -> ReaderAppearanceSettings {
        guard let data = userDefaults.data(forKey: readerAppearanceKey),
              let decoded = try? JSONDecoder().decode(ReaderAppearanceSettings.self, from: data) else {
            return .default
        }
        return decoded.sanitized()
    }
}

public extension Color {
    init(readerRGB rgb: ReaderRGBColor) {
        self.init(
            red: Double(rgb.red) / 255.0,
            green: Double(rgb.green) / 255.0,
            blue: Double(rgb.blue) / 255.0
        )
    }
}

public enum PaperButtonProminence: Sendable {
    case primary
    case secondary
    case ghost
    case destructive
}

public struct PaperGlassButtonStyle: ButtonStyle {
    private let prominence: PaperButtonProminence
    private let compact: Bool

    public init(_ prominence: PaperButtonProminence = .secondary, compact: Bool = false) {
        self.prominence = prominence
        self.compact = compact
    }

    public func makeBody(configuration: Configuration) -> some View {
        PaperGlassButton(
            configuration: configuration,
            prominence: prominence,
            compact: compact
        )
    }
}

private struct PaperGlassButton: View {
    let configuration: ButtonStyle.Configuration
    let prominence: PaperButtonProminence
    let compact: Bool

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @State private var isHovering = false

    var body: some View {
        let tokens = ThemeTokens.forColorScheme(colorScheme)
        let shape = Capsule(style: .continuous)

        return configuration.label
            .font(.body.weight(prominence == .primary || prominence == .destructive ? .semibold : .medium))
            .foregroundStyle(foreground(tokens: tokens))
            .padding(.horizontal, compact ? 11 : 15)
            .padding(.vertical, compact ? 6 : 8)
            .frame(minHeight: compact ? 30 : 36)
            .background {
                switch prominence {
                case .primary:
                    shape.fill(tokens.accent)
                    shape.fill(tokens.accentForeground.opacity(configuration.isPressed ? 0.14 : (isHovering ? 0.07 : 0)))
                    LiquidGlassRimStroke(shape: shape, base: Color.black.opacity(0.10), highlightOpacity: 0.26)
                case .secondary:
                    if reduceTransparency {
                        shape.fill(tokens.backgroundSecondary)
                    } else {
                        shape.fill(.ultraThinMaterial)
                    }
                    shape.fill(tokens.accentSoft.opacity(configuration.isPressed ? 0.65 : (isHovering ? 0.48 : 0.32)))
                    LiquidGlassRimStroke(shape: shape, base: tokens.borderDefault)
                case .ghost:
                    shape.fill(tokens.accentSoft.opacity(configuration.isPressed ? 0.44 : (isHovering ? 0.26 : 0)))
                case .destructive:
                    shape.fill(tokens.dangerFill)
                    shape.fill(tokens.dangerForeground.opacity(configuration.isPressed ? 0.14 : (isHovering ? 0.08 : 0)))
                    LiquidGlassRimStroke(shape: shape, base: Color.black.opacity(0.14), highlightOpacity: 0.24)
                }
            }
            .contentShape(shape)
            .shadow(
                color: prominence == .ghost || configuration.isPressed || !isEnabled ? .clear : tokens.shadow.opacity(0.5),
                radius: prominence == .primary || prominence == .destructive ? 6 : 4,
                x: 0,
                y: 2
            )
            .opacity(isEnabled ? 1 : 0.48)
            .scaleEffect(configuration.isPressed ? 0.975 : 1)
            .onHover { isHovering = $0 && isEnabled }
            .paperAnimation(PaperMotion.quick, value: configuration.isPressed)
            .paperAnimation(PaperMotion.quick, value: isHovering)
    }

    private func foreground(tokens: ThemeTokens) -> Color {
        switch prominence {
        case .primary:
            return tokens.accentForeground
        case .secondary:
            return tokens.textPrimary
        case .ghost:
            return tokens.textSecondary
        case .destructive:
            return tokens.dangerForeground
        }
    }
}
