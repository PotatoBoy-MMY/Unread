import Foundation

package struct RecordReadingTimeUseCase: Sendable {
    let repository: any PaperReadingTimeRepository

    package init(repository: any PaperReadingTimeRepository) {
        self.repository = repository
    }

    @discardableResult
    package func execute(paperID: String, seconds: TimeInterval) async throws -> TimeInterval? {
        guard seconds.isFinite, seconds > 0 else {
            throw AppError.validation("阅读时长必须为正数。")
        }
        return try await repository.addReadingTime(paperID: paperID, seconds: seconds)
    }
}
