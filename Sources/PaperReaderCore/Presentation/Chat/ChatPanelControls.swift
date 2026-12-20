import AppKit
import SwiftUI

/// 消息操作预留点击区域。悬停只改变外观，不会使正在阅读的文字跳动。
struct ChatIconButton: View {
    let tokens: ThemeTokens
    let symbol: String
    let label: String
    var size: CGFloat = 26
    var emphasized = false
    var success = false
    let action: () -> Void
    @State private var hovering = false
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: size >= 30 ? 15 : 12.5, weight: .medium))
                .foregroundStyle(success ? tokens.success : (hovering || emphasized ? tokens.textPrimary : tokens.textSecondary))
                .frame(width: size, height: size)
                .background(hovering || emphasized ? tokens.accentSoft.opacity(0.48) : Color.clear, in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .opacity(isEnabled ? 1 : 0.45)
        .onHover { hovering = $0 }
        .paperAnimation(PaperMotion.quick, value: hovering)
        .help(label)
        .accessibilityLabel(label)
    }
}

/// 搜索只过滤当前会话分组的标题，选择、改名和删除仍走原有的会话校验流程。
struct ChatHistoryMenu: View {
    let tokens: ThemeTokens
    let sessions: [ChatSession]
    let currentID: String?
    let isBusy: Bool
    let canDelete: Bool
    let maxHeight: CGFloat
    let onSelect: (String) -> Void
    let onRename: ((String, String) -> Void)?
    let onDelete: ((ChatSession) -> Void)?
    let onDismiss: () -> Void

    @State private var query = ""
    @State private var editingID: String?
    @State private var draft = ""
    @State private var hoveringID: String?
    @FocusState private var focus: Field?

    private enum Field: Hashable { case search, rename }
    private enum Period: String, CaseIterable {
        case today = "今天", yesterday = "昨天", week = "近 7 天", earlier = "更早"
        init(_ date: Date) {
            let calendar = Calendar.current
            if calendar.isDateInToday(date) {
                self = .today
            } else if calendar.isDateInYesterday(date) {
                self = .yesterday
            } else if let limit = calendar.date(byAdding: .day, value: -6, to: calendar.startOfDay(for: Date())),
                      date >= limit {
                self = .week
            } else {
                self = .earlier
            }
        }
    }

