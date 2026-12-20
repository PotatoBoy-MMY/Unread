import SwiftUI

/// 用弹出目录和溢出菜单为并排阅读保留正文宽度。
struct ProjectReaderToolbar<Drawer: View>: View {
    @ObservedObject var model: ReaderViewModel
    let actions: ProjectReaderActions
    let tokens: ThemeTokens
    let onFind: () -> Void
    let onTranslate: () -> Void
    @ViewBuilder var drawer: () -> Drawer
    @State private var pageInput = ""
    @State private var isEditingPage = false
    @FocusState private var pageFocused: Bool

    var body: some View {
        GeometryReader { proxy in
            let width = proxy.size.width
            HStack(spacing: 2) {
                if model.contentKind == .pdf {
                    icon("list.bullet", "目录、标注和附件", active: model.isLeftDrawerVisible) {
                        model.isLeftDrawerVisible.toggle()
                    }
                    .popover(isPresented: $model.isLeftDrawerVisible, arrowEdge: .bottom) {
                        drawer().frame(height: 370)
                    }
                    pageControls
                    Spacer(minLength: 0)
                    if width >= 390 {
                        icon(model.isCurrentPageBookmarked ? "bookmark.fill" : "bookmark", "切换书签") {
                            Task { await model.toggleBookmarkOnCurrentPage() }
                        }
                        Button(model.zoomPercentageText) { model.resetZoom() }
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(tokens.textSecondary)
                            .frame(width: 46)
                            .buttonStyle(.plain)
                            .help("恢复到 100%")
                    }
                    icon("magnifyingglass", "查找", active: model.searchState.isVisible) {
                        if model.searchState.isVisible { model.closeFindBar() } else { onFind() }
                    }
                    if width >= 262 {
                        icon("crop", "框选截图", active: model.isRegionCropMode) { model.toggleRegionCropMode() }
                    }
                    if width >= 335 {
                        translationButton
                    }
                } else {
                    Text(model.attachment?.fileName ?? "")
                        .font(.caption)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .foregroundStyle(tokens.textSecondary)
                        .padding(.leading, 5)
                    Spacer(minLength: 0)
                    if model.contentKind == .text {
                        icon("magnifyingglass", "查找", action: onFind)
                    }
                }
                if model.contentKind == .pdf || model.allAttachments.count > 1 {
                    moreMenu(width: width)
                }
            }
            .padding(.horizontal, 6)
            .frame(width: width, height: proxy.size.height)
        }
        .frame(height: 37)
        .background(tokens.backgroundPrimary)
        .overlay(alignment: .bottom) { PaperDivider(tokens: tokens, strength: .standard) }
    }

    private var pageControls: some View {
        HStack(spacing: 0) {
            icon("chevron.up", "上一页", action: model.previousPage)
                .disabled(model.currentPage <= 0)
            Group {
                if isEditingPage {
                    TextField("", text: $pageInput)
                        .textFieldStyle(.plain)
                        .multilineTextAlignment(.center)
                        .accessibilityLabel("跳转页码")
                        .focused($pageFocused)
                        .onAppear { pageFocused = true }
                        .onSubmit {
                            if let page = Int(pageInput.trimmingCharacters(in: .whitespacesAndNewlines)),
                               page > 0, page <= model.pageCount {
                                model.navigateToPage(page - 1, recordHistory: false)
                            }
                            isEditingPage = false
                        }
                        .onExitCommand { isEditingPage = false }
                        .onChange(of: pageFocused) { if !$0 { isEditingPage = false } }
                } else {
                    Button {
                        pageInput = String(model.currentPage + 1)
                        isEditingPage = true
                    } label: {
                        Text("\(model.currentPage + 1) / \(max(1, model.pageCount))")
                            .lineLimit(1)
                            .minimumScaleFactor(0.75)
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.plain)
                    .disabled(model.pageCount == 0)
                    .help("跳转到指定页")
                }
            }
            .font(.caption.monospacedDigit())
            .foregroundStyle(tokens.textPrimary)
            .frame(width: 64, height: 24)
            .background(tokens.backgroundSecondary, in: Capsule())
            icon("chevron.down", "下一页", action: model.nextPage)
                .disabled(model.currentPage + 1 >= model.pageCount)
        }
    }

    @ViewBuilder
    private var translationButton: some View {
        switch model.fullTextTranslationState {
        case .running(let progress):
            icon("stop.circle", "停止全文翻译 · \(progress.displayText)", action: model.cancelFullTextTranslation)
        case .completed(let result):
            Menu {
                ForEach(result.allAttachments) { file in
                    Button(file.fileName) { actions.onOpenAttachment(file.id) }
                }
            } label: {
                Image(systemName: "checkmark.circle").frame(width: 26)
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .accessibilityLabel("查看翻译结果")
            .help(result.summaryText)
        case .idle, .failed:
            icon("character.textbox", "翻译整篇论文", action: onTranslate)
        }
    }

    private func moreMenu(width: CGFloat) -> some View {
        Menu {
            if model.contentKind == .pdf {
                if width < 262 {
                    Button(model.isRegionCropMode ? "退出框选" : "框选截图") { model.toggleRegionCropMode() }
                }
                if width < 390 {
                    Button(model.isCurrentPageBookmarked ? "移除本页书签" : "添加本页书签") {
                        Task { await model.toggleBookmarkOnCurrentPage() }
                    }
                    Button("恢复到 100%") { model.resetZoom() }
                }
                if width < 335 {
                    switch model.fullTextTranslationState {
                    case .running(let progress):
                        Button("停止翻译 · \(progress.displayText)") { model.cancelFullTextTranslation() }
                    case .completed(let result):
                        ForEach(result.allAttachments) { file in
                            Button(file.fileName) { actions.onOpenAttachment(file.id) }
                        }
                    case .idle, .failed:
                        Button("翻译整篇论文", action: onTranslate)
                    }
                }
                Button("放大") { model.zoomScale = min(8, model.zoomScale * 1.2) }
                Button("缩小") { model.zoomScale = max(0.25, model.zoomScale / 1.2) }
                if model.allAttachments.count > 1 { Divider() }
            }
            if model.allAttachments.count > 1 {
                ForEach(model.allAttachments) { item in
                    Button {
                        actions.onOpenAttachment(item.id)
                    } label: {
                        if item.id == model.attachment?.id {
                            Label(item.fileName, systemImage: "checkmark")
                        } else {
                            Text(item.fileName)
                        }
                    }
                }
            }
        } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(tokens.textPrimary)
                .frame(width: 26, height: 26)
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("更多阅读操作")
        .accessibilityLabel("更多阅读操作")
    }

    private func icon(_ image: String, _ label: String, active: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: image) }
            .buttonStyle(ReaderToolbarIconButtonStyle(active ? .secondary : .ghost))
            .accessibilityLabel(label)
            .help(label)
    }
}
