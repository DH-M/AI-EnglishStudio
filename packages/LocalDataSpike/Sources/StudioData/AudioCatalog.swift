import Foundation
import GRDB
import StudioDomain

enum AudioStep: Sendable, Equatable {
    case beforeStaging, duringScratchWrite, afterStaging, afterLink, beforeReadyCommit, afterDeletingBytes
}

enum AudioSchema {
    static func install(_ db: Database) throws {
        try db.execute(sql: """
            CREATE TABLE audioAssets (
              id TEXT PRIMARY KEY NOT NULL,
              captureID TEXT REFERENCES captures(id) ON DELETE SET NULL,
              kind TEXT NOT NULL CHECK(kind IN ('original','practice','playback')),
              format TEXT NOT NULL CHECK(format IN ('m4a','wav')),
              relativePath TEXT NOT NULL UNIQUE,
              byteCount INTEGER NOT NULL CHECK(byteCount BETWEEN 1 AND 33554432),
              durationMillis INTEGER NOT NULL CHECK(durationMillis BETWEEN 1 AND 86400000),
              checksum TEXT NOT NULL CHECK(length(checksum)=64 AND checksum NOT GLOB '*[^0-9a-f]*'),
              createdAt INTEGER NOT NULL CHECK(createdAt >= 0),
              state TEXT NOT NULL CHECK(state IN ('pending','ready','deleting')),
              CHECK(captureID IS NOT NULL OR state='deleting'),
              CHECK(relativePath = 'Audio/' || kind || '/' || id || '.' || format)
            );
            CREATE INDEX audioAssets_owner ON audioAssets(captureID, state, createdAt, id);
            CREATE UNIQUE INDEX audioAssets_original ON audioAssets(captureID) WHERE kind='original' AND state IN ('pending','ready');
            CREATE INDEX audioAssets_recovery ON audioAssets(state, id) WHERE state <> 'ready';
            CREATE TRIGGER captures_enqueue_audio BEFORE DELETE ON captures
            BEGIN UPDATE audioAssets SET state='deleting',captureID=NULL WHERE captureID=OLD.id; END;
            """)
    }

    static func prepareCaptureRemoval(_ db: Database, id: String) throws {
        // Trigger above also covers cascades/deletion by other versioned repository methods.
        try db.execute(sql: "UPDATE audioAssets SET state='deleting',captureID=NULL WHERE captureID=?", arguments: [id])
    }
}

struct AudioRow: Sendable {
    let id, relativePath, checksum, state: String
    let owner: String?
    let kind: StudioAudioKind
    let format: StudioAudioFormat
    let byteCount, durationMillis, createdAt: Int64

    init(_ r: Row) throws {
        guard let k = StudioAudioKind(rawValue: r["kind"]), let f = StudioAudioFormat(rawValue: r["format"])
        else { throw AudioStoreError.damagedFile }
        id = r["id"]; owner = r["captureID"]; relativePath = r["relativePath"]; checksum = r["checksum"]
        kind = k; format = f; byteCount = r["byteCount"]; durationMillis = r["durationMillis"]
        createdAt = r["createdAt"]; state = r["state"]
        guard AudioFiles.isID(id), relativePath == AudioFiles.path(id: id, kind: k, format: f),
              byteCount > 0 && byteCount <= Int64(AudioFiles.limit), (1...86_400_000).contains(durationMillis),
              createdAt >= 0, ["pending","ready","deleting"].contains(state),
              state == "deleting" || owner != nil,
              checksum.count == 64, checksum.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) })
        else { throw AudioStoreError.damagedFile }
    }

    func metadata() throws -> AudioAsset {
        guard state == "ready", let owner else { throw AudioStoreError.notFound }
        return AudioAsset(id: id, captureID: owner, relativePath: relativePath, kind: kind, format: format,
                          byteCount: byteCount, durationMillis: durationMillis, sha256: checksum, createdAt: createdAt)
    }
}

/// One writer transaction serializes a physical transition with capture changes.
/// Metadata reservations/tombstones commit *before* separate filesystem work, so
/// process death never creates a visible "ready" row with a half-written payload.
public final class StudioAudioRepository: AudioRepository, Sendable {
    private let database: StudioDatabase
    private let files: AudioFiles
    private let makeID: @Sendable () -> UUID
    private let step: @Sendable (AudioStep) throws -> Void

    public convenience init(database: StudioDatabase, mediaRoot: URL) {
        self.init(database: database, mediaRoot: mediaRoot, makeID: { UUID() }, step: { _ in })
    }

