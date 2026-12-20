import SwiftUI

package struct ProjectDeskLayout {
    static let minimumChatWidth: CGFloat = 304
    package let filesWidth: CGFloat
    package let chatWidth: CGFloat
    let maximumChatWidth: CGFloat

    package init(width: CGFloat, showsFiles: Bool, showsChat: Bool, comparing: Bool, preferredChatWidth: CGFloat) {
        filesWidth = showsFiles && !comparing ? min(264, max(190, width * 0.185)) : 0
        let readingMinimum: CGFloat = comparing ? 552 : 360
        maximumChatWidth = min(640, max(Self.minimumChatWidth, width - filesWidth - readingMinimum - 2))
        chatWidth = showsChat ? min(max(Self.minimumChatWidth, preferredChatWidth), maximumChatWidth) : 0
    }
}

/// 阅读器按附件 ID 保活。切换或对照只改变可见性与布局，不重建会话或 PDF 的选区状态。
struct ProjectReadingDesk: View {
    @Binding var navigation: ProjectWorkspaceNavigation
    let container: AppContainer
    let viewModel: ProjectDetailViewModel
    let tokens: ThemeTokens
    @State private var splitFraction: CGFloat = 0.5
    @State private var splitDragStart: CGFloat?

    var body: some View {
        VStack(spacing: 0) {
            if !navigation.tabs.isEmpty {
                tabs
            }
            GeometryReader { proxy in
                let width = proxy.size.width
                let left = navigation.isComparing ? splitWidth(width) : width
                ZStack(alignment: .topLeading) {
                    ForEach(navigation.tabs) { tab in
                        let isRight = tab.id == navigation.rightID
                        let visible = isRight || tab.id == navigation.leftID
                        let focused = navigation.focusedID == tab.id
                        ProjectReaderPane(
                            navigation: $navigation, container: container, viewModel: viewModel,
                            tab: tab, visible: visible, focused: focused, keepLoaded: navigation.keepLoaded(tab.id)
                        )
                        .equatable()
                        .frame(width: max(0, isRight ? width - left - 1 : left), height: proxy.size.height)
                        .clipped()
                        .overlay(alignment: .top) {
                            if focused && navigation.isComparing {
                                tokens.textPrimary.opacity(0.75).frame(height: 2).allowsHitTesting(false)
                            }
                        }
                        .simultaneousGesture(TapGesture().onEnded {
                            if visible && !focused { navigation.focus(tab.id) }
                        })
                        .offset(x: isRight ? left + 1 : 0)
                        .opacity(visible ? 1 : 0)
                        .allowsHitTesting(visible)
                        .accessibilityHidden(!visible)
                        .zIndex(visible ? 1 : 0)
                    }
                    if navigation.isComparing {
                        PaperHorizontalResizeHandle(
                            tokens: tokens, layoutWidth: 1, hitWidth: 10,
                            helpText: "调整对照宽度", accessibilityLabel: "调整对照宽度",
                            onDragBegan: { splitDragStart = left },
                            onDragChanged: { dx in
                                let target = (splitDragStart ?? left) + dx
                                splitFraction = max(0, min(1, target / max(width, 1)))
                            },
                            onDragEnded: { splitDragStart = nil }
                        )
                        .offset(x: left)
                        .zIndex(2)
                    }
                }
                .frame(width: width, height: proxy.size.height, alignment: .topLeading)
            }
        }
        .frame(minWidth: 0, maxWidth: .infinity, maxHeight: .infinity)
    }

    private func splitWidth(_ width: CGFloat) -> CGFloat {
        let minimum = min(275, max(0, (width - 1) / 2))
        return min(width - minimum - 1, max(minimum, width * splitFraction))
    }

    private var tabs: some View {
        GeometryReader { proxy in
            let layout = ReaderTabBarLayout.compute(
                containerWidth: proxy.size.width, tabCount: navigation.tabs.count,
                maxTabWidth: navigation.tabs.count == 1 ? 360 : 214,
                minTabWidth: 114, spacing: 3, horizontalPadding: 7
            )
            ScrollViewReader { scroll in
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: layout.spacing) {
                        ForEach(navigation.tabs) { tab in
                            if let file = navigation.file(tab.id) {
                                ProjectDocumentTab(
                                    file: file, selected: navigation.focusedID == file.id,
                                    comparing: navigation.comparison?.attachmentID == file.id, tokens: tokens,
                                    onSelect: { navigation.open(file.location()) },
                                    onCompare: { navigation.open(file.location(), alongside: true) },
                                    onClose: { navigation.requestClose(file.id) }
                                )
                                .frame(width: layout.tabWidth)
                                .id(tab.id)
                            }
                        }
                    }
                    .padding(.horizontal, layout.horizontalPadding)
                    .frame(height: 36)
                }
                .onChange(of: navigation.focusedID) { id in
                    if let id { scroll.scrollTo(id) }
                }
            }
        }
        .frame(height: 36)
        .background(tokens.backgroundSecondary)
        .overlay(alignment: .bottom) { PaperDivider(tokens: tokens, strength: .subtle) }
    }
}

