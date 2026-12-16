import Foundation

// MARK: - 创建论文笔记

/// 创建论文笔记用例 — 验证论文存在后新建一条空笔记
public struct CreatePaperNoteUseCase: Sendable {
    private let paperNoteRepository: PaperNoteRepository
    private let paperNoteStorage: PaperNoteStorage
    private let paperRepository: PaperRepository

    public init(
        paperNoteRepository: PaperNoteRepository,
        paperNoteStorage: PaperNoteStorage,
        paperRepository: PaperRepository
    ) {
        self.paperNoteRepository = paperNoteRepository
        self.paperNoteStorage = paperNoteStorage
        self.paperRepository = paperRepository
    }

    /// 为指定论文创建一条新笔记
    /// - Parameters:
    ///   - paperID: 论文 ID
    ///   - title: 笔记标题（默认 "笔记"）
    /// - Returns: 创建好的 PaperNote 实体
    public func execute(paperID: String, title: String? = nil) async throws -> PaperNote {
        // 验证论文存在
        guard try await paperRepository.find(id: paperID) != nil else {
            throw AppError.notFound("未找到指定论文。")
        }

        let noteID = UUID().uuidString
        let now = Date()
        let relativePath = paperNoteStorage.defaultRelativePath(paperID: paperID, noteID: noteID)
        let note = PaperNote(
            id: noteID,
            paperID: paperID,
            title: title ?? "笔记",
            relativePath: relativePath,
            createdAt: now,
            updatedAt: now
        )

        // 保存空内容到文件
        try paperNoteStorage.save(content: "", relativePath: relativePath)
        do {
            try await paperNoteRepository.insert(note)
        } catch {
            try? paperNoteStorage.delete(relativePath: relativePath)
            throw error
        }
        return note
    }
}

// MARK: - 列出论文笔记

/// 列出论文笔记用例 — 返回指定论文下的所有笔记
public struct ListPaperNotesUseCase: Sendable {
    private let paperNoteRepository: PaperNoteRepository

    public init(paperNoteRepository: PaperNoteRepository) {
        self.paperNoteRepository = paperNoteRepository
    }

    public func execute(paperID: String) async throws -> [PaperNote] {
        try await paperNoteRepository.list(paperID: paperID)
    }
}

// MARK: - 更新论文笔记

/// 更新论文笔记用例 — 更新标题和/或内容
public struct UpdatePaperNoteUseCase: Sendable {
    private let writer = ContentWriter()

    /// 同一论文的多个阅读标签共享写入器，将版本比较和文件写入放在同一操作中。
    private actor ContentWriter {
        func write(_ content: String, replacing base: String?, at path: String, storage: PaperNoteStorage) throws -> Bool {
            if let base {
                let stored = try storage.read(relativePath: path)
                guard stored != content else { return true }
                guard stored == base else { return false }
            }
            try storage.save(content: content, relativePath: path)
            return true
        }
    }

    private let paperNoteRepository: PaperNoteRepository
    private let paperNoteStorage: PaperNoteStorage

    public init(
        paperNoteRepository: PaperNoteRepository,
        paperNoteStorage: PaperNoteStorage
    ) {
        self.paperNoteRepository = paperNoteRepository
        self.paperNoteStorage = paperNoteStorage
    }

    /// 更新笔记的标题和/或内容
    /// - Parameters:
    ///   - noteID: 笔记 ID
    ///   - title: 新标题（传 nil 表示不更新标题）
    ///   - content: 新内容（传 nil 表示不更新内容）
    /// - Returns: 更新后的 PaperNote 实体
    public func execute(
        noteID: String, title: String?, content: String?, replacing base: String? = nil
    ) async throws -> PaperNote {
        guard var note = try await paperNoteRepository.find(id: noteID) else {
            throw AppError.notFound("未找到指定笔记。")
        }

        // 更新标题（如提供）
        if let title {
            note.title = title
        }
        // 保存内容到文件（如提供）
        if let content, try await !writer.write(content, replacing: base, at: note.relativePath, storage: paperNoteStorage) {
            let id = UUID().uuidString
            let now = Date()
            let path = paperNoteStorage.defaultRelativePath(paperID: note.paperID, noteID: id)
            let copy = PaperNote(id: id, paperID: note.paperID, title: "\(note.title)（冲突副本）",
                                 relativePath: path, createdAt: now, updatedAt: now)
            try paperNoteStorage.save(content: content, relativePath: path)
            do {
                try await paperNoteRepository.insert(copy)
                return copy
            } catch {
                try? paperNoteStorage.delete(relativePath: path)
                throw error
            }
        }
        note.updatedAt = Date()
        try await paperNoteRepository.update(note)
        return note
    }
}

// MARK: - 删除论文笔记

/// 删除论文笔记用例 — 同时删除文件和数据库记录
public struct DeletePaperNoteUseCase: Sendable {
    private let paperNoteRepository: PaperNoteRepository
    private let paperNoteStorage: PaperNoteStorage

    public init(
        paperNoteRepository: PaperNoteRepository,
        paperNoteStorage: PaperNoteStorage
    ) {
        self.paperNoteRepository = paperNoteRepository
        self.paperNoteStorage = paperNoteStorage
    }

    public func execute(noteID: String) async throws {
        // 先查笔记获取路径
        guard let note = try await paperNoteRepository.find(id: noteID) else {
            throw AppError.notFound("未找到指定笔记。")
        }
        try await paperNoteRepository.delete(id: noteID)
        do {
            try paperNoteStorage.delete(relativePath: note.relativePath)
        } catch {
            try await paperNoteRepository.insert(note)
            throw error
        }
    }
}

// MARK: - 加载论文笔记内容

/// 加载论文笔记内容用例 — 返回笔记元数据 + 文件内容
public struct LoadPaperNoteContentUseCase: Sendable {
    private let paperNoteRepository: PaperNoteRepository
    private let paperNoteStorage: PaperNoteStorage

    public init(
        paperNoteRepository: PaperNoteRepository,
        paperNoteStorage: PaperNoteStorage
    ) {
        self.paperNoteRepository = paperNoteRepository
        self.paperNoteStorage = paperNoteStorage
    }

    /// 加载笔记的元数据和文件内容
    /// - Parameter noteID: 笔记 ID
    /// - Returns: 元组 (PaperNote, String 文件内容)
    public func execute(noteID: String) async throws -> (PaperNote, String) {
        guard let note = try await paperNoteRepository.find(id: noteID) else {
            throw AppError.notFound("未找到指定笔记。")
        }
        let content = try paperNoteStorage.read(relativePath: note.relativePath)
        return (note, content)
    }
}
