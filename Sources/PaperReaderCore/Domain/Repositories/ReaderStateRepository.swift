import Foundation

public protocol ReaderStateRepository: Sendable {
    func state(paperID: String, attachmentID: String) async throws -> ReaderState?
    func save(_ state: ReaderState) async throws
}
