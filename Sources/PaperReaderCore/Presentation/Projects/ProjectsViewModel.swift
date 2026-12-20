//
//  ProjectsViewModel.swift
//  PaperReaderCore
//
//  作用：管理「项目」列表页面状态，负责研究项目加载、搜索过滤、论文数量与主论文摘要展示、新建、编辑与删除。
//  运行：由 RootView 创建并传入 ProjectsView 驱动渲染与交互。
//  输入：用户输入的项目名、描述、搜索词、主论文 ID 与来自 AppContainer 的项目/论文用例。
//  输出：可观察的项目列表、主论文标题与篇数映射、可选主论文清单及操作状态提示。
//  注意事项：刷新列表使用请求令牌防止并发乱序覆盖；变更成功后广播 paperReaderProjectsDidChange 通知。
//

import Foundation

@MainActor
final class ProjectsViewModel: ObservableObject {
    @Published private(set) var projects: [ResearchProject] = []
    @Published private(set) var paperCountsByProjectID: [String: Int] = [:]
    @Published private(set) var mainPaperTitlesByProjectID: [String: String] = [:]
    @Published var searchText = ""
    @Published var newProjectName = ""
    @Published var newProjectDescription = ""
    @Published var editingProjectID: String?
    @Published var editingProjectName = ""
    @Published var editingProjectDescription = ""
    @Published var selectedMainPaperID: String?
    @Published private(set) var availablePapers: [Paper] = []
    @Published private(set) var isLoading = false
    @Published private(set) var isCreating = false
    @Published private(set) var isSavingEdit = false
    @Published var errorMessage: String?

    private let listProjectsUseCase: ListProjectsUseCase
    private let createProjectUseCase: CreateProjectUseCase
    private let updateProjectUseCase: UpdateProjectUseCase
    private let deleteProjectUseCase: DeleteProjectUseCase
    private let listPapersUseCase: ListPapersUseCase
    private let loadProjectDetailUseCase: LoadProjectDetailUseCase?
    private var loadRequestToken = UUID()

    init(
        listProjectsUseCase: ListProjectsUseCase,
        createProjectUseCase: CreateProjectUseCase,
        updateProjectUseCase: UpdateProjectUseCase,
        deleteProjectUseCase: DeleteProjectUseCase,
        listPapersUseCase: ListPapersUseCase,
        loadProjectDetailUseCase: LoadProjectDetailUseCase? = nil
    ) {
        self.listProjectsUseCase = listProjectsUseCase
        self.createProjectUseCase = createProjectUseCase
        self.updateProjectUseCase = updateProjectUseCase
        self.deleteProjectUseCase = deleteProjectUseCase
        self.listPapersUseCase = listPapersUseCase
        self.loadProjectDetailUseCase = loadProjectDetailUseCase
    }

    var filteredProjects: [ResearchProject] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !query.isEmpty else {
            return projects
        }
        return projects.filter { project in
            if project.name.lowercased().contains(query) {
                return true
            }
            if let description = project.description?.lowercased(), description.contains(query) {
                return true
            }
            if let mainTitle = mainPaperTitlesByProjectID[project.id]?.lowercased(), mainTitle.contains(query) {
                return true
            }
            return false
        }
    }

    func load() async {
        let token = UUID()
        loadRequestToken = token
        isLoading = true
        defer {
            if loadRequestToken == token {
                isLoading = false
            }
        }
        do {
            async let projectsResult = listProjectsUseCase.execute()
            async let papersResult = listPapersUseCase.execute()
            let loadedProjects = try await projectsResult
            let loadedPapers = try await papersResult
            try Task.checkCancellation()
            guard loadRequestToken == token else { return }

            let paperTitlesByID = Dictionary(uniqueKeysWithValues: loadedPapers.map { ($0.id, $0.title) })
            var mainTitles: [String: String] = [:]
            for project in loadedProjects where !project.mainPaperID.isEmpty {
                if let title = paperTitlesByID[project.mainPaperID] {
                    mainTitles[project.id] = title
                }
            }

            var counts: [String: Int] = [:]
            if let loadProjectDetailUseCase {
                await withTaskGroup(of: (String, Int?).self) { group in
                    for project in loadedProjects {
                        let id = project.id
                        group.addTask {
                            let detail = try? await loadProjectDetailUseCase.execute(projectID: id)
                            return (id, detail?.papers.count)
                        }
                    }
                    for await (id, count) in group {
                        if let count {
                            counts[id] = count
                        }
                    }
                }
            }
            try Task.checkCancellation()
            guard loadRequestToken == token else { return }

            projects = loadedProjects
            availablePapers = loadedPapers
            mainPaperTitlesByProjectID = mainTitles
            paperCountsByProjectID = counts
            if let selectedMainPaperID,
               !availablePapers.contains(where: { $0.id == selectedMainPaperID }) {
                self.selectedMainPaperID = nil
            }
        } catch is CancellationError {
            return
        } catch {
            if loadRequestToken == token {
                errorMessage = error.localizedDescription
            }
        }
    }

    @discardableResult
    func createProject() async -> ResearchProject? {
        guard !isCreating else {
            return nil
        }
        let trimmedName = newProjectName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedName.isEmpty else {
            errorMessage = "项目名称不能为空。"
            return nil
        }
        guard let mainPaperID = selectedMainPaperID, !mainPaperID.isEmpty else {
            errorMessage = "请选择一篇论文作为主论文"
            return nil
        }
        isCreating = true
        defer { isCreating = false }
        do {
            let created = try await createProjectUseCase.execute(
                name: trimmedName,
                description: newProjectDescription,
                mainPaperID: mainPaperID
            )
            newProjectName = ""
            newProjectDescription = ""
            selectedMainPaperID = nil
            await load()
            NotificationCenter.default.post(name: .paperReaderProjectsDidChange, object: nil)
            return created
        } catch {
            errorMessage = error.localizedDescription
            return nil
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
        guard !isSavingEdit, let editingProjectID else {
            return
        }
        isSavingEdit = true
        defer { isSavingEdit = false }
        do {
            _ = try await updateProjectUseCase.execute(
                projectID: editingProjectID,
                name: editingProjectName,
                description: editingProjectDescription
            )
            cancelEditing()
            await load()
            NotificationCenter.default.post(name: .paperReaderProjectsDidChange, object: nil)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    @discardableResult
    func deleteProject(_ projectID: String) async -> Bool {
        do {
            try await deleteProjectUseCase.execute(projectID: projectID)
            NoteEditorScope.project(projectID).forget()
            if editingProjectID == projectID {
                cancelEditing()
            }
            await load()
            NotificationCenter.default.post(name: .paperReaderProjectsDidChange, object: nil)
            return true
        } catch {
            errorMessage = error.localizedDescription
            return false
        }
    }
}
