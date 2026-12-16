import SwiftUI

package struct ChatMentionQuery: Equatable {
    package let trigger: Character
    package let filter: String
    private let range: NSRange

    package init?(text: String, selection: NSRange) {
        guard selection.length == 0, selection.location >= 0, selection.location <= text.utf16.count,
              let cursor = Range(selection, in: text)?.lowerBound else { return nil }
        var start = cursor
        while start > text.startIndex {
            let previous = text.index(before: start)
            let character = text[previous]
            if character == "@" || character == "$" {
                guard ChatMention.canStart(in: text, at: previous) else { return nil }
                let query = text[start..<cursor]
                if character == "$", query.first?.isNumber == true || (cursor < text.endIndex && text[cursor] == "$") {
                    return nil
                }
                trigger = character
                filter = String(query)
                range = NSRange(previous..<cursor, in: text)
                return
            }
            guard character.isLetter || character.isNumber || "_-.:".contains(character) else { return nil }
            start = previous
        }
        return nil
    }

    package func inserting(_ token: String, in text: String) -> (text: String, selection: NSRange)? {
        guard let replacement = Range(range, in: text),
              text[replacement] == String(trigger) + filter else { return nil }
        let suffix = text[replacement.upperBound...]
        let addition = token + (token.isEmpty || suffix.first?.isWhitespace == true ? "" : " ")
        let next = text.replacingCharacters(in: replacement, with: addition)
        let location = range.location + addition.utf16.count + (!token.isEmpty && suffix.first == " " ? 1 : 0)
        return (next, NSRange(location: location, length: 0))
    }

    /// 只在引用末尾接管退格，正文、选区和引用内部仍使用系统编辑行为。
    package static func deletionRange(in text: String, selection: NSRange, mentions: [NSRange]) -> NSRange? {
        guard selection.length == 0, selection.location > 0, selection.location <= text.utf16.count else { return nil }
        let caret = selection.location
        let previousIsSpace = (text as NSString).character(at: caret - 1) == 32
        guard let match = mentions.last(where: {
            NSMaxRange($0) == caret || (previousIsSpace && NSMaxRange($0) == caret - 1)
        }) else { return nil }
        return NSRange(location: match.location, length: caret - match.location)
    }
}

struct ChatMentionOption: Identifiable, Equatable {
    let id: String
    let title: String
    let detail: String
    let symbol: String

    static func skills(_ skills: [Skill]) -> [Self] {
        ListSkillsUseCase.chatTemplates(saved: skills).map {
            Self(id: "$" + $0.name, title: "$" + $0.name, detail: $0.description, symbol: "wand.and.stars")
        }
    }

    static func tools(_ summary: AgentToolsSummary) -> [Self] {
        summary.availableTools.map { tool in
            let builtIn = AgentToolStep.isBuiltInToolName(tool.name)
            return Self(
                id: "@" + tool.name,
                title: builtIn ? AgentToolStep.displayTitle(for: tool.name) : "@" + tool.name,
                detail: builtIn ? "@" + tool.name : tool.description,
                symbol: builtIn ? "doc.text.magnifyingglass" : "puzzlepiece.extension"
            )
        }
    }

    func matches(_ filter: String) -> Bool {
        filter.isEmpty || title.localizedCaseInsensitiveContains(filter)
            || id.localizedCaseInsensitiveContains(filter) || detail.localizedCaseInsensitiveContains(filter)
    }
}

struct ChatMentionMenu: View {
    let tokens: ThemeTokens
    let query: ChatMentionQuery
    let options: [ChatMentionOption]
    let maximumHeight: CGFloat
    @Binding var highlightedID: String?
    @Binding var allowToolCalls: Bool
    let previousSkill: String?
    let clearPreviousSkill: () -> Void
    let choose: (ChatMentionOption) -> Void

    private var selectedID: String? {
        options.first(where: { $0.id == highlightedID })?.id ?? options.first?.id
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if query.trigger == "@", !allowToolCalls {
                EmptyView()
            } else if options.isEmpty {
                Text(query.trigger == "@" ? "没有匹配的工具" : "没有匹配的技能")
                    .font(.caption)
                    .foregroundStyle(tokens.textSecondary)
                    .padding(8)
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(spacing: 0) {
                            ForEach(options) { option in
                                row(option)
                                    .id(option.id)
                            }
                        }
                    }
                    .frame(height: min(CGFloat(options.count) * 42, maximumHeight))
                    .onChange(of: selectedID) { id in
                        if let id { proxy.scrollTo(id) }
                    }
                }
            }
            if query.trigger == "@" {
                Toggle("允许调用工具", isOn: $allowToolCalls)
                    .toggleStyle(.switch)
                    .controlSize(.small)
                    .font(.caption)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
            } else if let previousSkill {
                Button("取消会话默认技能「\(previousSkill)」", action: clearPreviousSkill)
                    .buttonStyle(.plain)
                    .font(.caption)
                    .lineLimit(1)
                    .padding(8)
            }
        }
        .padding(6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(tokens.backgroundElevated, in: RoundedRectangle(cornerRadius: PaperRadius.md))
        .overlay {
            RoundedRectangle(cornerRadius: PaperRadius.md)
                .strokeBorder(tokens.borderDefault, lineWidth: 1)
        }
        .shadow(color: .black.opacity(0.18), radius: 12, y: 6)
    }

    private func row(_ option: ChatMentionOption) -> some View {
        let highlighted = option.id == selectedID
        return Button {
            choose(option)
        } label: {
            HStack(spacing: PaperSpacing.sm) {
                Image(systemName: option.symbol)
                    .foregroundStyle(highlighted ? tokens.accent : tokens.textSecondary)
                    .frame(width: 16)
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: option.title)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(tokens.textPrimary)
                    if !option.detail.isEmpty {
                        Text(verbatim: option.detail)
                            .font(.caption2)
                            .foregroundStyle(tokens.textSecondary)
                    }
                }
                .lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 8)
            .frame(height: 42)
            .background(tokens.accentSoft.opacity(highlighted ? 0.65 : 0), in: RoundedRectangle(cornerRadius: PaperRadius.sm))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { if $0 { highlightedID = option.id } }
    }
}
