import Foundation

extension LocalFileStorageService {
    struct ExportDestination: LibraryExportStorage {
        func writeBibliography(_ text: String, to url: URL) throws {
            try text.write(to: url, atomically: true, encoding: .utf8)
        }

        func beginMarkdownExport(in directory: URL) throws -> any MarkdownExportBatch {
            try LocalMarkdownExportBatch(directory: directory)
        }
    }
}

public extension ExportLibraryUseCase {
    init(paperNoteRepository: PaperNoteRepository, paperNoteStorage: any PaperNoteStorage) {
        self.init(paperNoteRepository: paperNoteRepository, paperNoteStorage: paperNoteStorage,
                  storage: LocalFileStorageService.ExportDestination())
    }
}

private final class LocalMarkdownExportBatch: MarkdownExportBatch {
    private let directory: URL
    private let temporary: URL
    private var staged: [(url: URL, name: String)] = []
    private let files = FileManager.default

    init(directory: URL) throws {
        self.directory = directory
        temporary = directory.appendingPathComponent(".PaperReader-" + UUID().uuidString, isDirectory: true)
        try files.createDirectory(at: temporary, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    }

    deinit { try? files.removeItem(at: temporary) }

    func stage(_ text: String, name: String) throws {
        let url = temporary.appendingPathComponent(UUID().uuidString)
        try text.write(to: url, atomically: true, encoding: .utf8)
        staged.append((url, Self.safeName(name)))
    }

    func publish() throws {
        for (url, name) in staged {
            var number = 1
            while true {
                let suffix = number == 1 ? "" : " (\(number))"
                let destination = directory.appendingPathComponent("\(name)\(suffix).md")
                // 目标目录可能是用户一直在编辑的笔记库，保留已有文件和软链接。
                if files.fileExists(atPath: destination.path) {
                    let type = try files.attributesOfItem(atPath: destination.path)[.type] as? FileAttributeType
                    if type == .typeRegular && files.contentsEqual(atPath: url.path, andPath: destination.path) { break }
                    number += 1
                    continue
                }
                try files.moveItem(at: url, to: destination)
                break
            }
        }
    }

    private static func safeName(_ name: String) -> String {
        let invalid = CharacterSet(charactersIn: "/\\:*?\"<>|").union(.controlCharacters)
        let cleaned = name.components(separatedBy: invalid).joined(separator: "_")
            .trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: ".")))
        var result = ""
        for character in cleaned {
            guard result.utf8.count + character.utf8.count <= 220 else { break }
            result.append(character)
        }
        return result.isEmpty ? "Untitled" : result
    }
}
