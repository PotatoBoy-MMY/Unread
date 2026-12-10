import Foundation

public struct RenamePaperUseCase: Sendable {
    private let paperRepository: PaperRepository

    public init(paperRepository: PaperRepository) {
        self.paperRepository = paperRepository
    }

    public func execute(paperID: String, newTitle: String) async throws -> Paper {
        guard var paper = try await paperRepository.find(id: paperID) else {
            throw AppError.notFound("未找到指定论文条目。")
        }

        let trimmedTitle = newTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedTitle.isEmpty else {
            throw AppError.validation("条目名不能为空。")
        }

        guard paper.title != trimmedTitle else {
            return paper
        }

        paper.title = trimmedTitle
        paper.updatedAt = Date()
        try await paperRepository.update(paper)
        return paper
    }
}