    init(database: StudioDatabase, mediaRoot: URL, makeID: @escaping @Sendable () -> UUID,
         step: @escaping @Sendable (AudioStep) throws -> Void) {
        self.database = database; self.files = AudioFiles(root: mediaRoot)
        self.makeID = makeID; self.step = step
    }

    private func safe<T>(_ body: () throws -> T) throws -> T {
        do { return try body() }
        catch let e as AudioStoreError { throw e }
        catch {
            if let e = error as? DatabaseError, e.resultCode == .SQLITE_FULL { throw AudioStoreError.outOfSpace }
            func noSpace(_ e: NSError) -> Bool {
                (e.domain == NSPOSIXErrorDomain && e.code == 28) ||
                (e.domain == NSCocoaErrorDomain && e.code == NSFileWriteOutOfSpaceError)
            }
            let e = error as NSError
            if noSpace(e) || (e.userInfo[NSUnderlyingErrorKey] as? NSError).map(noSpace) == true {
                throw AudioStoreError.outOfSpace
            }
            throw AudioStoreError.unavailable
        }
    }

    private static func row(_ db: Database, _ id: String) throws -> AudioRow? {
        try Row.fetchOne(db, sql: "SELECT * FROM audioAssets WHERE id=?", arguments: [id]).map(AudioRow.init)
    }

    public func attach(bytes: Data, to captureID: String, kind: StudioAudioKind, format: StudioAudioFormat,
                       durationMillis: Int64, now: Int64) throws -> AudioAsset {
        guard !captureID.isEmpty, !bytes.isEmpty, bytes.count <= AudioFiles.limit,
              (1...86_400_000).contains(durationMillis), now >= 0 else { throw AudioStoreError.invalidInput }
        let id = makeID().uuidString.lowercased()
        let relative = AudioFiles.path(id: id, kind: kind, format: format)
        let hash = AudioFiles.digest(bytes)
        return try safe {
            // Reserve first. A missing capture, disk-full or duplicate ID must
            // not write a file; reject pre-existing on-disk names without reading them.
            let reservedID = try database.queue.write { db -> String in
                guard try Bool.fetchOne(db, sql: "SELECT EXISTS(SELECT 1 FROM captures WHERE id=?)",
                                        arguments: [captureID]) == true else { throw AudioStoreError.notFound }
                if kind == .original, let existing = try Row.fetchOne(db,
                    sql:"SELECT * FROM audioAssets WHERE captureID=? AND kind='original' AND state IN ('pending','ready')",
                    arguments:[captureID]) {
                    let r = try AudioRow(existing)
                    guard r.format == format, r.checksum == hash, r.byteCount == Int64(bytes.count),
                          r.durationMillis == durationMillis else { throw AudioStoreError.conflict }
                    return r.id
                }
                try db.execute(sql: """
                  INSERT INTO audioAssets(id,captureID,kind,format,relativePath,byteCount,durationMillis,checksum,createdAt,state)
                  VALUES(?,?,?,?,?,?,?,?,?,'pending')
                  """, arguments: [id,captureID,kind.rawValue,format.rawValue,relative,
                                   Int64(bytes.count),durationMillis,hash,now])
                guard let row = try Self.row(db,id) else { throw AudioStoreError.unavailable }
                let p = try self.files.paths(row,create:false)
                guard try AudioFiles.status(p.stage) == nil, try AudioFiles.status(p.final) == nil
                else { throw AudioStoreError.unsafePath }
                return id
            }
            return try database.queue.write { db in
                guard let row = try Self.row(db,reservedID), row.owner == captureID else { throw AudioStoreError.notFound }
                if row.state == "ready" {
                    let paths = try self.files.paths(row,create:false)
                    guard try self.files.read(paths.final,peer:paths.stage,row:row) != nil else {
                        throw AudioStoreError.missingFile
                    }
                    return try row.metadata()
                }
                guard row.state == "pending" else { throw AudioStoreError.notFound }
                try Self.assertWritable(db)
                guard try self.files.publish(row,bytes:bytes,step:self.step) else { throw AudioStoreError.missingFile }
                try db.execute(sql: "UPDATE audioAssets SET state='ready' WHERE id=? AND state='pending'", arguments:[reservedID])
                guard let asset = try Self.row(db,reservedID) else { throw AudioStoreError.unavailable }
                return try asset.metadata()
            }
        }
    }

