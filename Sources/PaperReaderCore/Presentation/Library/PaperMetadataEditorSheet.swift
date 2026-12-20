//
//  PaperMetadataEditorSheet.swift
//  PaperReaderCore
//
//  作用：提供单篇论文的题录编辑器弹窗，支持修改作者/年份/期刊/DOI/标签/摘要/阅读状态、在线联网补全与一键复制学术引用。
//  运行：由 LibraryView（或阅读器）在点击编辑/详情按钮时弹出展示。
//  输入：待编辑的 PaperLibraryItem 及保存、联网补全异步回调。
//  输出：保存后的题录更新与复制至剪贴板的 BibTeX/APA/GB-T 7714 引用文本。
//  注意事项：作者与标签均支持中英文逗号或分号分隔输入；联网补全仅填充用户本地记录，不上传 PDF 正文。
//

import AppKit
import SwiftUI

struct PaperMetadataEditorSheet: View {
    let item: PaperLibraryItem
    let onSave: (String, [String], Int?, String?, String?, String?, [String], PaperReadingStatus) async throws -> Void
    let onEnrich: (Paper, String?) async throws -> Paper

    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var themeManager: ThemeManager
    @Environment(\.colorScheme) private var colorScheme

    @State private var title: String
    @State private var authorsText: String
    @State private var yearText: String
    @State private var venue: String
    @State private var doi: String
    @State private var tagsText: String
    @State private var abstractText: String
    @State private var readingStatus: PaperReadingStatus
    @State private var enrichQuery: String = ""
    @State private var isSaving = false
    @State private var isEnriching = false
    @State private var enrichment: Task<Void, Never>?
    @State private var feedbackMessage: String?
    @State private var validationError: String?

    init(
        item: PaperLibraryItem,
        onSave: @escaping (String, [String], Int?, String?, String?, String?, [String], PaperReadingStatus) async throws -> Void,
        onEnrich: @escaping (Paper, String?) async throws -> Paper
    ) {
        self.item = item
        self.onSave = onSave
        self.onEnrich = onEnrich
        _title = State(initialValue: item.paper.title)
        _authorsText = State(initialValue: item.paper.authors.joined(separator: ", "))
        _yearText = State(initialValue: item.paper.year.map(String.init) ?? "")
        _venue = State(initialValue: item.paper.venue ?? "")
        _doi = State(initialValue: item.paper.doi ?? "")
        _tagsText = State(initialValue: item.paper.tags.joined(separator: ", "))
        _abstractText = State(initialValue: item.paper.abstract ?? "")
        _readingStatus = State(initialValue: item.paper.readingStatus)
    }

