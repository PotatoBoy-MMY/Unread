import Foundation

struct SafeStoragePathResolver: Sendable {
    private let baseURL: URL

    init(baseURL: URL) {
        self.baseURL = baseURL.standardizedFileURL
    }

    func resolve(relativePath: String) throws -> URL {
        guard !relativePath.isEmpty else {
            throw AppError.fileStorage("Storage path cannot be empty.")
        }
        guard !relativePath.hasPrefix("/") else {
            throw AppError.fileStorage("Storage path must be relative.")
        }

        let components = relativePath.split(separator: "/", omittingEmptySubsequences: false)
        guard components.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." }) else {
            throw AppError.fileStorage("Storage path contains an invalid path component.")
        }

        let candidate = components.reduce(baseURL) { url, component in
            url.appendingPathComponent(String(component), isDirectory: false)
        }
        let standardized = candidate.standardizedFileURL
        let containedURL = standardized.resolvingSymlinksInPath()
        let containedBaseURL = baseURL.resolvingSymlinksInPath()

        guard isContained(containedURL, in: containedBaseURL) else {
            throw AppError.fileStorage("Storage path escapes the application storage directory.")
        }

        return standardized
    }

    private func isContained(_ url: URL, in baseURL: URL) -> Bool {
        let path = url.path
        let basePath = baseURL.path
        let basePrefix = basePath.hasSuffix("/") ? basePath : basePath + "/"
        return path.hasPrefix(basePrefix)
    }
}
