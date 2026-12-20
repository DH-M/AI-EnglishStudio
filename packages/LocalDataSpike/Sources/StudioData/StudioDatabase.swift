import Foundation
import GRDB
import StudioDomain

/// A single GRDB serial writer per open handle. SQLite constraints and transactions
/// are authoritative across handles. Do not create a queue per SwiftUI redraw.
public final class StudioDatabase: Sendable {
    let queue: DatabaseQueue

    public init(fileURL: URL) throws {
        queue = try translated {
            guard fileURL.isFileURL, fileURL.lastPathComponent.hasSuffix(".sqlite") else { throw StoreError.invalidInput }
            let fm = FileManager.default
            // Never claim a pre-existing zero-length, unmarked or unrelated database.
            // Only a missing file is eligible for initialization. Never delete/erase on error.
            if let attributes = try Self.existingAttributes(at: fileURL) {
                guard attributes[.type] as? FileAttributeType == .typeRegular,
                      (attributes[.size] as? NSNumber)?.int64Value ?? 0 > 0 else { throw StoreError.unsupportedSchema }
                var rc = Configuration(); rc.readonly = true; rc.busyMode = .timeout(5)
                let ro = try DatabaseQueue(path: fileURL.path, configuration: rc)
                try ro.read { try Self.recognize($0, allowEmpty: false) }
            } else {
                guard fm.fileExists(atPath: fileURL.deletingLastPathComponent().path) else { throw StoreError.unavailable }
            }
            var config = Configuration()
            config.foreignKeysEnabled = true
            config.busyMode = .timeout(5)
            let writer = try DatabaseQueue(path: fileURL.path, configuration: config)
            try writer.read { try Self.recognize($0, allowEmpty: true) }
            try StudioSchema.migrator().migrate(writer)
            try writer.read { db in
                try Self.recognize(db, allowEmpty: false)
                guard try Int.fetchOne(db, sql: "PRAGMA foreign_keys")==1,
                      try String.fetchOne(db,sql:"PRAGMA quick_check(1)")=="ok",
                      try Row.fetchOne(db,sql:"PRAGMA foreign_key_check")==nil else { throw StoreError.damaged }
                // Validate the owned schema, not just version metadata. This does not fetch learner records.
                let names = Set(try String.fetchAll(db, sql: "SELECT name FROM sqlite_schema WHERE type='table'"))
                guard Set(StudioDatabase.requiredTables).isSubset(of: names) else { throw StoreError.damaged }
            }
            return writer
        }
    }

    public init(readOnlyFileURL url: URL) throws {
        queue = try translated {
            guard url.isFileURL else { throw StoreError.invalidInput }
            guard let attrs = try Self.existingAttributes(at: url) else { throw StoreError.notFound }
            guard attrs[.type] as? FileAttributeType == .typeRegular else { throw StoreError.unsupportedSchema }
            var rc = Configuration(); rc.readonly = true; rc.busyMode = .timeout(5)
            let reader = try DatabaseQueue(path: url.path, configuration: rc)
            try reader.read { db in
                try Self.recognize(db, allowEmpty: false)
                let present = Set(try String.fetchAll(db,sql:"SELECT name FROM sqlite_schema WHERE type='table'"))
                guard try Int.fetchOne(db,sql:"PRAGMA user_version")==StudioSchema.names.count,
                      Set(StudioDatabase.requiredTables).isSubset(of: present) else { throw StoreError.unsupportedSchema }
            }
            return reader
        }
    }

    private static let requiredTables = ["profiles", "courses", "scenes", "courseUnits", "lessons", "contentBlocks", "exercises", "resources", "knowledge", "pronunciations", "knowledgeRelations", "examples", "captures", "revisions", "extractions", "events", "assessments", "reviews", "reviewAttempts", "jobs", "audioAssets"]
    private static func existingAttributes(at url: URL) throws -> [FileAttributeKey: Any]? {
        do { return try FileManager.default.attributesOfItem(atPath: url.path) }
        catch let e as CocoaError where e.code == .fileNoSuchFile || e.code == .fileReadNoSuchFile { return nil }
    }

    static func recognize(_ db: Database, allowEmpty: Bool) throws {
        let id = try Int.fetchOne(db,sql:"PRAGMA application_id")
        let version = try Int.fetchOne(db,sql:"PRAGMA user_version") ?? -1
        let objects = try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM sqlite_schema WHERE name NOT GLOB 'sqlite_*'")
        if allowEmpty, id==0, version==0, objects==0 { return }
        guard id==StudioSchema.applicationID, (1...StudioSchema.names.count).contains(version),
              try db.tableExists("grdb_migrations") else { throw StoreError.unsupportedSchema }
        let identifiers = try String.fetchAll(db, sql: "SELECT identifier FROM grdb_migrations ORDER BY rowid")
        guard identifiers==Array(StudioSchema.names.prefix(version)) else { throw StoreError.unsupportedSchema }
    }
}

/// Deliberately never return SQL, arguments, OS paths or captured text to the UI/logs.
func translated<T>(_ action: () throws -> T) throws -> T {
    do { return try action() }
    catch let e as StoreError { throw e }
    catch let e as DatabaseError {
        switch e.extendedResultCode.rawValue {
        case 1555, 2067: throw StoreError.conflict
        case 787, 275, 1299, 1811: throw StoreError.invalidInput
        default: break
        }
        switch e.resultCode.rawValue {
        case 5, 6: throw StoreError.busy
        case 11, 26: throw StoreError.damaged
        case 13: throw StoreError.insufficientSpace
        case 19: throw StoreError.invalidInput
        default: throw StoreError.unavailable
        }
    } catch { throw StoreError.unavailable }
}
