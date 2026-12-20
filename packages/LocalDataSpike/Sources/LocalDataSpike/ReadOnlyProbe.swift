import Foundation
import GRDB

extension ProbeRepository {
    /// Inspect an existing probe database without creating, migrating, or repairing
    /// it. The P1 manual relaunch check must not manufacture its own evidence.
    public static func readOnlyRow(_ id: Int64, at fileURL: URL) throws -> ProbeRow? {
        var configuration = Configuration()
        configuration.readonly = true
        let queue = try DatabaseQueue(path: fileURL.path, configuration: configuration)
        return try queue.read { db in
            let migrator = makeMigrator()
            guard try migrator.appliedIdentifiers(db) == Set(migrator.migrations) else {
                throw ProbeError.unknownSchema
            }
            guard let row = try Row.fetchOne(db,
                sql: "SELECT id, label, count FROM probe WHERE id = ?", arguments: [id]) else { return nil }
            return ProbeRow(id: row["id"], label: row["label"], count: row["count"])
        }
    }
}