    var body: some View {
        let tokens = themeManager.tokens(for: colorScheme)

        VStack(alignment: .leading, spacing: PaperSpacing.lg) {
            HStack(spacing: PaperSpacing.md) {
                Image(systemName: "doc.text")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(tokens.textPrimary)
                    .frame(width: 32, height: 32)
                    .background(tokens.accentSoft.opacity(colorScheme == .dark ? 0.42 : 0.56), in: Circle())
                    .overlay {
                        LiquidGlassRimStroke(shape: Circle(), base: tokens.borderDefault)
                    }
                    .accessibilityHidden(true)

                Text("论文题录与引用")
                    .font(.headline)
                    .foregroundStyle(tokens.textPrimary)

                Spacer()

                PaperMenuButton(
                    tokens: tokens,
                    title: "复制引用",
                    systemImage: "doc.on.doc",
                    prominence: .secondary,
                    size: .compact
                ) {
                    ForEach(CitationFormat.allCases, id: \.self) { format in
                        Button(format.displayName) {
                            let formatted = CitationFormatter.format(draftPaper(), format: format)
                            let pb = NSPasteboard.general
                            pb.clearContents()
                            pb.setString(formatted, forType: .string)
                            feedbackMessage = "已复制 \(format.displayName) 引用"
                        }
                    }
                }
            }

            HStack(spacing: PaperSpacing.sm) {
                PaperTextFieldSurface(tokens: tokens) {
                    PaperPasteableTextField("DOI / arXiv ID / 标题…", text: $enrichQuery)
                }

                Button {
                    let draft = draftPaper()
                    let query = enrichQuery
                    validationError = nil
                    feedbackMessage = nil
                    isEnriching = true
                    enrichment = Task {
                        defer { isEnriching = false }
                        do {
                            let updated = try await onEnrich(draft, query)
                            try Task.checkCancellation()
                            applyPaper(updated)
                            feedbackMessage = "已填入补全结果，尚未保存"
                        } catch is CancellationError {
                            return
                        } catch {
                            if !Task.isCancelled { validationError = error.localizedDescription }
                        }
                    }
                } label: {
                    if isEnriching {
                        ProgressView().controlSize(.small)
                    } else {
                        Label("联网补全", systemImage: "sparkles")
                    }
                }
                .buttonStyle(PaperGlassButtonStyle(.secondary, compact: true))
            }
            .disabled(isEnriching || isSaving)

            PaperCard(tokens: tokens, padding: PaperSpacing.md) {
                VStack(alignment: .leading, spacing: 0) {
                    PaperSettingsRow(tokens: tokens, title: "标题", labelWidth: 84) {
                        PaperPasteableTextField("论文标题", text: $title)
                    }
                    PaperSettingsRowDivider(tokens: tokens, labelWidth: 84)

                    PaperSettingsRow(tokens: tokens, title: "作者", labelWidth: 84) {
                        PaperPasteableTextField("作者（逗号分隔）", text: $authorsText)
                    }
                    PaperSettingsRowDivider(tokens: tokens, labelWidth: 84)

                    PaperSettingsRow(tokens: tokens, title: "年份与期刊", labelWidth: 84) {
                        HStack(spacing: PaperSpacing.sm) {
                            PaperPasteableTextField("年份", text: $yearText)
                                .frame(width: 72)

                            PaperDivider(tokens: tokens, strength: .subtle, isVertical: true)
                                .frame(height: 18)

                            PaperPasteableTextField("期刊 / 会议", text: $venue)
                        }
                    }
                    PaperSettingsRowDivider(tokens: tokens, labelWidth: 84)

                    PaperSettingsRow(tokens: tokens, title: "DOI", labelWidth: 84) {
                        PaperPasteableTextField("DOI", text: $doi)
                    }
                    PaperSettingsRowDivider(tokens: tokens, labelWidth: 84)

                    PaperSettingsRow(tokens: tokens, title: "标签", labelWidth: 84) {
                        PaperPasteableTextField("标签（逗号分隔）", text: $tagsText)
                    }
                    PaperSettingsRowDivider(tokens: tokens, labelWidth: 84)

                    PaperSettingsRow(tokens: tokens, title: "阅读状态", labelWidth: 84) {
                        PaperReadingStatusSlider(status: readingStatus, tokens: tokens) { status in
                            readingStatus = status
                        }
                    }
                    PaperSettingsRowDivider(tokens: tokens, labelWidth: 84)

                    VStack(alignment: .leading, spacing: 6) {
                        Text("摘要")
                            .font(.body.weight(.semibold))
                            .foregroundStyle(tokens.textPrimary)

                        TextEditor(text: $abstractText)
                            .font(.body)
                            .scrollContentBackground(.hidden)
                            .padding(6)
                            .frame(height: 92)
                            .background(
                                tokens.backgroundSecondary.opacity(0.6),
                                in: RoundedRectangle(cornerRadius: PaperRadius.sm, style: .continuous)
                            )
                            .overlay {
                                RoundedRectangle(cornerRadius: PaperRadius.sm, style: .continuous)
                                    .strokeBorder(tokens.borderDefault, lineWidth: 1)
                            }
                    }
                    .padding(.top, PaperSpacing.sm)
                }
            }

            .disabled(isEnriching || isSaving)

            if let validationError {
                Text(validationError)
                    .font(.caption)
                    .foregroundStyle(tokens.danger)
            }

            if let feedbackMessage, validationError == nil {
                Text(feedbackMessage)
                    .font(.caption)
                    .foregroundStyle(tokens.success)
            }

            HStack(spacing: PaperSpacing.sm) {
                Spacer()
                Button("取消") { enrichment?.cancel(); dismiss() }
                    .buttonStyle(PaperGlassButtonStyle(.secondary))
                    .keyboardShortcut(.cancelAction)
                    .disabled(isSaving)

                Button {
                    let trimmedYear = yearText.trimmingCharacters(in: .whitespacesAndNewlines)
                    let year: Int?
                    if trimmedYear.isEmpty {
                        year = nil
                    } else if let parsed = Int(trimmedYear), (1000...2100).contains(parsed) {
                        year = parsed
                    } else {
                        validationError = "年份必须是 1000-2100 之间的四位整数。"
                        return
                    }
                    validationError = nil

                    isSaving = true
                    Task {
                        defer { isSaving = false }
                        let authors = splitList(authorsText)
                        let tags = splitList(tagsText)
                        do {
                            try await onSave(title, authors, year, venue, doi, abstractText, tags, readingStatus)
                            dismiss()
                        } catch {
                            validationError = error.localizedDescription
                        }
                    }
                } label: {
                    if isSaving {
                        ProgressView().controlSize(.small)
                    } else {
                        Text("保存题录")
                    }
                }
                .buttonStyle(PaperGlassButtonStyle(.primary))
                .disabled(isSaving || isEnriching || title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(22)
        .frame(width: 580)
        .background(tokens.backgroundPrimary)
        .interactiveDismissDisabled(isSaving)
        .onDisappear { enrichment?.cancel() }
    }

    private func splitList(_ raw: String) -> [String] {
        raw.components(separatedBy: CharacterSet(charactersIn: ",;，；"))
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }

    private func applyPaper(_ paper: Paper) {
        title = paper.title
        authorsText = paper.authors.joined(separator: ", ")
        yearText = paper.year.map(String.init) ?? ""
        venue = paper.venue ?? ""
        doi = paper.doi ?? ""
        tagsText = paper.tags.joined(separator: ", ")
        abstractText = paper.abstract ?? ""
        readingStatus = paper.readingStatus
    }

    private func draftPaper() -> Paper {
        var copy = item.paper
        copy.title = title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? item.paper.title : title
        copy.authors = splitList(authorsText)
        copy.year = Int(yearText.trimmingCharacters(in: .whitespacesAndNewlines))
        copy.venue = venue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : venue
        copy.doi = doi.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : doi
        copy.tags = splitList(tagsText)
        copy.abstract = abstractText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : abstractText
        copy.readingStatus = readingStatus
        return copy
    }
}
