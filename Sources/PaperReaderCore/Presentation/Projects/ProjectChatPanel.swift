import SwiftUI

/// 始终挂在项目层，切换阅读文件不会切换聊天会话。
struct ProjectChatPanel: View {
    @ObservedObject var viewModel: ProjectDetailViewModel
    @Binding var navigation: ProjectWorkspaceNavigation
    let noteEditor: BlockEditorController
    let onUnresolvedPage: (Int) -> Void

    var body: some View {
        ChatPanelView(
            messages: viewModel.chatMessages, pendingContextRefs: viewModel.draft.references,
            modelProfiles: viewModel.availableChatModelProfiles,
            selectedModelProfileID: viewModel.selectedModelProfileID,
            thinkingEffort: viewModel.thinkingEffort, chatSessions: viewModel.chatSessions,
            currentSessionID: viewModel.chatSession?.id, isShowingSessionList: viewModel.isShowingSessionList,
            inputText: $viewModel.chatInput, isSending: viewModel.isSending,
            generationProgressText: viewModel.generationProgressText,
            isChangingChat: viewModel.isChangingChat, isStopping: viewModel.isStopping,
            onSelectModelProfile: viewModel.selectChatModelProfile,
            onSelectThinkingEffort: viewModel.setChatThinkingEffort,
            onClearPendingReference: {
                viewModel.draft.references = []
                if viewModel.draft.images.isEmpty { viewModel.draft.scope = .project }
            },
            onNewChat: { Task { await viewModel.startNewProjectChat() } },
            onSend: { viewModel.sendProjectChatMessage(reading: navigation.turn(scope: viewModel.draft.scope)) },
            onStop: viewModel.stopProjectChat,
            onOpenCitation: { jump(to: $0) },
            onToggleSessionList: { Task { await viewModel.toggleProjectChatHistoryList() } },
            onSelectSession: { id in Task { await viewModel.switchProjectChatSession(id) } },
            availableSkills: viewModel.availableSkills, selectedSkillID: viewModel.selectedSkillID,
            onSelectSkill: viewModel.selectChatSkill,
            onRenameSession: { id, title in Task { await viewModel.renameProjectChatSession(id, title: title) } },
            onDeleteSession: { id in Task { await viewModel.deleteProjectChatSession(id) } },
            onRegenerateMessage: { id in Task { await viewModel.regenerateProjectAssistantMessage(id) } },
            onEditUserMessage: { id, text in Task { await viewModel.editAndResendProjectUserMessage(id, newContent: text) } },
            onJumpToPage: onUnresolvedPage,
            pendingImageAttachments: viewModel.draft.images,
            onRemovePendingImage: viewModel.removeProjectMaterial,
            resolveImageURL: { viewModel.chatImageAttachmentUseCase?.resolveURL(relativePath: $0) },
            isShortcutActive: viewModel.isChatDrawerVisible, hasExcludedProjectSources: viewModel.hasExcludedSources,
            activeToolSteps: viewModel.activeToolSteps, agentToolsSummary: viewModel.agentToolsSummary,
            allowToolCalls: viewModel.allowToolCalls,
            onToggleAllowToolCalls: { viewModel.allowToolCalls = $0 },
            onRefreshTools: { await viewModel.refreshAgentToolsStatus() },
            projectControls: controls,
            onAddImage: {
                do {
                    if let data = try ChatImagePicker.choosePNG() { viewModel.addProjectImage(data) }
                } catch { viewModel.errorMessage = error.localizedDescription }
            },
            onPasteImage: { viewModel.addProjectImage($0) }
        )
    }

    private var controls: ProjectChatControls {
        let focus = navigation.focusedFile
        let capture: (@MainActor () -> Void)?
        if focus?.canUseInChat == true && focus?.isPDF == true {
            capture = { navigation.requestCapture() }
        } else {
            capture = nil
        }
        return ProjectChatControls(
            scope: viewModel.draft.scope, onChangeScope: { viewModel.draft.scope = $0 },
            focus: focus?.canUseInChat == true ? navigation.current : nil,
            sourceName: { navigation.file(at: $0)?.title ?? "来源不可用" },
            onJump: { open($0) }, onRemove: viewModel.removeProjectMaterial,
            onSave: { message in
                let question = viewModel.chatMessages.prefix { $0.id != message.id }.last { $0.role == .user }
                let content = await noteEditor.getContentIfReady()
                let saved = await viewModel.saveProjectChatMessageToNote(
                    ProjectCitations.noteMarkdown(for: message), liveNoteContent: content, question: question?.content
                )
                if saved { navigation.showNotes() }
                return saved
            },
            canCompare: { location in
                guard let focus, let source = navigation.file(at: location) else { return false }
                return focus.id != source.id
            },
            onCompare: { jump(to: $0, alongside: true) },
            fileCount: navigation.files.filter(\.canUseInChat).count,
            onCapture: capture,
            onShowReference: { ref in
                open(ProjectReadingLocation(paperID: ref.paperID, attachmentID: ref.attachmentID, pageIndex: ref.pageStart),
                     excerpt: ref.quote, rects: ref.selectionRects ?? [])
            }
        )
    }

    private func jump(to entry: ChatContextTraceEntry, alongside: Bool = false) {
        guard let location = entry.location else {
            if entry.sourceType == .projectNote { navigation.showNotes() }
            else if let page = entry.pageStart { onUnresolvedPage(page) }
            return
        }
        let reference = entry.sourceType == .currentSelection
            ? viewModel.chatMessages.lazy.flatMap(\.contextRefs).first { $0.id == entry.id } : nil
        open(location, alongside: alongside, excerpt: reference?.quote ?? entry.evidence?.excerpt ?? "",
             rects: reference?.selectionRects ?? [])
    }

    private func open(_ location: ProjectReadingLocation, alongside: Bool = false, excerpt: String = "", rects: [NormalizedPDFRect] = []) {
        if !navigation.open(location, alongside: alongside, excerpt: excerpt, rects: rects) {
            viewModel.errorMessage = "来源已移除，无法在这个项目中打开。"
        }
    }
}
