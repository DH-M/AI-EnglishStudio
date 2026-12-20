import Foundation
import GRDB
import StudioDomain

extension StudioDatabase: OfflineCourseRepository {
    /// Only revision publication is writable. Even a no-op revalidates the supplied physical files;
    /// two byte-different manifests cannot claim the same release number.
    @discardableResult
    public func importCoursePack(at root: URL) throws -> CourseImportResult {
        let package = try CheckedPack.read(root)
        return try translated { try queue.write { db in
            let m = package.manifest
            let previous = try Row.fetchOne(db, sql: "SELECT version,digest FROM offlinePacks WHERE id=?", arguments: [m.id])
            if let previous {
                let version: Int = previous["version"], digest: String = previous["digest"]
                if version > m.version { throw CoursePackIssue("downgrade", m.id) }
                if version == m.version {
                    guard digest == package.digest else { throw CoursePackIssue("same version has different contents", m.id) }
                    return .unchanged
                }
                guard m.version == version + 1 else { throw CoursePackIssue("missing intermediate release", m.id) }
            }
            try db.execute(sql: """
                INSERT INTO offlinePacks(id,version,digest,manifest) VALUES(?,?,?,?)
                ON CONFLICT(id) DO UPDATE SET version=excluded.version,digest=excluded.digest,manifest=excluded.manifest
                """, arguments: [m.id,m.version,package.digest,package.bytes])
            // Imported media bytes are owned, bounded copies. Publishing manifest+bytes+names in
            // this transaction prevents broken pointers if the process dies, disk fills, or source folder goes away.
            try db.execute(sql: "DELETE FROM offlineMedia WHERE packID=?", arguments: [m.id])
            for a in m.assets {
                guard let bytes = package.media[a.id] else { throw StoreError.damaged }
                try db.execute(sql: "INSERT INTO offlineMedia(packID,id,kind,digest,payload) VALUES(?,?,?,?,?)",
                               arguments: [m.id,a.id,a.kind,a.sha256,bytes])
            }
            try db.execute(sql: "UPDATE offlineItemKeys SET active=0 WHERE packID=? AND active=1", arguments: [m.id])
            let renames = Dictionary(uniqueKeysWithValues: (m.itemAliases ?? []).map {
                (CourseItemKey($0.toLesson,$0.toItem), CourseItemKey($0.fromLesson,$0.fromItem))
            })
            func identity(_ key: CourseItemKey) throws -> String? {
                try String.fetchOne(db, sql: "SELECT token FROM offlineItemKeys WHERE packID=? AND lessonID=? AND itemID=?",
                                    arguments: [m.id,key.lesson,key.item])
            }
            for lesson in m.lessons {
                for item in lesson.items {
                    let key = CourseItemKey(lesson.id,item.id)
                    let prior = try identity(key)
                    let source = renames[key]
                    let aliased = try source.flatMap(identity)
                    let at = "\(m.id)/\(lesson.sceneID)/\(lesson.id)/\(item.id)"
                    if previous != nil && source != nil && aliased == nil { throw CoursePackIssue("rename source does not exist", at) }
                    if let prior, let aliased, prior != aliased { throw CoursePackIssue("rename collides with an existing item", at) }
                    // Pack authors may edit text but may not recycle a stable identity for a new teaching kind.
                    let token = prior ?? aliased ?? UUID().uuidString.lowercased()
                    if let oldKind = try String.fetchOne(db, sql: "SELECT kind FROM offlineIdentities WHERE packID=? AND token=?", arguments: [m.id,token]) {
                        guard oldKind == item.kind else { throw CoursePackIssue("stable ID changed teaching kind", at) }
                    } else {
                        try db.execute(sql: "INSERT INTO offlineIdentities(packID,token,kind) VALUES(?,?,?)", arguments: [m.id,token,item.kind])
                    }
                    if let source, aliased == nil {
                        // Even first install at a later version reserves retired names, without claiming past completion.
                        try db.execute(sql: "INSERT INTO offlineItemKeys(packID,lessonID,itemID,token,active) VALUES(?,?,?,?,0)",
                                       arguments: [m.id,source.lesson,source.item,token])
                    }
                    if try Int.fetchOne(db,sql:"SELECT 1 FROM offlineItemKeys WHERE packID=? AND token=? AND active=1",arguments:[m.id,token]) != nil {
                        throw CoursePackIssue("two current items would share history", at)
                    }
                    try db.execute(sql: """
                        INSERT INTO offlineItemKeys(packID,lessonID,itemID,token,active) VALUES(?,?,?,?,1)
                        ON CONFLICT(packID,lessonID,itemID) DO UPDATE SET active=1
                        """, arguments: [m.id,lesson.id,item.id,token])
                }
            }
            return previous == nil ? .installed : .updated
        } }
    }

    public func courseLessons() throws -> [OfflineCourseLesson] {
        try translated { try queue.read { db in
            let rows = try Row.fetchAll(db, sql: "SELECT digest,manifest FROM offlinePacks ORDER BY id")
            return try rows.flatMap { row -> [OfflineCourseLesson] in
                let bytes: Data = row["manifest"], digest: String = row["digest"]
                guard CheckedPack.hash(bytes) == digest else { throw StoreError.damaged }
                let manifest = try PackManifest.decode(bytes)
                return manifest.lessons.map { $0.domain(packID: manifest.id, accent: manifest.accent) }
            }
        } }
    }
    public func courseAsset(packID: String, id: String) throws -> CourseAssetData {
        try translated { try queue.read { db in
            guard let row = try Row.fetchOne(db, sql: "SELECT kind,digest,payload FROM offlineMedia WHERE packID=? AND id=?", arguments: [packID,id])
            else { throw StoreError.notFound }
            let bytes: Data = row["payload"], digest: String = row["digest"]
            guard CheckedPack.hash(bytes) == digest else { throw StoreError.damaged }
            return CourseAssetData(kind: row["kind"], data: bytes)
        } }
    }
    public func lessonProgress(packID: String, lessonID: String) throws -> Set<String> {
        try translated { try queue.read { db in
            Set(try String.fetchAll(db, sql: """
                SELECT k.itemID FROM offlineItemKeys k JOIN offlineCompletions c USING(packID,token)
                WHERE c.profileID='local-owner' AND k.packID=? AND k.lessonID=? AND k.active=1
                """, arguments: [packID,lessonID]))
        } }
    }
    public func markCourseItemComplete(packID: String, lessonID: String, itemID: String) throws {
        try translated { try queue.write { db in
            guard let token = try String.fetchOne(db, sql: "SELECT token FROM offlineItemKeys WHERE packID=? AND lessonID=? AND itemID=? AND active=1",
                                                  arguments: [packID,lessonID,itemID]) else { throw StoreError.notFound }
            let ts = Int64(Date().timeIntervalSince1970 * 1000)
            try db.execute(sql: """
                INSERT INTO profiles(id,displayName,goal,locale,createdAt,updatedAt) VALUES('local-owner','本机学习者','','en-US',?,?)
                ON CONFLICT(id) DO NOTHING
                """, arguments: [ts,ts])
            // Completion is not an assessment, a skill grade, or proof that the microphone was used.
            try db.execute(sql: """
                INSERT INTO offlineCompletions(profileID,packID,token,completedAt) VALUES('local-owner',?,?,?)
                ON CONFLICT(profileID,packID,token) DO NOTHING
                """, arguments: [packID,token,ts])
        } }
    }
}
