import Foundation
import GRDB
import StudioDomain

/// Transactions change the serialized position/scene and append only the new observed facts.
/// The fixed rule on each eligible event is durable. The reward projection can be rebuilt from
/// these facts; no separate points/badge write can fail and block learning or double credit a retry.
extension StudioDatabase: ListeningRepository {
    private static let listeningCore: Set<String> = ["S04a","S04b","S04c","S05"]

    private static let personalResults: Set<String> = [
        "independentFirst","afterRetry","assisted","afterDemo","visualOnly","afterReplay","slow","corrected"
    ]

    public func listeningLoad(profileID: String = "local-owner") throws -> ListeningCheckpoint? {
        try translated { try queue.read { db in
            // Old recognized schemas may be inspected read-only without migrating.
            guard (try Int.fetchOne(db,sql:"PRAGMA user_version") ?? 0) >= 5 else { return nil }
            guard let r = try Row.fetchOne(db,sql:"SELECT * FROM listeningCheckpoints WHERE profileID=?",arguments:[profileID]) else { return nil }
            let revision: Int = r["revision"], version: Int = r["courseVersion"], data: Data = r["payload"]
            guard let uuid = UUID(uuidString:r["sessionID"]), revision > 0, version > 0,
                  (1...524288).contains(data.count) else { throw StoreError.damaged }
            return ListeningCheckpoint(revision:revision,courseVersion:version,sessionID:uuid,payload:data)
        } }
    }

    public func listeningSave(profileID: String = "local-owner", expected: Int, sessionID: UUID, courseVersion: Int,
                              payload: Data, facts: [ListeningFact]) throws -> Int {
        guard !profileID.isEmpty, profileID.utf8.count <= 128,
              (0..<(Int.max-1)).contains(expected), courseVersion > 0, (1...524288).contains(payload.count),
              facts.count <= 256, Set(facts.map(\.id)).count == facts.count else { throw StoreError.invalidInput }
        for f in facts {
            let time = f.occurredAt.timeIntervalSince1970
            guard time.isFinite, (0..<253402300800).contains(time), f.localDay.utf8.count == 10,
                  !f.zoneID.isEmpty, (1...96).contains(f.taskID.utf8.count),
                  (1...64).contains(f.kind.utf8.count), f.detail.utf8.count <= 4096,
                  !["completed","extensionCompleted"].contains(f.kind) || Self.personalResults.contains(f.detail),
                  f.kind != "practiceCompleted" || (courseVersion >= 2 && (f.detail == "earlyAction" || Self.personalResults.contains(f.detail))),
                  f.kind != "completed" || Self.listeningCore.contains(f.taskID),
                  f.kind != "extensionCompleted" || !Self.listeningCore.contains(f.taskID)
            else { throw StoreError.invalidInput }
        }
        let next = expected + 1, sid = sessionID.uuidString
        return try translated { try queue.write { db in
            let prior = try Row.fetchOne(db,sql:"SELECT revision,sessionID,courseVersion,payload FROM listeningCheckpoints WHERE profileID=?",arguments:[profileID])
            let current: Int = prior?["revision"] ?? 0
            if let prior, current == next {
                // Previous commit succeeded but caller didn't receive acknowledgment. Only replay
                // of exactly that checkpoint AND its ordered event batch is successful.
                let previousSession: String = prior["sessionID"], previousVersion: Int = prior["courseVersion"]
                let bytes: Data = prior["payload"]
                guard previousSession == sid, previousVersion == courseVersion, bytes == payload else { throw StoreError.conflict }
                let saved = try Row.fetchAll(db,sql:"SELECT * FROM listeningFacts WHERE profileID=? AND revision=? ORDER BY seq",arguments:[profileID,next])
                guard saved.count == facts.count else { throw StoreError.conflict }
                for (r,f) in zip(saved,facts) {
                    let id:String=r["eventID"], attempt:String=r["attemptID"], task:String=r["taskID"], kind:String=r["kind"]
                    let detail:String=r["detail"], ms:Int64=r["occurredMs"], day:String=r["localDay"], zone:String=r["zoneID"]
                    guard id==f.id.uuidString, attempt==f.attemptID.uuidString, task==f.taskID, kind==f.kind,
                          detail==f.detail, ms==Int64(f.occurredAt.timeIntervalSince1970*1000),
                          day==f.localDay, zone==f.zoneID else { throw StoreError.conflict }
                }
                return current
            }
            guard current == expected else { throw StoreError.conflict }
            if let prior {
                let known:Int = prior["courseVersion"]
                guard courseVersion >= known else { throw StoreError.unsupportedSchema }
            }
            if profileID == "local-owner" {
                // Same stable owner as the pre-existing course area. Never invent a different user's profile.
                let ms = Int64(Date().timeIntervalSince1970*1000)
                try db.execute(sql:"INSERT INTO profiles(id,displayName,goal,locale,createdAt,updatedAt) VALUES(?,?,'','en-US',?,?) ON CONFLICT(id) DO NOTHING",arguments:[profileID,"本地学习者",ms,ms])
            }
            try db.execute(sql:"""
                INSERT INTO listeningCheckpoints(profileID,revision,sessionID,courseVersion,payload) VALUES (?,?,?,?,?)
                ON CONFLICT(profileID) DO UPDATE SET revision=excluded.revision,sessionID=excluded.sessionID,
                    courseVersion=excluded.courseVersion,payload=excluded.payload
                """,arguments:[profileID,next,sid,courseVersion,payload])
            for f in facts {
                // No projection from skipped tasks, correct-answer demos, playback receipts, card exposure or errors.
                let rule = f.kind == "completed" ? 1 : 0
                try db.execute(sql:"""
                    INSERT INTO listeningFacts(eventID,profileID,revision,sessionID,courseVersion,attemptID,taskID,kind,
                        detail,occurredMs,localDay,zoneID,creditRule) VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?)
                    """,arguments:[f.id.uuidString,profileID,next,sid,courseVersion,f.attemptID.uuidString,
                                   f.taskID,f.kind,f.detail,Int64(f.occurredAt.timeIntervalSince1970*1000),
                                   f.localDay,f.zoneID,rule])
            }
            return next
        } }
    }

