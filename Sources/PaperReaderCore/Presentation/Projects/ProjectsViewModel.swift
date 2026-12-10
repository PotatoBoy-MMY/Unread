//
//  ProjectsViewModel.swift
//  PaperReaderCore
//
//  作用：管理「项目」列表页面状态，负责研究项目加载、新建、重命名编辑、删除及主论文选择校验。
//  运行：由 RootView 创建并传入 ProjectsView 驱动渲染与交互。
//  输入：用户输入的项目名、描述、主论文 ID 与来自 AppContainer 的项目/论文用例。
//  输出：可观察的项目列表、可选主论文清单及校验与操作错误提示。
//  注意事项：刷新列表后若原选中的主论文已从库中删除，则自动清空 selectedMainPaperID。
//

import Foundation

@MainActor
final class ProjectsViewModel: ObservableObject {
    @Published private(set) var projects: [ResearchProject] = []
    @Published var newProjectName = ""
    @Published var newProjectDescription = ""
    @Published var editingProjectID: String?
    @Published var editingProjectName = ""
    @Published var editingProjectDescription = ""
    @Published var selectedMainPaperID: String?
    @Published private(set) var availablePapers: [Paper] = []
    @Published private(set) var isLoading = false
    @Published var errorMessage: String?

    private let listProjectsUseCase: ListProjectsUseCase
    private let createProjectUseCase: CreateProjectUseCase
    private let updateProjectUseCase: UpdateProjectUseCase
    private let deleteProjectUseCase: DeleteProjectUseCase
    private let listPapersUseCase: ListPapersUseCase

    init(
        listProjectsUseCase: ListProjectsUseCase,
        createProjectUseCase: CreateProjectUseCase,
        updateProjectUseCase: UpdateProjectUseCase,
        deleteProjectUseCase: DeleteProjectUseCase,
        listPapersUseCase: ListPapersUseCase
    ) {
        self.listProjectsUseCase = listProjectsUseCase
        self.createProjectUseCase = createProjectUseCase
        self.updateProjectUseCase = updateProjectUseCase
        self.deleteProjectUseCase = deleteProjectUseCase
        self.listPapersUseCase = listPapersUseCase
    }

    func load() async {
        isLoading = true
        defer { isLoading = false }
        do {
            // 并行加载项目列表和可用论文列表
            async let projectsResult = listProjectsUseCase.execute()
            async let papersResult = listPapersUseCase.execute()
            projects = try await projectsResult
            availablePapers = try await papersResult
            if let selectedMainPaperID,
               !availablePapers.contains(where: { $0.id == selectedMainPaperID }) {
                self.selectedMainPaperID = nil
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func createProject() async {
        guard let mainPaperID = selectedMainPaperID, !mainPaperID.isEmpty else {
            errorMessage = "请选择一篇论文作为主论文"
            return
        }
        do {
            _ = try await createProjectUseCase.execute(
                name: newProjectName,
                description: newProjectDescription,
                mainPaperID: mainPaperID
            )
            newProjectName = ""
            newProjectDescription = ""
            selectedMainPaperID = nil
            await load()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func beginEditing(_ project: ResearchProject) {
        editingProjectID = project.id
        editingProjectName = project.name
        editingProjectDescription = project.description ?? ""
    }

    func cancelEditing() {
        editingProjectID = nil
        editingProjectName = ""
        editingProjectDescription = ""
    }

    func saveEditing() async {
        guard let editingProjectID else {
            return
        }
        do {
            _ = try await updateProjectUseCase.execute(
                projectID: editingProjectID,
                name: editingProjectName,
                description: editingProjectDescription
            )
            cancelEditing()
            await load()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func deleteProject(_ projectID: String) async {
        do {
            try await deleteProjectUseCase.execute(projectID: projectID)
            if editingProjectID == projectID {
                cancelEditing()
            }
            await load()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