    var body: some View {
        let search = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let filtered = sessions.filter { search.isEmpty || $0.title.localizedStandardContains(search) }
        let groups = Dictionary(grouping: filtered) { Period($0.updatedAt) }
        let shape = RoundedRectangle(cornerRadius: PaperRadius.lg, style: .continuous)
        return VStack(alignment: .leading, spacing: PaperSpacing.xs) {
            HStack(spacing: PaperSpacing.sm) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(tokens.textSecondary)
                TextField("搜索对话", text: $query)
                    .textFieldStyle(.plain)
                    .font(.body)
                    .focused($focus, equals: .search)
                    .onSubmit {
                        if let first = filtered.first { onSelect(first.id) }
                    }
                    .onChange(of: query) { _ in editingID = nil }
                if !query.isEmpty {
                    ChatIconButton(tokens: tokens, symbol: "xmark.circle.fill", label: "清除搜索", size: 22) {
                        query = ""
                        focus = .search
                    }
                }
                ChatIconButton(tokens: tokens, symbol: "xmark", label: "关闭历史对话", action: onDismiss)
            }
            .padding(.leading, PaperSpacing.sm)
            .padding(.vertical, PaperSpacing.xs)

            PaperDivider(tokens: tokens)
            if filtered.isEmpty {
                Text(sessions.isEmpty ? "暂无历史对话" : "没有匹配的对话")
                    .font(.callout)
                    .foregroundStyle(tokens.textSecondary)
                    .padding(PaperSpacing.lg)
            } else {
                PaperScrollView(indicatorStyle: .scrollOnly) {
                    LazyVStack(alignment: .leading, spacing: 2) {
                        ForEach(Period.allCases, id: \.self) { period in
                            if let sessions = groups[period] {
                                Text(period.rawValue)
                                    .font(.caption.weight(.medium))
                                    .foregroundStyle(tokens.textSecondary)
                                    .padding(.top, 8)
                                    .padding(.bottom, 3)
                                    .padding(.leading, 9)
                                ForEach(sessions) { session in
                                    row(session)
                                }
                            }
                        }
                    }
                }
                .frame(height: min(max(50, maxHeight - 62),
                                   10 + CGFloat(filtered.count * 36 + groups.count * 29)))
                .id(query)
            }
        }
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .background(tokens.backgroundPrimary, in: shape)
        .overlay { shape.strokeBorder(tokens.borderDefault, lineWidth: 1) }
        .shadow(color: tokens.shadow.opacity(0.14), radius: 16, y: 6)
        .onAppear { focus = .search }
        .onExitCommand {
            if editingID == nil { onDismiss() } else { cancelEdit() }
        }
    }

    private func row(_ session: ChatSession) -> some View {
        let isCurrent = currentID == session.id
        let isSelected = isCurrent || editingID == session.id
        return HStack(spacing: PaperSpacing.xs) {
            if editingID == session.id {
                TextField("会话标题", text: $draft)
                    .textFieldStyle(.plain)
                    .focused($focus, equals: .rename)
                    .onSubmit { commitEdit(session.id) }
                    .onAppear { focus = .rename }
                ChatIconButton(tokens: tokens, symbol: "checkmark", label: "确认重命名") { commitEdit(session.id) }
                    .disabled(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                ChatIconButton(tokens: tokens, symbol: "xmark", label: "取消重命名", action: cancelEdit)
            } else {
                Button {
                    onSelect(session.id)
                } label: {
                    Text(session.title)
                        .font(.system(size: 13, weight: isCurrent ? .medium : .regular))
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .frame(maxWidth: .infinity, minHeight: 32, alignment: .leading)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(isBusy)
                .help("\(session.title) · \(session.updatedAt.formatted(date: .abbreviated, time: .shortened))")
                .accessibilityLabel(session.title)
                .accessibilityValue(isCurrent ? "当前对话" : "")
                if onRename != nil || onDelete != nil {
                    Menu {
                        if onRename != nil {
                            Button {
                                draft = session.title
                                editingID = session.id
                            } label: {
                                Label("重命名", systemImage: "pencil")
                            }
                        }
                        if let onDelete {
                            Button(role: .destructive) { onDelete(session) } label: {
                                Label("删除对话", systemImage: "trash")
                            }
                            .disabled(!canDelete)
                        }
                    } label: {
                        Image(systemName: "ellipsis")
                            .foregroundStyle(tokens.textSecondary)
                            .frame(width: 24, height: 26)
                            .contentShape(Rectangle())
                    }
                    .menuStyle(.borderlessButton)
                    .menuIndicator(.hidden)
                    .fixedSize()
                    .disabled(isBusy)
                    .accessibilityLabel("对话操作")
                    .help("对话操作")
                }
            }
        }
        .foregroundStyle(tokens.textPrimary)
        .padding(.leading, 9)
        .padding(.trailing, 5)
        .frame(height: 34)
        .background(tokens.accentSoft.opacity(isSelected ? 0.48 : hoveringID == session.id ? 0.26 : 0),
                    in: RoundedRectangle(cornerRadius: PaperRadius.md, style: .continuous))
        .onHover { inside in
            if inside { hoveringID = session.id }
            else if hoveringID == session.id { hoveringID = nil }
        }
    }

    private func cancelEdit() {
        editingID = nil
        focus = .search
    }

    private func commitEdit(_ id: String) {
        let title = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return }
        onRename?(id, title)
        cancelEdit()
    }
}

struct ChatCodeBlock: View {
    let code: String
    let language: String?
    let tokens: ThemeTokens
    @State private var copied = false

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(language ?? "代码")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(tokens.textSecondary)
                    .lineLimit(1)
                Spacer()
                ChatIconButton(tokens: tokens, symbol: copied ? "checkmark" : "doc.on.doc",
                               label: copied ? "已复制" : "复制代码", success: copied) {
                    let board = NSPasteboard.general
                    board.clearContents()
                    copied = board.setString(code, forType: .string)
                }
            }
            .padding(.leading, 12)
            .padding(.trailing, 6)
            .padding(.top, 5)
            ScrollView(.horizontal, showsIndicators: false) {
                Text(verbatim: code.isEmpty ? " " : code)
                    .font(.system(size: 12.5, design: .monospaced))
                    .foregroundStyle(tokens.textPrimary)
                    .fixedSize(horizontal: true, vertical: true)
                    .padding(.horizontal, 12)
                    .padding(.bottom, 12)
            }
        }
        .background(tokens.backgroundSecondary, in: RoundedRectangle(cornerRadius: PaperRadius.lg, style: .continuous))
        .task(id: copied) {
            guard copied else { return }
            do { try await Task.sleep(for: .seconds(1.5)) } catch { return }
            copied = false
        }
    }
}
