import SwiftUI

/// 项目内只显示正在调研的文件。索引与项目关系管理保留在独立面板中。
struct ProjectFileSidebar: View {
    let files: [ProjectWorkspaceFile]
    let focusedID: String?
    let otherID: String?
    let showingNotes: Bool
    let tokens: ThemeTokens
    let onOpen: (ProjectWorkspaceFile) -> Void
    let onCompare: (ProjectWorkspaceFile) -> Void
    let onToggleExcluded: (ProjectWorkspaceFile) -> Void
    let onOpenStandalone: (ProjectWorkspaceFile) -> Void
    let onAdd: () -> Void
    let onManage: () -> Void
    let onNotes: () -> Void
    @State private var query = ""
    @State private var hovered: String?

    private var matches: [ProjectWorkspaceFile] {
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return files }
        return files.filter { $0.title.localizedCaseInsensitiveContains(text) || $0.paperTitle.localizedCaseInsensitiveContains(text) }
    }

    var body: some View {
        VStack(spacing: 10) {
            HStack(spacing: 6) {
                Text("项目文件").font(.headline)
                Text("\(files.count)").font(.caption.monospacedDigit()).foregroundStyle(tokens.textSecondary)
                Spacer()
                PaperIconButton(tokens: tokens, systemImage: "plus", label: "添加论文", action: onAdd)
            }
            .padding(.horizontal, 6)
            .padding(.top, 8)

            HStack(spacing: 5) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 12))
                    .foregroundStyle(tokens.textSecondary)
                TextField("搜索项目文件", text: $query)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12))
                    .onSubmit { if let first = matches.first { onOpen(first) } }
                    .onExitCommand { query = "" }
                if !query.isEmpty {
                    Button { query = "" } label: { Image(systemName: "xmark.circle.fill") }
                        .buttonStyle(.plain)
                        .foregroundStyle(tokens.textSecondary)
                        .accessibilityLabel("清除搜索")
                }
            }
            .padding(.horizontal, 9)
            .frame(height: 30)
            .background(tokens.backgroundPrimary.opacity(0.74), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(tokens.borderSubtle) }
            .padding(.horizontal, 4)

            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 3) {
                        ForEach(matches) { file in
                            fileRow(file).id(file.id)
                        }
                        if matches.isEmpty && !query.isEmpty {
                            Text("没有匹配的文件").font(.callout).foregroundStyle(tokens.textSecondary).padding(.vertical, 22)
                        }
                    }
                }
                .onAppear { if let focusedID { proxy.scrollTo(focusedID) } }
                .onChange(of: focusedID) { id in
                    guard let id else { return }
                    if !matches.contains(where: { $0.id == id }) { query = "" }
                    withAnimation(.easeInOut(duration: 0.15)) { proxy.scrollTo(id) }
                }
            }

            PaperDivider(tokens: tokens, strength: .standard)
            VStack(spacing: 3) {
                bottomButton("项目笔记", image: "square.and.pencil", selected: showingNotes, action: onNotes)
                bottomButton("管理文献", image: "slider.horizontal.3", selected: false, action: onManage)
            }
            .padding(.bottom, 10)
        }
        .padding(.horizontal, 9)
        .foregroundStyle(tokens.textPrimary)
        .background(tokens.sidebarTint)
    }

    private func fileRow(_ file: ProjectWorkspaceFile) -> some View {
        let selected = file.id == focusedID
        let secondary = file.id == otherID
        let label = file.isPrimary ? file.title : "\(file.paperTitle) · \(file.title)"
        return Button {
            onOpen(file)
        } label: {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Image(systemName: file.symbol)
                    .font(.system(size: file.isPrimary ? 14 : 12))
                    .foregroundStyle(selected ? tokens.textPrimary : tokens.textSecondary)
                    .frame(width: 16)
                Text(file.title)
                    .lineLimit(2)
                    .truncationMode(file.isPrimary ? .tail : .middle)
                    .font(.system(size: file.isPrimary ? 13 : 12, weight: selected ? .semibold : .regular))
                    .multilineTextAlignment(.leading)
                    .lineSpacing(2)
                    .foregroundStyle(file.isPrimary || selected ? tokens.textPrimary : tokens.textSecondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if file.isExcluded || secondary || file.isMain {
                    Image(systemName: file.isExcluded ? "eye.slash" : secondary ? "rectangle.split.2x1" : "star.fill")
                        .font(.system(size: 10))
                        .foregroundStyle(tokens.textSecondary)
                        .accessibilityLabel(file.isExcluded ? "已从项目 AI 排除" : secondary ? "对照中" : "主论文")
                }
            }
            .padding(.vertical, file.isPrimary ? 10 : 7)
            .padding(.leading, file.isPrimary ? 9 : 24)
            .padding(.trailing, 8)
            .contentShape(Rectangle())
            .background(rowFill(selected: selected, hovered: hovered == file.id), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { over in hovered = over ? file.id : (hovered == file.id ? nil : hovered) }
        .help(label)
        .contextMenu {
            Button("打开") { onOpen(file) }
            if !selected && focusedID != nil {
                Button("与当前文件对照") { onCompare(file) }
            }
            Button("在单篇阅读器中打开") { onOpenStandalone(file) }
            if file.isIndexable {
                Divider()
                Button(file.isExcluded ? "纳入项目 AI" : "从项目 AI 排除") { onToggleExcluded(file) }
            }
        }
    }

    private func bottomButton(_ title: String, image: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: image)
                .font(.system(size: 13, weight: selected ? .semibold : .regular))
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(9)
                .contentShape(Rectangle())
                .background(rowFill(selected: selected, hovered: hovered == title), in: RoundedRectangle(cornerRadius: 9))
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 ? title : (hovered == title ? nil : hovered) }
    }

    private func rowFill(selected: Bool, hovered: Bool) -> Color {
        if selected { return tokens.accentSoft.opacity(0.85) }
        return hovered ? tokens.accentSoft.opacity(0.44) : .clear
    }
}

extension ProjectWorkspaceFile {
    var symbol: String {
        switch kind {
        case .paperPDF: return "doc.text"
        case .supplementaryPDF: return "doc.richtext"
        case .markdown, .plainText: return "text.alignleft"
        case .ocr: return "photo"
        case .unsupported: return "doc"
        }
    }
}
