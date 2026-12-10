//
//  ReaderAppearanceSettingsView.swift
//  PaperReaderCore
//
//  作用：提供「阅读背景与护眼」设置页面，采用左栏实时预览与预设选择、右栏无级参数调节的分栏布局，支持 4 种纸面预设、跟随外观、文字对比度/纸面亮度/色温微调以及聚焦阅读带配置。
//  运行：由 SettingsView 导航进入，通过 EnvironmentObject 读取并持久化修改 ThemeManager.readerAppearance。
//  输入：ThemeManager 中的当前纸面配色与聚焦阅读带参数及当前系统配色模式。
//  输出：实时更新阅读预览效果并即时同步到已打开的 PDF 阅读器视图。
//  注意事项：遵循 macOS 13+ 兼容 API 与极简 UI 文案规范；所有滑块采用无级调节，上下压暗强度支持 0%–100%。
//

import SwiftUI

struct ReaderAppearanceSettingsView: View {
    private let onBack: () -> Void
    @State private var hoveredPreset: ReaderPaperThemePreset?
    @EnvironmentObject private var themeManager: ThemeManager
    @Environment(\.colorScheme) private var colorScheme

    init(onBack: @escaping () -> Void) {
        self.onBack = onBack
    }

    var body: some View {
        let tokens = themeManager.tokens(for: colorScheme)
        let palette = themeManager.resolvedPaperPalette(for: colorScheme)
        let settings = themeManager.readerAppearance

        return VStack(alignment: .leading, spacing: 0) {
            SettingsSubpageHeader(title: "阅读背景与护眼", tokens: tokens, onBack: onBack)

            GeometryReader { geometry in
                if geometry.size.width >= 780 && geometry.size.height >= 460 {
                    wideTwoColumnLayout(tokens: tokens, palette: palette, settings: settings)
                        .frame(width: geometry.size.width, height: geometry.size.height, alignment: .top)
                } else {
                    narrowSingleColumnLayout(tokens: tokens, palette: palette, settings: settings)
                        .frame(width: geometry.size.width, height: geometry.size.height, alignment: .top)
                }
            }
        }
        .background(tokens.backgroundPrimary)
    }

