import Foundation
import Darwin
import GRDB
import StudioDomain

/// A single GRDB serial writer per open handle. SQLite constraints and transactions
/// are authoritative across handles. Do not create a queue per SwiftUI redraw.
public final class StudioDatabase: Sendable {
    let queue: DatabaseQueue

    public init(fileURL: URL, courseOnly: Bool = false) throws {
        queue = try translated {
            guard fileURL.isFileURL, fileURL.lastPathComponent.hasSuffix(".sqlite") else { throw StoreError.invalidInput }
            if try Self.existingAttributes(at:fileURL) == nil { try Self.publishFresh(at:fileURL, courseOnly:courseOnly) }
            guard let attributes = try Self.existingAttributes(at:fileURL),
                  attributes[.type] as? FileAttributeType == .typeRegular,
                  ((attributes[.size] as? NSNumber)?.int64Value ?? 0)>0 else { throw StoreError.unsupportedSchema }
            // Preflight a recognized store with a read-only connection before opening a writer.
            var rc = Configuration(); rc.readonly = true; rc.busyMode = .timeout(5)
            do {
                let ro = try DatabaseQueue(path:fileURL.path,configuration:rc)
                try ro.read { try Self.recognize($0) }
            }
            var config = Configuration()
            config.foreignKeysEnabled = true
            config.busyMode = .timeout(5)
            let writer = try DatabaseQueue(path: fileURL.path, configuration: config)
            try writer.read { try Self.recognize($0) }
            let currentVersion = try writer.read { try Int.fetchOne($0,sql:"PRAGMA user_version") ?? -1 }
            if courseOnly {
                if currentVersion < 5 { try StudioSchema.migrator().migrate(writer, upTo: StudioSchema.names[4]) }
            } else if currentVersion < 6 { try StudioSchema.migrator().migrate(writer,upTo:StudioSchema.names[5]) }
            try writer.read { db in
                try Self.recognize(db)
                guard try Int.fetchOne(db,sql:"PRAGMA foreign_keys")==1 else { throw StoreError.damaged }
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
                try Self.recognize(db)
                guard let version = try Int.fetchOne(db,sql:"PRAGMA user_version"), version >= 2 else { throw StoreError.unsupportedSchema }
            }
            return reader
        }
    }

    /// Explicit library/AI access, on the same writer as real practice. v6 is an
    /// atomic append; a failed knowledge migration never reinitializes a file.
    public func enablePersonalKnowledge() throws {
        try translated {
            try queue.read { try Self.recognize($0) }
            let version=try queue.read { try Int.fetchOne($0,sql:"PRAGMA user_version") ?? -1 }
            if version < 6 { try StudioSchema.migrator().migrate(queue,upTo:StudioSchema.names[5]) }
            try queue.read {
                try Self.recognize($0)
                guard let v=try Int.fetchOne($0,sql:"PRAGMA user_version"), v==6 || v==7 else { throw StoreError.unsupportedSchema }
            }
        }
    }

    /// Only an explicitly opened offline-speaking lesson can opt in to v7.
    public func enableSpeaking() throws {
        try translated {
            try queue.read { try Self.recognize($0) }
            try StudioSchema.migrator().migrate(queue,upTo:StudioSchema.names[6])
            try queue.read { db in
                try Self.recognize(db)
                guard try Int.fetchOne(db,sql:"PRAGMA user_version")==7 else {throw StoreError.unsupportedSchema}
            }
        }
    }