    public func listeningGrowth(profileID: String = "local-owner", sessionID: UUID, day: String) throws -> ListeningGrowth {
        guard day.utf8.count == 10 else { throw StoreError.invalidInput }
        let sid = sessionID.uuidString
        return try translated { try queue.read { db in
            // Legacy databases have no formal listening facts. Do not migrate the old
            // store or interpret old prototype/other course history as earned progress.
            guard (try Int.fetchOne(db,sql:"PRAGMA user_version") ?? 0) >= 5 else { return .empty }
            // seq is an explicit stable PK; never use wall clock time to choose the winning commit.
            // Grouping excludes pack version and session. Variants/exposure and R2 cannot mint credit.
            guard let totals = try Row.fetchOne(db,sql:"""
                WITH firsts AS (
                    SELECT MIN(seq) AS seq FROM listeningFacts WHERE profileID=? AND creditRule=1
                    GROUP BY localDay,taskID)
                SELECT COUNT(*) AS total, COUNT(CASE WHEN localDay=? THEN 1 END) AS today,
                       COUNT(CASE WHEN sessionID=? THEN 1 END) AS session
                FROM firsts JOIN listeningFacts USING(seq)
                """,arguments:[profileID,day,sid]) else { throw StoreError.damaged }
            var badges = Set<String>(), newly = Set<String>()
            func record(_ badge:String, _ winner:String?) {
                guard let winner else { return }; badges.insert(badge)
                if winner==sid { newly.insert(badge) }
            }
            record("firstFind", try String.fetchOne(db,sql:"""
                SELECT sessionID FROM listeningFacts WHERE profileID=? AND creditRule=1 AND
                taskID IN ('S04a','S04b','S04c') AND detail='independentFirst' ORDER BY seq LIMIT 1
                """,arguments:[profileID]))
            record("deskSetup",try String.fetchOne(db,sql:"SELECT sessionID FROM listeningFacts WHERE profileID=? AND creditRule=1 AND taskID='S05' ORDER BY seq LIMIT 1",arguments:[profileID]))
            record("threeDays",try String.fetchOne(db,sql:"""
                WITH practice AS (SELECT MIN(seq) AS seq FROM listeningFacts WHERE profileID=? AND
                    (creditRule=1 OR (courseVersion>=2 AND (kind='extensionCompleted' OR (kind='practiceCompleted' AND detail!='earlyAction'))))
                    GROUP BY localDay ORDER BY MIN(seq) LIMIT 1 OFFSET 2)
                SELECT sessionID FROM listeningFacts JOIN practice USING(seq)
                """,arguments:[profileID]))
            let n=try Int.fetchOne(db,sql:"SELECT COUNT(*) FROM listeningFacts WHERE profileID=? AND sessionID=? AND kind='extensionCompleted'",arguments:[profileID,sid]) ?? 0
            let total:Int=totals["total"], today:Int=totals["today"], session:Int=totals["session"]
            return ListeningGrowth(totalXP:5*total,todayXP:5*today,sessionXP:5*session,dayNodeCount:today,
                                   extensionCount:n,badges:badges,newBadges:newly)
        } }
    }
}
