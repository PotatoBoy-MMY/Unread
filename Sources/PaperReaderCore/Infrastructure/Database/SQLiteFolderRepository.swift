import Foundation

public final class SQLiteFolderRepository: FolderRepository, @unchecked Sendable {
    private let database: SQLiteDatabase

    public init(database: SQLiteDatabase) {
        self.database = database
    }

    public func insert(_ folder: Folder) async throws {
        try database.execute(
            """
            INSERT INTO folders (id, name, parent_folder_id, sort_order, created_at, updated_at)
            VALUES (?, ?, ?, ?, ?, ?);
            """,
            bindings: folder.bindings
        )
    }

    public func update(_ folder: Folder) async throws {
        try database.execute(
            """
            UPDATE folders
            SET name = ?, parent_folder_id = ?, sort_order = ?, updated_at = ?
            WHERE id = ?;
            """,
            bindings: [
                .text(folder.name),
                folder.parentFolderID.map { .text($0) } ?? .null,
                .int(Int64(folder.sortOrder)),
                .text(DateCoding.encode(Date())),
                .text(folder.id)
            ]
        )
    }

    public func delete(id: String) async throws {
        try database.execute(
            "DELETE FROM folders WHERE id = ?;",
            bindings: [.text(id)]
        )
    }

    public func find(id: String) async throws -> Folder? {
        let rows = try database.query(
            "SELECT * FROM folders WHERE id = ? LIMIT 1;",
            bindings: [.text(id)]
        )
        return try rows.first.map(Folder.fromRow)
    }

    public func list() async throws -> [Folder] {
        let rows = try database.query(
            "SELECT * FROM folders ORDER BY sort_order ASC, created_at ASC;"
        )
        return try rows.map(Folder.fromRow)
    }

    public func children(of parentID: String?) async throws -> [Folder] {
        if let parentID {
            let rows = try database.query(
                "SELECT * FROM folders WHERE parent_folder_id = ? ORDER BY sort_order ASC;",
                bindings: [.text(parentID)]
            )
            return try rows.map(Folder.fromRow)
        } else {
            let rows = try database.query(
                "SELECT * FROM folders WHERE parent_folder_id IS NULL ORDER BY sort_order ASC;"
            )
            return try rows.map(Folder.fromRow)
        }
    }

    public func addPaper(folderID: String, paperID: String) async throws {
        try database.execute(
            """
            INSERT OR IGNORE INTO paper_folders (folder_id, paper_id, created_at)
            VALUES (?, ?, ?);
            """,
            bindings: [.text(folderID), .text(paperID), .text(DateCoding.encode(Date()))]
        )
    }

    public func removePaper(folderID: String, paperID: String) async throws {
        try database.execute(
            "DELETE FROM paper_folders WHERE folder_id = ? AND paper_id = ?;",
            bindings: [.text(folderID), .text(paperID)]
        )
    }

    public func reassignPaper(_ paperID: String, removingFrom sources: [String], addingTo destination: String?) async throws {
        try database.executeTransaction { tx in
            if let destination {
                try tx.execute(
                    "INSERT OR IGNORE INTO paper_folders (folder_id, paper_id, created_at) VALUES (?, ?, ?);",
                    bindings: [.text(destination), .text(paperID), .text(DateCoding.encode(Date()))]
                )
            }
            for source in sources where source != destination {
                try tx.execute("DELETE FROM paper_folders WHERE folder_id = ? AND paper_id = ?;",
                               bindings: [.text(source), .text(paperID)])
            }
        }
    }

    public func paperIDs(folderID: String) async throws -> [String] {
        let rows = try database.query(
            "SELECT paper_id FROM paper_folders WHERE folder_id = ?;",
            bindings: [.text(folderID)]
        )
        return rows.compactMap { $0.optionalText("paper_id") }
    }
}

private extension Folder {
    var bindings: [SQLiteBinding] {
        [
            .text(id),
            .text(name),
            parentFolderID.map { .text($0) } ?? .null,
            .int(Int64(sortOrder)),
            .text(DateCoding.encode(createdAt)),
            .text(DateCoding.encode(updatedAt))
        ]
    }

    static func fromRow(_ row: [String: SQLiteValue]) throws -> Folder {
        Folder(
            id: try row.requiredText("id"),
            name: try row.requiredText("name"),
            parentFolderID: row.optionalText("parent_folder_id"),
            sortOrder: row.optionalInt("sort_order") ?? 0,
            createdAt: DateCoding.decode(try row.requiredText("created_at")),
            updatedAt: DateCoding.decode(try row.requiredText("updated_at"))
        )
    }
}
