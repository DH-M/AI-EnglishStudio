import GRDB
import StudioDomain

extension StudioDatabase: ListeningPracticeHistoryRepository {
    /// Projection of append-only v5 facts; no new table/migration, no read-side write.
    /// Dismissing a suggestion appends reviewRemoved in the same transaction as the
    /// current checkpoint. Only genuinely newer evidence can re-add it. Do not
    /// infer a difficulty from a hint request that was never displayed, a skip, an
    /// accidental tap, an automatic replay, or a single voluntary replay.
    public func listeningReviewQueue(profileID: String = "local-owner",
                                     validTaskIDs: Set<String>) throws -> [ListeningReviewItem] {
        guard !validTaskIDs.isEmpty else { return [] }
        return try translated { try queue.read { db in
            guard (try Int.fetchOne(db,sql:"PRAGMA user_version") ?? 0) >= 5 else { return [] }
            let reasons = ["marked","afterDemo","correctedError","assisted","repeatedReplay"]
            let rows = try Row.fetchAll(db,sql:Self.listeningReviewSQL,arguments:[profileID])
            return try rows.compactMap { row -> ListeningReviewItem? in
                let task: String = row["taskID"], rank: Int = row["priority"]
                guard validTaskIDs.contains(task) else { return nil }
                guard (1...reasons.count).contains(rank) else { throw StoreError.damaged }
                return ListeningReviewItem(taskID:task,reason:reasons[rank-1])
            }
        } }
    }

    /// Candidate IDs for a challenge are tasks the learner actually completed, not
    /// every task in the bundle or on a previous screen. The caller additionally
    /// enforces current layout, media, and action constraints when drawing.
    public func listeningPracticedTaskIDs(profileID: String = "local-owner",
                                          validTaskIDs: Set<String>) throws -> Set<String> {
        guard !validTaskIDs.isEmpty else { return [] }
        return try translated { try queue.read { db in
            guard (try Int.fetchOne(db,sql:"PRAGMA user_version") ?? 0) >= 5 else { return [] }
            let ids = try String.fetchAll(db,sql:"""
                SELECT DISTINCT taskID FROM listeningFacts WHERE profileID=?
                  AND (kind IN ('completed','extensionCompleted') OR (courseVersion>=2 AND kind='practiceCompleted' AND detail!='earlyAction'))
                """,arguments:[profileID])
            return validTaskIDs.intersection(ids)
        } }
    }

    // seq is the serialized commit order, even across a local-day/time-zone change.
    // Support signals must be from this exact attempt and no later than its first
    // personal completion. Related review actions after completion are not evidence.
    static let listeningReviewSQL = """
        WITH scoped AS (
            SELECT seq, taskID, sessionID, attemptID, kind, detail
            FROM listeningFacts
            WHERE profileID=? AND NOT (kind='practiceCompleted' AND detail='earlyAction')
              AND (courseVersion>=2 OR kind NOT IN
                ('practiceCompleted','reviewMarked','reviewRemoved','userReplay'))
              AND kind IN
               ('completed','extensionCompleted','practiceCompleted','reviewMarked','reviewRemoved',
                'wrongConfirmed','helpPresented','demoCompleted','userReplay')
        ), timeline AS (
            SELECT *,
               COALESCE(MAX(CASE WHEN kind='reviewRemoved' THEN seq END)
                  OVER (PARTITION BY taskID),0) AS removed,
               MIN(CASE WHEN kind IN ('completed','extensionCompleted','practiceCompleted') THEN seq END)
                  OVER (PARTITION BY taskID,sessionID,attemptID) AS terminal
            FROM scoped
        ), attempts AS (
            SELECT taskID,
               CASE
                 WHEN MAX(kind='reviewMarked')=1 THEN 1
                 WHEN MAX(kind='demoCompleted')=1 OR MAX(kind IN ('completed','extensionCompleted','practiceCompleted') AND detail='afterDemo')=1 THEN 2
                 WHEN MAX(kind='wrongConfirmed')=1 THEN 3
                 WHEN MAX(kind='helpPresented')=1 OR MAX(kind IN ('completed','extensionCompleted','practiceCompleted') AND detail='slow')=1 THEN 4
                 WHEN SUM(kind='userReplay')>=2 THEN 5
                 ELSE 0
               END AS priority, MAX(seq) AS evidence
            FROM timeline
            WHERE seq > removed AND (kind='reviewMarked' OR (terminal IS NOT NULL AND seq<=terminal))
            GROUP BY taskID,sessionID,attemptID
        ), ranked AS (
            SELECT *,ROW_NUMBER() OVER (PARTITION BY taskID ORDER BY priority,evidence DESC) AS choice
            FROM attempts WHERE priority>0
        )
        SELECT taskID,priority FROM ranked WHERE choice=1 ORDER BY priority,evidence DESC,taskID
        """
}
