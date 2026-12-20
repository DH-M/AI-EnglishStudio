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
            let previous = try Row.fetchOne(db, sql: "SELECT version,digest,CASE WHEN length(manifest) BETWEEN 1 AND 1048576 THEN manifest END AS manifest FROM offlinePacks WHERE id=?", arguments: [m.id])
            if let previous {
                let version: Int = previous["version"], digest: String = previous["digest"]
                if version > m.version { throw CoursePackIssue("downgrade", m.id) }
                if version == m.version {
                    guard digest == package.digest else { throw CoursePackIssue("same version has different contents", m.id) }
                    try CourseLearningMap.verify(m, in: db)
                    // Replay only the exact originally installed manifest, after every source file was
                    // checked. Restore damaged snapshots in place, never republish item identities.
                    var repaired = false
                    let saved: Data? = previous["manifest"]
                    if saved != package.bytes {
                        try db.execute(sql: "UPDATE offlinePacks SET manifest=? WHERE id=?", arguments: [package.bytes,m.id])
                        repaired = true
                    }
                    for asset in m.assets {
                        guard let bytes = package.media[asset.id] else { throw StoreError.damaged }
                        let current = try Row.fetchOne(db, sql: "SELECT kind,digest,CASE WHEN length(payload) BETWEEN 1 AND 8388608 THEN payload END AS payload FROM offlineMedia WHERE packID=? AND id=?",
                                                       arguments: [m.id,asset.id])
                        if let current {
                            let kind: String = current["kind"], storedDigest: String = current["digest"], payload: Data? = current["payload"]
                            if kind == asset.kind && storedDigest == asset.sha256 && payload == bytes { continue }
                        }
                        try db.execute(sql: """
                            INSERT INTO offlineMedia(packID,id,kind,digest,payload) VALUES(?,?,?,?,?)
                            ON CONFLICT(packID,id) DO UPDATE SET kind=excluded.kind,digest=excluded.digest,payload=excluded.payload
                            """, arguments: [m.id,asset.id,asset.kind,asset.sha256,bytes])
                        repaired = true
                    }
                    return repaired ? .repaired : .unchanged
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
            try CourseLearningMap.publish(m, in: db)
            return previous == nil ? .installed : .updated
        } }
    }

    public func courseLessons() throws -> [OfflineCourseLesson] {
        try courseCatalog().lessons
    }

    private static func installedManifest(_ row: Row) throws -> PackManifest {
        let digest: String = row["digest"]
        let id: String = row["id"], version: Int = row["version"]
        guard let bytes: Data = row["manifest"], CheckedPack.idOK(id), CheckedPack.hash(bytes) == digest else { throw StoreError.damaged }
        let manifest = try PackManifest.decode(bytes)
        guard manifest.id == id, manifest.version == version else { throw StoreError.damaged }
        return manifest
    }

    public func courseCatalog() throws -> OfflineCourseCatalog {
        try translated { try queue.read { db in
            var lessons: [OfflineCourseLesson] = [], issues: [CoursePackIssue] = []
            let rows = try Row.fetchCursor(db, sql: "SELECT id,version,digest,CASE WHEN length(manifest) BETWEEN 1 AND 1048576 THEN manifest END AS manifest FROM offlinePacks ORDER BY id")
            while let row = try rows.next() {
                let id: String = row["id"]
                let manifest: PackManifest
                do {
                    manifest = try Self.installedManifest(row)
                    try CourseLearningMap.verify(manifest, in: db)
                } catch is CoursePackIssue {
                    issues.append(CoursePackIssue("installed course unavailable", CheckedPack.idOK(id) ? id : "unknown course"))
                    continue
                } catch StoreError.damaged {
                    issues.append(CoursePackIssue("installed course unavailable", CheckedPack.idOK(id) ? id : "unknown course"))
                    continue
                }
                // Don't eagerly decode/hash every audio file on library opening. Missing or
                // mismatched metadata gets a pack-local warning here; courseAsset checks bytes.
                let rows = try Row.fetchAll(db, sql: "SELECT id,kind,digest,length(payload) AS size FROM offlineMedia WHERE packID=?", arguments: [id])
                let byID = Dictionary(uniqueKeysWithValues: rows.map { row -> (String, Row) in (row["id"],row) })
                if manifest.assets.contains(where: { asset in
                    guard let stored = byID[asset.id] else { return true }
                    let kind: String = stored["kind"], digest: String = stored["digest"], size: Int = stored["size"]
                    return kind != asset.kind || digest != asset.sha256 || !(1...(8 * 1024 * 1024)).contains(size)
                }) {
                    issues.append(CoursePackIssue("installed course media unavailable", id))
                }
                lessons.append(contentsOf: manifest.lessons.map { $0.domain(packID: id, accent: manifest.accent, version: manifest.version) })
            }
            return OfflineCourseCatalog(lessons: lessons, issues: issues)
        } }
    }
    public func courseAsset(packID: String, id: String) throws -> CourseAssetData {
        try translated { try queue.read { db in
            guard let pack = try Row.fetchOne(db, sql: "SELECT id,version,digest,CASE WHEN length(manifest) BETWEEN 1 AND 1048576 THEN manifest END AS manifest FROM offlinePacks WHERE id=?", arguments: [packID]),
                  let authored = try Self.installedManifest(pack).assets.first(where: { $0.id == id }),
                  let row = try Row.fetchOne(db, sql: "SELECT kind,digest,CASE WHEN length(payload) BETWEEN 1 AND 8388608 THEN payload END AS payload FROM offlineMedia WHERE packID=? AND id=?", arguments: [packID,id])
            else { throw StoreError.notFound }
            let kind: String = row["kind"], digest: String = row["digest"]
            guard let bytes: Data = row["payload"], digest == authored.sha256, kind == authored.kind,
                  CheckedPack.hash(bytes) == authored.sha256,
                  CoursePackFiles.signature(bytes, path: authored.path, kind: kind)
            else { throw StoreError.damaged }
            return CourseAssetData(kind: kind, data: bytes)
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
