import Foundation

public protocol ProjectSourcePreferenceRepository: Sendable {
    func preferences(projectID: String) async throws -> [ProjectSourcePreference]
    func setSourceExcluded(
        projectID: String,
        paperID: String,
        attachmentID: String,
        sourceKind: PaperTextSourceKind,
        isExcluded: Bool
    ) async throws
}