private struct ProjectDocumentTab: View {
    let file: ProjectWorkspaceFile
    let selected: Bool
    let comparing: Bool
    let tokens: ThemeTokens
    let onSelect: () -> Void
    let onCompare: () -> Void
    let onClose: () -> Void
    @State private var hovered = false

    var body: some View {
        HStack(spacing: 1) {
            Button(action: onSelect) {
                HStack(spacing: 6) {
                    Image(systemName: comparing ? "rectangle.split.2x1" : file.symbol)
                    Text(file.title).lineLimit(1).truncationMode(.tail)
                }
                .font(.system(size: 12, weight: selected ? .medium : .regular))
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .help(file.title)
            Button(action: onClose) {
                Image(systemName: "xmark")
                    .font(.system(size: 10, weight: .medium))
                    .frame(width: 19, height: 20)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("关闭 \(file.title)")
            .help("关闭标签")
            .opacity(selected || hovered ? 1 : 0.5)
        }
        .foregroundStyle(selected ? tokens.textPrimary : tokens.textSecondary)
        .buttonStyle(.plain)
        .padding(.leading, 8)
        .padding(.trailing, 4)
        .frame(height: 27)
        .background(
            selected ? tokens.backgroundPrimary : (hovered ? tokens.accentSoft.opacity(0.44) : .clear),
            in: RoundedRectangle(cornerRadius: 8, style: .continuous)
        )
        .shadow(color: tokens.shadow.opacity(selected ? 0.08 : 0), radius: 2, y: 1)
        .onHover { hovered = $0 }
        .contextMenu {
            if !selected { Button("与当前文件对照", action: onCompare) }
            Button("关闭标签", action: onClose)
        }
    }
}

/// 右栏流式更新或输入草稿不会使每个 PDF 视图反复重排。
private struct ProjectReaderPane: View, Equatable {
    @Binding var navigation: ProjectWorkspaceNavigation
    let container: AppContainer
    let viewModel: ProjectDetailViewModel
    let tab: ProjectWorkspaceNavigation.Tab
    let visible: Bool
    let focused: Bool
    let keepLoaded: Bool

    nonisolated static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.viewModel === rhs.viewModel && lhs.tab.id == rhs.tab.id &&
            lhs.tab.excerpt == rhs.tab.excerpt && lhs.tab.rects == rhs.tab.rects &&
            lhs.tab.navigationToken == rhs.tab.navigationToken && lhs.tab.captureToken == rhs.tab.captureToken &&
            lhs.tab.closeRequested == rhs.tab.closeRequested && lhs.visible == rhs.visible &&
            lhs.focused == rhs.focused && lhs.keepLoaded == rhs.keepLoaded
    }

    var body: some View {
        ReaderView(
            paperID: tab.position.paperID, projectID: viewModel.projectID,
            attachmentID: tab.id, initialPage: tab.position.pageIndex,
            isActiveTab: visible, keepsRendererLoaded: keepLoaded,
            navigationPage: tab.requestedPage, navigationToken: tab.navigationToken,
            container: container, onBack: {},
            closeRequested: tab.closeRequested,
            onCloseResult: { navigation.finishClosing(tab.id, saved: $0) },
            onOpenAttachment: openAttachment,
            onOpenRelatedPaper: { paper, attachment, page in
                open(ProjectReadingLocation(paperID: paper, attachmentID: attachment, pageIndex: page))
            },
            projectActions: ProjectReaderActions(
                isFocused: focused,
                onPosition: { navigation.recordPosition($0, in: tab.id) },
                onQuote: { selection in
                    navigation.focus(tab.id)
                    viewModel.addProjectSelection(selection)
                },
                onImage: { data, position in
                    navigation.focus(tab.id)
                    viewModel.addProjectImage(data, from: position)
                },
                onOpenAttachment: openAttachment,
                captureToken: tab.captureToken,
                highlight: tab.excerpt.isEmpty && tab.rects.isEmpty ? nil : ProjectReaderHighlight(
                    excerpt: tab.excerpt, rects: tab.rects, pageIndex: tab.position.pageIndex
                )
            )
        )
    }

    private func openAttachment(_ id: String) {
        open(ProjectReadingLocation(paperID: tab.position.paperID, attachmentID: id))
    }

    private func open(_ location: ProjectReadingLocation) {
        navigation.focus(tab.id)
        if !navigation.open(location) { viewModel.errorMessage = "找不到项目中的这份文件。" }
    }
}
