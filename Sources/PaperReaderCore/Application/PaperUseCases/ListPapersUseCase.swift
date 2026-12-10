import Foundation

public struct ListPapersUseCase: Sendable {
    private let paperRepository: PaperRepository

    public init(paperRepository: PaperRepository) {
        self.paperRepository = paperRepository
    }

    public func execute() async throws -> [Paper] {
        try await paperRepository.list()
    }
}