    // Stored as constants, never assembled from user-controlled values.
    private static let columns: [String:String] = [
        "profiles": "id displayName goal locale createdAt updatedAt",
        "courses": "id title summary level locale version createdAt updatedAt",
        "scenes": "id courseID title createdAt updatedAt",
        "courseUnits": "id courseID title position createdAt updatedAt",
        "lessons": "id unitID sceneID title goal estimatedMinutes position createdAt updatedAt",
        "contentBlocks": "id lessonID kind payload position createdAt updatedAt",
        "exercises": "id lessonID kind prompt answerSpec feedback createdAt updatedAt",
        "resources": "id lessonID relativePath mediaType checksum source license createdAt updatedAt",
        "knowledge": "id kind content meaning difficulty createdAt updatedAt",
        "pronunciations": "id knowledgeID ipa accent syllables stress resourceID createdAt updatedAt",
        "knowledgeRelations": "id sourceID targetID kind createdAt updatedAt",
        "examples": "id knowledgeID text context source createdAt updatedAt",
        "captures": "id profileID inputMode rawText createdAt updatedAt",
        "revisions": "id captureID kind text source ordinal createdAt updatedAt",
        "extractions": "id captureID phrase meaning example createdAt updatedAt",
        "events": "id profileID knowledgeID lessonID kind result createdAt updatedAt",
        "assessments": "id profileID knowledgeID dimension eventID level evidence createdAt updatedAt",
        "reviews": "id profileID knowledgeID dimension state dueAt intervalDays createdAt updatedAt",
        "jobs": "id captureID kind state providerID retryCount createdAt updatedAt",
        "reviewAttempts": "id reviewID occurredAt outcome",
        "audioAssets": "id captureID kind format relativePath byteCount durationMillis checksum createdAt state",
    ]
    /// Validate before touching an existing store and inside each migration, before GRDB
    /// records the migration ID. Extra v1 items are preserved (a collision rolls back).
    static func validateStructure(_ db: Database, version: Int) throws {
        let names = Set(try String.fetchAll(db,sql:"SELECT name FROM sqlite_schema WHERE type='table'"))
        var schema = version >= 3 ? columns.merging(OfflineCourseSchema.columns) { lhs, _ in lhs } : columns
        if version >= 4 { schema.merge(CourseEvidenceSchema.columns) { lhs, _ in lhs } }
        if version >= 5 { schema.merge(ListeningSchema.columns) { lhs, _ in lhs } }
        let required: Set<String> = version == 1 ? ["profiles","captures"] : Set(schema.keys)
        guard required.isSubset(of:names) else { throw StoreError.damaged }
        for table in required {
            let actual = Set(try String.fetchAll(db,sql:"SELECT name FROM pragma_table_info(?)",arguments:[table]))
            guard let expected = schema[table], actual==Set(expected.split(separator:" ").map(String.init)) else { throw StoreError.damaged }
        }
        if version >= 2 {
            let triggers = Set(try String.fetchAll(db,sql:"SELECT name FROM sqlite_schema WHERE type='trigger'"))
            let neededTriggers: Set<String> = ["capture_preserve_original","correction_append_only","lesson_scene_insert","lesson_scene_update","used_scene_course_update","used_unit_course_update","captures_enqueue_audio","review_attempt_append_only"]
            guard neededTriggers.isSubset(of:triggers),
                  try Int.fetchOne(db,sql:"SELECT 1 FROM pragma_index_list('audioAssets') WHERE name='audioAssets_original' AND [unique]=1 AND partial=1")==1
            else { throw StoreError.damaged }
        }
        if version >= 3 {
            guard try Int.fetchOne(db,sql:"SELECT 1 FROM pragma_index_list('offlineItemKeys') WHERE name='offline_one_active_identity' AND [unique]=1 AND partial=1")==1 else { throw StoreError.damaged }
        }
        if version >= 5 {
            let indexes = Set(try String.fetchAll(db,sql:"SELECT name FROM pragma_index_list('listeningFacts')"))
            guard Set(["listeningRevision","listeningCredits","listeningExtension"]).isSubset(of:indexes),
                  try Int.fetchOne(db,sql:"SELECT COUNT(*) FROM sqlite_schema WHERE type='trigger' AND name IN ('listeningFactImmutable','listeningFactNoDeletion') AND tbl_name='listeningFacts'")==2,
                  try Int.fetchOne(db,sql:"SELECT COUNT(*) FROM pragma_index_list('listeningFacts') i WHERE i.[unique]=1 AND (SELECT group_concat(name) FROM pragma_index_info(i.name))='eventID'")==1
            else { throw StoreError.damaged }
        }
        if version >= 6 { try PersonalKnowledgeSchema.validate(db) }
        if version == 7 { try SpeakingSchema.validate(db) }
        guard try String.fetchOne(db,sql:"PRAGMA quick_check(1)")=="ok",
              try Row.fetchOne(db,sql:"PRAGMA foreign_key_check")==nil else { throw StoreError.damaged }
    }
    private static func existingAttributes(at url: URL) throws -> [FileAttributeKey: Any]? {
        do { return try FileManager.default.attributesOfItem(atPath: url.path) }
        catch let e as CocoaError where e.code == .fileNoSuchFile || e.code == .fileReadNoSuchFile { return nil }
    }

    /// Build the full schema at a private temporary sibling and exclusively rename the completed
    /// file into place. A process death can leave only this unpublished temporary, never
    /// an empty production file; a racing initializer can only win, never be replaced.
    private static func publishFresh(at url: URL, courseOnly:Bool) throws {
        let fm = FileManager.default
        let temporary = url.deletingLastPathComponent().appendingPathComponent(".studio-init-"+UUID().uuidString+".sqlite")
        try Data().write(to:temporary,options:.withoutOverwriting)
        defer { try? fm.removeItem(at:temporary) }
        do {
            var config=Configuration(); config.foreignKeysEnabled=true; config.busyMode = .timeout(5)
            let db=try DatabaseQueue(path:temporary.path,configuration:config)
            if courseOnly { try StudioSchema.migrator().migrate(db, upTo: StudioSchema.names[4]) }
            else { try StudioSchema.migrator().migrate(db, upTo: StudioSchema.names[5]) }
            try db.read { connection in
                guard try String.fetchOne(connection,sql:"PRAGMA journal_mode")?.lowercased()=="delete" else { throw StoreError.unavailable }
                try Self.recognize(connection)
            }
            try db.close()
        }
        guard renamex_np(temporary.path,url.path,UInt32(RENAME_EXCL)) == 0 else {
            let code = errno
            // A simultaneous winner must pass the same read-only preflight as any existing file.
            if code == EEXIST { return }
            throw NSError(domain:NSPOSIXErrorDomain,code:Int(code))
        }
    }

    static func recognize(_ db: Database) throws {
        let id = try Int.fetchOne(db,sql:"PRAGMA application_id")
        let version = try Int.fetchOne(db,sql:"PRAGMA user_version") ?? -1
        guard id==StudioSchema.applicationID, (1...StudioSchema.names.count).contains(version),
              try db.tableExists("grdb_migrations") else { throw StoreError.unsupportedSchema }
        let identifiers = try String.fetchAll(db, sql: "SELECT identifier FROM grdb_migrations ORDER BY rowid")
        guard identifiers==Array(StudioSchema.names.prefix(version)) else { throw StoreError.unsupportedSchema }
        try validateStructure(db,version:version)
    }
}

/// Deliberately never return SQL, arguments, OS paths or captured text to the UI/logs.
func translated<T>(_ action: () throws -> T) throws -> T {
    do { return try action() }
    catch let e as StoreError { throw e }
    catch let e as CoursePackIssue { throw e }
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