    public func assets(for captureID: String) throws -> [AudioAsset] {
        try safe {
            try database.queue.read { db in
                try Row.fetchAll(db, sql:"SELECT * FROM audioAssets WHERE captureID=? AND state='ready' ORDER BY createdAt,id",
                                 arguments:[captureID]).map { try AudioRow($0).metadata() }
            }
        }
    }

    private func readVerified(_ row: AudioRow) throws -> Data? {
        let p = try files.paths(row,create:false)
        return try files.read(p.final,peer:p.stage,row:row)
    }

    public func verifiedBytes(id: String) throws -> Data {
        try safe {
            try database.queue.read { db in
                guard let row = try Self.row(db,id), row.state == "ready" else { throw AudioStoreError.notFound }
                guard let bytes = try self.readVerified(row) else { throw AudioStoreError.missingFile }
                return bytes
            }
        }
    }

    /// Classify only the selected capture without migrating, reconciling or
    /// creating directories. A pending row is never playable, even if bytes
    /// already exist. Read and validate the same byte snapshot sent to playback.
    public func originalCopy(captureID: String) throws -> StudioOriginalCopy {
        guard !captureID.isEmpty else { throw AudioStoreError.invalidInput }
        return try safe {
            try database.queue.read { db in
                let hits = try Row.fetchAll(db, sql: """
                    SELECT a.*, c.id AS verifiedOwner FROM audioAssets a
                    LEFT JOIN captures c ON c.id=a.captureID
                    WHERE a.captureID=? AND a.kind='original'
                    LIMIT 2
                    """, arguments: [captureID])
                guard let first = hits.first else { return .unassociated }
                let verifiedOwner: String? = first["verifiedOwner"]
                guard hits.count == 1, verifiedOwner == captureID else { return .damaged }
                do {
                    let row = try AudioRow(first)
                    guard row.kind == .original, row.owner == captureID else { return .damaged }
                    switch row.state {
                    case "pending": return .pending
                    case "ready":
                        guard let bytes = try self.readVerified(row) else { return .missing }
                        return .verified(try row.metadata(), bytes)
                    default: return .damaged
                    }
                } catch let error as AudioStoreError where error == .damagedFile || error == .unsafePath {
                    return .damaged
                }
            }
        }
    }

    public func remove(id: String) throws {
        try safe {
            try database.queue.write { db in
                guard try Self.row(db,id) != nil else { throw AudioStoreError.notFound }
                try db.execute(sql:"UPDATE audioAssets SET state='deleting', captureID=NULL WHERE id=?",arguments:[id])
            }
            _ = try reconcileOne(id)
        }
    }

    /// Even a read-only SQLite transaction may successfully SELECT. Require a
    /// writer *before* cross-store file IO (also covers SQLite query_only).
    private static func assertWritable(_ db: Database) throws {
        try db.execute(sql: "UPDATE audioAssets SET state=state WHERE 0")
    }

    private enum Action { case published, removed, blocked, unchanged }

    private func reconcileOne(_ id: String) throws -> Action {
        try database.queue.write { db in
            guard let row = try Self.row(db,id) else { return .unchanged }
            try Self.assertWritable(db)
            switch row.state {
            case "pending":
                guard try self.files.publish(row,bytes:nil,step:{ _ in }) else { return .blocked }
                try db.execute(sql:"UPDATE audioAssets SET state='ready' WHERE id=?",arguments:[id])
                return .published
            case "deleting":
                try self.files.erase(row)
                try self.step(.afterDeletingBytes)
                try db.execute(sql:"DELETE FROM audioAssets WHERE id=? AND state='deleting'",arguments:[id])
                return .removed
            default: return .unchanged
            }
        }
    }

    public func reconcile() throws -> AudioRecoveryReport {
        try safe {
            let ids = try database.queue.read { db in
                try String.fetchAll(db,sql:"SELECT id FROM audioAssets WHERE state IN ('pending','deleting') ORDER BY id")
            }
            var report = AudioRecoveryReport()
            for id in ids {
                do {
                    switch try reconcileOne(id) {
                    case .published: report.published += 1
                    case .removed: report.removed += 1
                    case .blocked: report.blocked += 1
                    case .unchanged: break
                    }
                } catch let e as AudioStoreError where e == .unsafePath || e == .damagedFile {
                    // Leave unexpected bytes untouched and keep the durable intent.
                    report.blocked += 1
                }
            }
            return report
        }
    }
}
