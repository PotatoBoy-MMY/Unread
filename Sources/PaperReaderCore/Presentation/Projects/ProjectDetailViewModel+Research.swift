import Foundation

@MainActor
extension ProjectDetailViewModel {
    convenience init(projectID: String, container: AppContainer, sender: SendChatMessageUseCase? = nil) {
        self.init(
            projectID: projectID,
            loadProjectDetailUseCase: container.loadProjectDetailUseCase,
            updateProjectUseCase: container.updateProjectUseCase,
            deleteProjectUseCase: container.deleteProjectUseCase,
            listPapersUseCase: container.listPapersUseCase,
            listFoldersUseCase: container.listFoldersUseCase,
            listPapersInFolderUseCase: container.listPapersInFolderUseCase,
            addPaperToProjectUseCase: container.addPaperToProjectUseCase,
            addPapersToProjectUseCase: container.addPapersToProjectUseCase,
            setProjectMainPaperUseCase: container.setProjectMainPaperUseCase,
            reorderProjectPapersUseCase: container.reorderProjectPapersUseCase,
            removePaperFromProjectUseCase: container.removePaperFromProjectUseCase,
            loadProjectNoteUseCase: container.loadProjectNoteUseCase,
            saveProjectNoteUseCase: container.saveProjectNoteUseCase,
            listProjectSourceIndexStatusUseCase: container.listProjectSourceIndexStatusUseCase,
            setProjectSourceExclusionUseCase: container.setProjectSourceExclusionUseCase,
            warmProjectTextIndexesUseCase: container.warmProjectTextIndexesUseCase,
            rebuildPaperTextIndexUseCase: container.rebuildPaperTextIndexUseCase,
            loadChatUseCase: container.loadChatUseCase,
            createChatSessionUseCase: container.createChatSessionUseCase,
            saveChatSessionConfigurationUseCase: container.saveChatSessionConfigurationUseCase,
            sendChatMessageUseCase: sender ?? container.sendChatMessageUseCase,
            listChatSessionsUseCase: container.listChatSessionsUseCase,
            switchChatSessionUseCase: container.switchChatSessionUseCase,
            renameChatSessionUseCase: container.renameChatSessionUseCase,
            generateChatSessionTitleUseCase: container.generateChatSessionTitleUseCase,
            deleteChatSessionUseCase: container.deleteChatSessionUseCase,
            loadModelProfilesUseCase: container.loadModelProfilesUseCase,
            listSkillsUseCase: container.listSkillsUseCase,
            exportLibraryUseCase: container.exportLibraryUseCase,
            loadChatPreferencesUseCase: container.loadChatPreferencesUseCase,
            saveChatPreferencesUseCase: container.saveChatPreferencesUseCase,
            loadAgentToolsStatusUseCase: container.loadAgentToolsStatusUseCase,
            chatImageAttachmentUseCase: container.chatImageAttachmentUseCase
        )
    }

    var workspaceFiles: [ProjectWorkspaceFile] {
        projectPaperRows.flatMap { row in
            (sourceIndexStatusesByPaperID[row.id] ?? []).compactMap(ProjectWorkspaceFile.init)
        }
    }

    func addProjectSelection(_ selection: PDFSelectionContext) {
        guard !isChangingChat, !isDeletingProject else { return }
        guard !selection.selectedText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        let location = ProjectReadingLocation(paperID: selection.paperID, attachmentID: selection.attachmentID)
        guard canReference(location) else { return }
        let ref = ContextReference(selection: selection)
        if !draft.references.contains(where: {
            $0.id == ref.id || ($0.paperID == ref.paperID && $0.attachmentID == ref.attachmentID
                && $0.pageStart == ref.pageStart && $0.pageEnd == ref.pageEnd && $0.quote == ref.quote
                && $0.selectionRects == ref.selectionRects)
        }) {
            draft.references.append(ref)
        }
        isChatDrawerVisible = true
    }

    func addProjectImage(_ data: Data, from location: ProjectReadingLocation? = nil) {
        guard !isChangingChat, !isDeletingProject, let chatImageAttachmentUseCase else { return }
        guard !data.isEmpty, data.count <= 32 * 1024 * 1024 else {
            errorMessage = "请选择不超过 32 MB 的有效图片。"
            return
        }
        if let location, !canReference(location) { return }
        do {
            let label = location.flatMap { point in
                workspaceFiles.first { $0.id == point.attachmentID }.map { file in
                    file.title + (point.pageIndex.map { " · p.\($0 + 1)" } ?? "")
                }
            }
            let image = try chatImageAttachmentUseCase.saveImage(
                data: data, paperID: nil, caption: label ?? "图片", sourceLocation: location
            )
            draft.images.append(image)
            isChatDrawerVisible = true
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func removeProjectMaterial(_ id: String) {
        draft.references.removeAll { $0.id == id }
        draft.images.removeAll { $0.id == id }
        if draft.references.isEmpty && draft.images.isEmpty { draft.scope = .project }
    }

    private func canReference(_ location: ProjectReadingLocation) -> Bool {
        let file = workspaceFiles.first {
            $0.paperID == location.paperID && (location.attachmentID == nil ? $0.isPrimary : location.attachmentID == $0.id)
        }
        guard file?.canUseInChat == true else {
            errorMessage = file?.isExcluded == true ? "该文件已从项目 AI 中排除。" : "该文件不可用。"
            return false
        }
        return true
    }
}
