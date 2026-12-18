import Foundation
import GRDB

/// Synthetic measurements only. Do not use the spike schema for learner data.
public struct ProbeRow: Equatable, Sendable {
    public let id: Int64
    public let label: String
    public let count: Int
}

public enum ProbeError: Error, Equatable {
    case notFound
    case unknownSchema
}

/// One owner/queue per database file. GRDB serializes calls and wraps each write in
/// a transaction. Synchronous because this is an isolated storage spike, not a UI API.
public struct ProbeRepository: Sendable {
    private let queue: DatabaseQueue

    public init(fileURL: URL) throws {
        let writer = try DatabaseQueue(path: fileURL.path)
        let migrator = Self.makeMigrator()
        // Do not try to downgrade a newer schema or reset a damaged database.
        let validPrefix = try writer.read { db in
            let applied = try migrator.appliedIdentifiers(db)
            return applied == Set(migrator.migrations.prefix(applied.count))
        }
        guard validPrefix else { throw ProbeError.unknownSchema }
        try migrator.migrate(writer)
        queue = writer
    }

    static func makeMigrator() -> DatabaseMigrator {
        var migrator = DatabaseMigrator()
        migrator.registerMigration("probe-v1") { db in
            try db.execute(sql: """
                CREATE TABLE probe (
                    id INTEGER PRIMARY KEY AUTOINCREMENT,
                    label TEXT NOT NULL
                )
                """)
        }
        migrator.registerMigration("probe-v2") { db in
            try db.execute(sql: "ALTER TABLE probe ADD COLUMN count INTEGER NOT NULL DEFAULT 0")
        }
        return migrator
    }

    public func create(label: String) throws -> Int64 {
        try queue.write { db in
            try db.execute(sql: "INSERT INTO probe (label) VALUES (?)", arguments: [label])
            return db.lastInsertedRowID
        }
    }

    public func row(_ id: Int64) throws -> ProbeRow? {
        try queue.read { db in
            guard let row = try Row.fetchOne(db,
                sql: "SELECT id, label, count FROM probe WHERE id = ?", arguments: [id])
            else { return nil }
            return ProbeRow(id: row["id"], label: row["label"], count: row["count"])
        }
    }

    public func rename(_ id: Int64, to label: String) throws {
        try queue.write { db in
            try db.execute(sql: "UPDATE probe SET label = ? WHERE id = ?", arguments: [label, id])
            guard db.changesCount == 1 else { throw ProbeError.notFound }
        }
    }

    public func increment(_ id: Int64) throws {
        try queue.write { db in
            try db.execute(sql: "UPDATE probe SET count = count + 1 WHERE id = ?", arguments: [id])
            guard db.changesCount == 1 else { throw ProbeError.notFound }
        }
    }

    public func delete(_ id: Int64) throws {
        try queue.write { db in
            try db.execute(sql: "DELETE FROM probe WHERE id = ?", arguments: [id])
            guard db.changesCount == 1 else { throw ProbeError.notFound }
        }
    }
}