    private func wideTwoColumnLayout(
        tokens: ThemeTokens,
        palette: ReaderResolvedPaperPalette,
        settings: ReaderAppearanceSettings
    ) -> some View {
        HStack(spacing: 0) {
            Spacer(minLength: 0)

            HStack(alignment: .top, spacing: PaperSpacing.lg) {
                VStack(alignment: .leading, spacing: PaperSpacing.md) {
                    previewCard(
                        tokens: tokens,
                        palette: palette,
                        settings: settings,
                        expandsPreview: true
                    )
                    presetSelectionCard(tokens: tokens, palette: palette, settings: settings)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)

                PaperScrollView {
                    VStack(alignment: .leading, spacing: PaperSpacing.md) {
                        tuningCard(tokens: tokens, settings: settings)
                        focusBandCard(tokens: tokens, settings: settings)
                    }
                    .padding(.trailing, 2)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            }
            .padding(PaperSpacing.xl)
            .frame(maxWidth: 1180, maxHeight: .infinity, alignment: .top)

            Spacer(minLength: 0)
        }
    }

    private func narrowSingleColumnLayout(
        tokens: ThemeTokens,
        palette: ReaderResolvedPaperPalette,
        settings: ReaderAppearanceSettings
    ) -> some View {
        PaperScrollView {
            PaperContentColumn(maxWidth: 880) {
                VStack(alignment: .leading, spacing: PaperSpacing.md) {
                    previewCard(
                        tokens: tokens,
                        palette: palette,
                        settings: settings,
                        expandsPreview: false
                    )
                    presetSelectionCard(tokens: tokens, palette: palette, settings: settings)
                    tuningCard(tokens: tokens, settings: settings)
                    focusBandCard(tokens: tokens, settings: settings)
                }
                .padding(PaperSpacing.xl)
            }
        }
    }

    // MARK: - 实时阅读预览

    private func previewCard(
        tokens: ThemeTokens,
        palette: ReaderResolvedPaperPalette,
        settings: ReaderAppearanceSettings,
        expandsPreview: Bool
    ) -> some View {
        PaperCard(tokens: tokens, padding: PaperSpacing.lg) {
            VStack(alignment: .leading, spacing: PaperSpacing.md) {
                HStack(spacing: PaperSpacing.sm) {
                    Label("实时阅读预览", systemImage: "eye")
                        .font(.headline)
                        .foregroundStyle(tokens.textPrimary)

                    Spacer()

                    SettingsPillBadge(
                        text: palette.concretePreset.displayName,
                        tokens: tokens
                    )

                    SettingsPillBadge(
                        text: String(format: "对比度 %.1f : 1", palette.contrastRatio),
                        tokens: tokens,
                        monospacedDigits: true
                    )
                }

                GeometryReader { previewGeo in
                    let previewHeight = max(1, previewGeo.size.height)
                    let bandScale = min(1.0, max(0.35, previewHeight / 520.0))
                    let previewFocus = ReaderFocusBandSettings(
                        isEnabled: settings.focusBand.isEnabled,
                        followCursor: settings.focusBand.followCursor,
                        bandHeight: max(36, settings.focusBand.bandHeight * bandScale),
                        dimOpacity: settings.focusBand.dimOpacity,
                        edgeFeather: max(8, settings.focusBand.edgeFeather * bandScale),
                        fixedVerticalRatio: settings.focusBand.fixedVerticalRatio,
                        showsGuideLine: settings.focusBand.showsGuideLine
                    )

                    ZStack {
                        Color(readerRGB: palette.canvasBackground)

                        VStack(alignment: .leading, spacing: 8) {
                            Text("Abstract")
                                .font(.system(size: 13, weight: .bold, design: .serif))
                                .frame(maxWidth: .infinity, alignment: .center)

                            Text(
                                "We introduce Paper2Agent, an automated framework that converts research papers into interactive AI agents. Conventional papers require readers to invest substantial effort to adapt code, data, and methods to downstream workflows."
                            )
                            .font(.system(size: 12, design: .serif))
                            .lineSpacing(4)
                            .fixedSize(horizontal: false, vertical: true)

                            Text(
                                "Softening contrast, warmth, and luminance reduces horizontal stripe afterimages across dense paragraphs while keeping mathematical terminology, citations, and inline emphasis crisp during extended reading sessions."
                            )
                            .font(.system(size: 12, design: .serif))
                            .lineSpacing(4)
                            .fixedSize(horizontal: false, vertical: true)
                        }
                        .foregroundStyle(Color(readerRGB: palette.foreground))
                        .padding(.horizontal, 22)
                        .padding(.vertical, 18)
                        .frame(maxWidth: 520, maxHeight: .infinity, alignment: .topLeading)
                        .background(Color(readerRGB: palette.background))
                        .padding(.horizontal, 20)
                        .padding(.vertical, 12)

                        if settings.focusBand.isEnabled {
                            ReaderFocusBandVisualLayer(
                                centerY: previewHeight * (settings.focusBand.followCursor ? 0.48 : settings.focusBand.fixedVerticalRatio),
                                viewportHeight: previewHeight,
                                settings: previewFocus,
                                isDarkSurface: palette.isDarkSurface
                            )
                        }
                    }
                }
                .frame(minHeight: expandsPreview ? 240 : 220, maxHeight: expandsPreview ? .infinity : 220)
                .clipShape(RoundedRectangle(cornerRadius: PaperRadius.sm, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: PaperRadius.sm, style: .continuous)
                        .strokeBorder(tokens.borderSubtle, lineWidth: 1)
                }
            }
        }
    }

    // MARK: - 预设选项

    private func presetSelectionCard(
        tokens: ThemeTokens,
        palette: ReaderResolvedPaperPalette,
        settings: ReaderAppearanceSettings
    ) -> some View {
        let isFollowing = settings.preset == .followAppearance
        let columns = [
            GridItem(.flexible(), spacing: PaperSpacing.sm),
            GridItem(.flexible(), spacing: PaperSpacing.sm)
        ]

        return PaperCard(tokens: tokens, padding: PaperSpacing.lg) {
            VStack(alignment: .leading, spacing: PaperSpacing.md) {
                HStack(alignment: .center, spacing: PaperSpacing.sm) {
                    Label("预设选项", systemImage: "doc.plaintext")
                        .font(.headline)
                        .foregroundStyle(tokens.textPrimary)

                    Spacer()

                    Button {
                        themeManager.readerAppearance.preset = .followAppearance
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: isFollowing ? "checkmark.circle.fill" : "circle.lefthalf.filled")
                                .font(.caption)
                            Text(isFollowing ? "跟随外观 · \(palette.concretePreset.displayName)" : "跟随外观")
                                .font(.caption.weight(.medium))
                        }
                    }
                    .buttonStyle(PaperGlassButtonStyle(isFollowing ? .primary : .secondary, compact: true))
                }

                PaperDivider(tokens: tokens, strength: .subtle)

                LazyVGrid(columns: columns, spacing: PaperSpacing.sm) {
                    ForEach(ReaderPaperThemePreset.concretePresets) { preset in
                        presetTile(
                            preset: preset,
                            isSelected: settings.preset == preset,
                            isActiveByFollow: isFollowing && palette.concretePreset == preset,
                            tokens: tokens
                        )
                    }
                }
            }
        }
    }

    private func presetTile(
        preset: ReaderPaperThemePreset,
        isSelected: Bool,
        isActiveByFollow: Bool,
        tokens: ThemeTokens
    ) -> some View {
        let sample = ReaderAppearanceSettings(preset: preset)
            .resolvedPalette(forDarkAppearance: colorScheme == .dark)
        let isHovered = hoveredPreset == preset

        return Button {
            themeManager.readerAppearance.preset = preset
        } label: {
            HStack(spacing: PaperSpacing.sm) {
                ZStack {
                    Color(readerRGB: sample.canvasBackground)
                    VStack(alignment: .leading, spacing: 3) {
                        RoundedRectangle(cornerRadius: 1)
                            .fill(Color(readerRGB: sample.foreground).opacity(0.9))
                            .frame(width: 18, height: 2.5)
                        RoundedRectangle(cornerRadius: 1)
                            .fill(Color(readerRGB: sample.foreground).opacity(0.75))
                            .frame(width: 26, height: 2)
                        RoundedRectangle(cornerRadius: 1)
                            .fill(Color(readerRGB: sample.foreground).opacity(0.75))
                            .frame(width: 22, height: 2)
                    }
                    .padding(5)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                    .background(Color(readerRGB: sample.background))
                    .padding(3)
                }
                .frame(width: 46, height: 38)
                .clipShape(RoundedRectangle(cornerRadius: PaperRadius.sm, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: PaperRadius.sm, style: .continuous)
                        .strokeBorder(tokens.borderSubtle, lineWidth: 1)
                }

                Text(preset.displayName)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(tokens.textPrimary)
                    .lineLimit(1)

                Spacer(minLength: 0)

                if isSelected {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.body)
                        .foregroundStyle(tokens.accent)
                } else if isActiveByFollow {
                    SettingsPillBadge(text: "当前", tokens: tokens)
                }
            }
            .padding(PaperSpacing.sm)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                tokens.backgroundSecondary.opacity(isSelected ? 0.92 : (isHovered ? 0.68 : 0.48)),
                in: RoundedRectangle(cornerRadius: PaperRadius.md, style: .continuous)
            )
            .overlay {
                RoundedRectangle(cornerRadius: PaperRadius.md, style: .continuous)
                    .strokeBorder(
                        isSelected ? tokens.accent : (isHovered ? tokens.borderDefault : tokens.borderSubtle),
                        lineWidth: isSelected ? 1.5 : 1
                    )
            }
            .contentShape(RoundedRectangle(cornerRadius: PaperRadius.md, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            hoveredPreset = hovering ? preset : (hoveredPreset == preset ? nil : hoveredPreset)
        }
        .paperAnimation(PaperMotion.quick, value: isHovered)
        .accessibilityLabel("阅读背景预设：\(preset.displayName)")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    // MARK: - 页面参数调节

    private func tuningCard(tokens: ThemeTokens, settings: ReaderAppearanceSettings) -> some View {
        PaperCard(tokens: tokens, padding: PaperSpacing.lg) {
            VStack(alignment: .leading, spacing: PaperSpacing.md) {
                HStack(alignment: .center, spacing: PaperSpacing.sm) {
                    Label("页面参数调节", systemImage: "slider.horizontal.3")
                        .font(.headline)
                        .foregroundStyle(tokens.textPrimary)

                    Spacer()

                    Button {
                        themeManager.readerAppearance.resetTuningToDefaults()
                    } label: {
                        Label("恢复默认", systemImage: "arrow.counterclockwise")
                    }
                    .buttonStyle(PaperGlassButtonStyle(.secondary, compact: true))
                    .disabled(settings.isNeutralTuning)
                }

                PaperDivider(tokens: tokens, strength: .subtle)

                sliderRow(
                    title: "文字对比度",
                    valueText: "\(Int((settings.textContrast * 100).rounded()))%",
                    value: $themeManager.readerAppearance.textContrast,
                    range: ReaderAppearanceSettings.textContrastRange,
                    tokens: tokens
                )

                sliderRow(
                    title: "纸面亮度",
                    valueText: "\(Int((settings.paperBrightness * 100).rounded()))%",
                    value: $themeManager.readerAppearance.paperBrightness,
                    range: ReaderAppearanceSettings.paperBrightnessRange,
                    tokens: tokens
                )

                sliderRow(
                    title: "色温暖度",
                    valueText: formattedWarmthText(settings.warmth),
                    value: $themeManager.readerAppearance.warmth,
                    range: ReaderAppearanceSettings.warmthRange,
                    tokens: tokens
                )
            }
        }
    }

    // MARK: - 专注框参数

    private func focusBandCard(tokens: ThemeTokens, settings: ReaderAppearanceSettings) -> some View {
        let focus = settings.focusBand
        let defaultFocus = ReaderFocusBandSettings.default
        let isDefaultParameters = abs(focus.bandHeight - defaultFocus.bandHeight) < 0.5
            && abs(focus.dimOpacity - defaultFocus.dimOpacity) < 0.005
            && abs(focus.edgeFeather - defaultFocus.edgeFeather) < 0.5
            && abs(focus.fixedVerticalRatio - defaultFocus.fixedVerticalRatio) < 0.005
            && focus.followCursor == defaultFocus.followCursor
            && focus.showsGuideLine == defaultFocus.showsGuideLine

        return PaperCard(tokens: tokens, padding: PaperSpacing.lg) {
            VStack(alignment: .leading, spacing: PaperSpacing.md) {
                HStack(alignment: .center, spacing: PaperSpacing.sm) {
                    Label("专注框参数", systemImage: "text.alignleft")
                        .font(.headline)
                        .foregroundStyle(tokens.textPrimary)

                    Spacer()

                    Button {
                        var reset = ReaderFocusBandSettings.default
                        reset.isEnabled = themeManager.readerAppearance.focusBand.isEnabled
                        themeManager.readerAppearance.focusBand = reset
                    } label: {
                        Label("恢复默认", systemImage: "arrow.counterclockwise")
                    }
                    .buttonStyle(PaperGlassButtonStyle(.secondary, compact: true))
                    .disabled(isDefaultParameters)

                    Toggle("", isOn: $themeManager.readerAppearance.focusBand.isEnabled)
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .accessibilityLabel("启用专注框")
                }

                PaperDivider(tokens: tokens, strength: .subtle)

                VStack(alignment: .leading, spacing: PaperSpacing.md) {
                    HStack(spacing: PaperSpacing.md) {
                        Text("定位方式")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(tokens.textPrimary)

                        Spacer()

                        SettingsCapsulePicker(
                            options: [true, false],
                            selection: $themeManager.readerAppearance.focusBand.followCursor,
                            tokens: tokens,
                            compact: true,
                            label: { $0 ? "跟随鼠标" : "固定位置" }
                        )
                    }

                    sliderRow(
                        title: "聚焦带高度",
                        valueText: "\(Int(focus.bandHeight.rounded())) pt",
                        value: $themeManager.readerAppearance.focusBand.bandHeight,
                        range: ReaderFocusBandSettings.bandHeightRange,
                        tokens: tokens
                    )

                    sliderRow(
                        title: "上下压暗强度",
                        valueText: "\(Int((focus.dimOpacity * 100).rounded()))%",
                        value: $themeManager.readerAppearance.focusBand.dimOpacity,
                        range: ReaderFocusBandSettings.dimOpacityRange,
                        tokens: tokens
                    )

                    sliderRow(
                        title: "边缘羽化过渡",
                        valueText: "\(Int(focus.edgeFeather.rounded())) pt",
                        value: $themeManager.readerAppearance.focusBand.edgeFeather,
                        range: ReaderFocusBandSettings.edgeFeatherRange,
                        tokens: tokens
                    )

                    if !focus.followCursor {
                        sliderRow(
                            title: "固定垂直位置",
                            valueText: "\(Int((focus.fixedVerticalRatio * 100).rounded()))%",
                            value: $themeManager.readerAppearance.focusBand.fixedVerticalRatio,
                            range: ReaderFocusBandSettings.fixedVerticalRatioRange,
                            tokens: tokens
                        )
                    }

                    HStack {
                        Text("底部引导线")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(tokens.textPrimary)

                        Spacer()

                        Toggle("", isOn: $themeManager.readerAppearance.focusBand.showsGuideLine)
                            .labelsHidden()
                            .toggleStyle(.switch)
                            .accessibilityLabel("底部引导线")
                    }
                }
                .disabled(!focus.isEnabled)
                .opacity(focus.isEnabled ? 1.0 : 0.55)
            }
        }
    }

    private func sliderRow(
        title: String,
        valueText: String,
        value: Binding<Double>,
        range: ClosedRange<Double>,
        tokens: ThemeTokens
    ) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(title)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(tokens.textPrimary)
                Spacer()
                Text(valueText)
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(tokens.textSecondary)
            }

            Slider(value: value, in: range)
        }
    }

    private func formattedWarmthText(_ warmth: Double) -> String {
        let percent = Int((warmth * 100).rounded())
        return percent > 0 ? "+\(percent)%" : "\(percent)%"
    }
}
