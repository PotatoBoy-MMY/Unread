import Foundation

public protocol ProjectRepository: Sendable {
    func insert(_ project: ResearchProject) async throws
    func update(_ project: ResearchProject) async throws
    func delete(id: String) async throws
    func list() async throws -> [ResearchProject]
    func find(id: String) async throws -> ResearchProject?
    func addPaper(projectID: String, paperID: String, role: ProjectPaperRole, orderIndex: Int) async throws
    func removePaper(projectID: String, paperID: String) async throws
    func papers(projectID: String) async throws -> [Paper]
    func paperRefs(projectID: String) async throws -> [ProjectPaperRef]
    func projects(containing paperID: String) async throws -> [ResearchProject]
    func projects(whereMainPaperIs paperID: String) async throws -> [ResearchProject]
}

