import Foundation

public struct ResolveAttachmentFileUseCase: Sendable {
    private let fileStorageService: FileStorageService

    public init(fileStorageService: FileStorageService) {
        self.fileStorageService = fileStorageService
    }

    public func execute(attachment: Attachment) throws -> URL {
        try fileStorageService.resolve(relativePath: attachment.relativePath)
    }
}
