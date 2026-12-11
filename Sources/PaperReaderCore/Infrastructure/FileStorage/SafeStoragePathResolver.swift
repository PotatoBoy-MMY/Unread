//
//  SafeStoragePathResolver.swift
//  PaperReaderCore
//
//  作用：安全解析相对应用支持目录的存储路径，防止路径遍历及经由中间软链接向目录外部逃逸。
//  运行：由 LocalFileStorageService、LocalPaperNoteStorage、LocalProjectNoteStorage 等仓储调用。
//  输入：相对存储根目录的路径字符串（relativePath）。
//  输出：校验通过后的标准化绝对文件 URL；若存在非法路径段或逃逸行为则抛出 AppError.fileStorage。
//  注意事项：即使目标叶文件尚不存在，也会沿祖先路径检测并解析符号链接，防止悬空或新建文件经由软链接目录越界。
//

import Foundation
#if canImport(Darwin)
import Darwin
#endif

struct SafeStoragePathResolver: Sendable {
    private let baseURL: URL
    private static let maxSymlinkResolutions = 40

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
        let containedURL = try resolvingSymlinksIncludingNonexistentTail(for: standardized)
        let containedBaseURL = baseURL.resolvingSymlinksInPath().standardizedFileURL

        guard isContained(containedURL, in: containedBaseURL) else {
            throw AppError.fileStorage("Storage path escapes the application storage directory.")
        }

        return standardized
    }

    private func resolvingSymlinksIncludingNonexistentTail(for url: URL) throws -> URL {
        var cursor = url.standardizedFileURL
        var tailComponents: [String] = []
        var resolutionCount = 0

        while true {
            var statBuffer = stat()
            if lstat(cursor.path, &statBuffer) == 0 {
                let isSymlink = (statBuffer.st_mode & S_IFMT) == S_IFLNK
                let resolvedCursor: URL
                if isSymlink {
                    let systemResolved = cursor.resolvingSymlinksInPath().standardizedFileURL
                    if systemResolved.path != cursor.path {
                        resolvedCursor = systemResolved
                    } else {
                        resolutionCount += 1
                        guard resolutionCount <= Self.maxSymlinkResolutions else {
                            throw AppError.fileStorage("Storage path contains excessive symlink indirection.")
                        }
                        let destination = try FileManager.default.destinationOfSymbolicLink(atPath: cursor.path)
                        let nextTarget: URL
                        if destination.hasPrefix("/") {
                            nextTarget = URL(fileURLWithPath: destination).standardizedFileURL
                        } else {
                            nextTarget = cursor.deletingLastPathComponent()
                                .appendingPathComponent(destination)
                                .standardizedFileURL
                        }
                        cursor = tailComponents.reversed().reduce(nextTarget) { partial, component in
                            partial.appendingPathComponent(component, isDirectory: false)
                        }.standardizedFileURL
                        tailComponents.removeAll()
                        continue
                    }
                } else {
                    resolvedCursor = cursor.resolvingSymlinksInPath().standardizedFileURL
                }

                return tailComponents.reversed().reduce(resolvedCursor) { partial, component in
                    partial.appendingPathComponent(component, isDirectory: false)
                }.standardizedFileURL
            }

            let parent = cursor.deletingLastPathComponent().standardizedFileURL
            if parent.path == cursor.path || cursor.path == "/" {
                return url.standardizedFileURL
            }
            tailComponents.append(cursor.lastPathComponent)
            cursor = parent
        }
    }

    private func isContained(_ url: URL, in baseURL: URL) -> Bool {
        let path = url.path
        let basePath = baseURL.path
        let basePrefix = basePath.hasSuffix("/") ? basePath : basePath + "/"
        return path.hasPrefix(basePrefix)
    }
}
