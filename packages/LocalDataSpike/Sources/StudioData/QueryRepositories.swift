import Foundation
import GRDB
import StudioDomain

extension StudioDatabase {
    public func lessons(inUnit id: String) throws -> [Lesson] {
        try translated { try queue.read { db in
            try Row.fetchAll(db, sql: "SELECT * FROM lessons WHERE unitID=? ORDER BY position,id", arguments:[id]).map(Self.readLesson)
        } }
    }
    public func items(of kind: KnowledgeKind) throws -> [KnowledgeItem] {
        try translated { try queue.read { db in
            try Row.fetchAll(db,sql:"SELECT * FROM knowledge WHERE kind=? ORDER BY content,id",arguments:[kind.rawValue]).map(Self.readKnowledgeItem)
        } }
    }
    public func record(_ event: LearningEvent, assessment: SkillAssessment) throws {
        try translated { try queue.write { db in
            guard event.id==assessment.eventID, event.knowledgeID==assessment.knowledgeID,
                  event.profileID==assessment.profileID else { throw StoreError.invalidInput }
            try Self.add(event,to:db)
            try Self.add(assessment,to:db)
        } }
    }
    public func masteryRecord(profileID: String, knowledgeID: String, dimension: AbilityDimension) throws -> MasteryRecord? {
        try translated { try queue.read { db in
            guard try Int.fetchOne(db,sql:"SELECT 1 FROM profiles p,knowledge k WHERE p.id=? AND k.id=?",arguments:[profileID,knowledgeID]) != nil
            else { return nil }
            let args: StatementArguments = [profileID,knowledgeID,dimension.rawValue]
            let latest = try Row.fetchOne(db,sql:"SELECT * FROM assessments WHERE profileID=? AND knowledgeID=? AND dimension=? ORDER BY createdAt DESC,id DESC LIMIT 1",
                                          arguments:args).map(Self.readSkillAssessment)
            let last = try Int64.fetchOne(db,sql:"SELECT a.occurredAt FROM reviewAttempts a JOIN reviews r ON a.reviewID=r.id WHERE r.profileID=? AND r.knowledgeID=? AND r.dimension=? ORDER BY a.occurredAt DESC LIMIT 1",arguments:args)
            let next = try Int64.fetchOne(db,sql:"SELECT dueAt FROM reviews WHERE profileID=? AND knowledgeID=? AND dimension=? AND state='due' ORDER BY dueAt LIMIT 1",arguments:args)
            return MasteryRecord(profileID:profileID,knowledgeID:knowledgeID,dimension:dimension,lastAssessment:latest,lastReviewedAt:last,nextDueAt:next)
        } }
    }
    public func assessmentHistory(profileID: String, knowledgeID: String, dimension: AbilityDimension) throws -> [SkillAssessment] {
        try translated { try queue.read { db in
            try Row.fetchAll(db,sql:"SELECT * FROM assessments WHERE profileID=? AND knowledgeID=? AND dimension=? ORDER BY createdAt,id",
                             arguments:[profileID,knowledgeID,dimension.rawValue]).map(Self.readSkillAssessment)
        } }
    }
    public func revisions(forCapture id: String) throws -> [CorpusRevision] {
        try translated { try queue.read { db in
            try Row.fetchAll(db,sql:"SELECT * FROM revisions WHERE captureID=? ORDER BY ordinal,id",arguments:[id]).map(Self.readCorpusRevision)
        } }
    }
    public func dueReviews(profileID: String, through utcMilliseconds: Int64) throws -> [ReviewItem] {
        try translated { try queue.read { db in
            try Row.fetchAll(db,sql:"SELECT * FROM reviews WHERE profileID=? AND state='due' AND dueAt<=? ORDER BY dueAt,id",
                             arguments:[profileID,utcMilliseconds]).map(Self.readReviewItem)
        } }
    }
    public func completeReview(_ attempt: ReviewAttempt, nextDueAt: Int64, intervalDays: Int64) throws {
        try translated { try queue.write { db in
            guard nextDueAt >= attempt.occurredAt else { throw StoreError.invalidInput }
            guard let current = try Row.fetchOne(db, sql:"SELECT * FROM reviews WHERE id=?", arguments:[attempt.reviewID]) else { throw StoreError.notFound }
            let review = try Self.readReviewItem(current)
            guard attempt.occurredAt >= review.updatedAt, review.state != .suspended else { throw StoreError.conflict }
            try db.execute(sql:"INSERT INTO reviewAttempts (id, reviewID, occurredAt, outcome) VALUES (?,?,?,?)",
                           arguments:[attempt.id, attempt.reviewID, attempt.occurredAt, attempt.outcome.rawValue])
            // The caller owns the next due date. P2 implements no review algorithm.
            try db.execute(sql:"UPDATE reviews SET state='due',dueAt=?,intervalDays=?,updatedAt=? WHERE id=?",
                           arguments:[nextDueAt,intervalDays,attempt.occurredAt,attempt.reviewID])
        } }
    }
    public func reviewHistory(id: String) throws -> [ReviewAttempt] {
        try translated { try queue.read { db in
            try Row.fetchAll(db,sql:"SELECT id,reviewID,occurredAt,outcome FROM reviewAttempts WHERE reviewID=? ORDER BY occurredAt,id",
                             arguments:[id]).map(Self.readReviewAttempt)
        } }
    }
    public func rescheduleReview(id: String,state: ReviewState,dueAt: Int64,intervalDays: Int64,updatedAt: Int64) throws {
        try translated { try queue.write { db in
            try db.execute(sql:"UPDATE reviews SET state=?,dueAt=?,intervalDays=?,updatedAt=? WHERE id=? AND updatedAt<=?",
                           arguments:[state.rawValue,dueAt,intervalDays,updatedAt,id,updatedAt])
            guard db.changesCount==1 else {
                if try Int.fetchOne(db,sql:"SELECT 1 FROM reviews WHERE id=?",arguments:[id]) != nil { throw StoreError.conflict }
                throw StoreError.notFound
            }
        } }
    }
    public func updateProfile(_ profile: LearningProfile) throws {
        try translated { try queue.write { db in
            try db.execute(sql:"UPDATE profiles SET displayName=?,goal=?,locale=?,updatedAt=? WHERE id=? AND createdAt=? AND updatedAt<=?",
                           arguments:[profile.displayName,profile.goal,profile.locale,profile.updatedAt,profile.id,profile.createdAt,profile.updatedAt])
            guard db.changesCount==1 else {
                if try Int.fetchOne(db,sql:"SELECT 1 FROM profiles WHERE id=?",arguments:[profile.id]) != nil { throw StoreError.conflict }
                throw StoreError.notFound
            }
        } }
    }
    public func deleteCapture(id: String) throws {
        try translated { try queue.write { db in
            guard try Int.fetchOne(db,sql:"SELECT 1 FROM captures WHERE id=?",arguments:[id]) != nil else { throw StoreError.notFound }
            try AudioSchema.prepareCaptureRemoval(db,id:id)
            try db.execute(sql:"DELETE FROM captures WHERE id=?",arguments:[id])
        } }
    }
    public func ensureRecordingCapture(id: UUID, originalCreatedAt: Int64) throws -> String {
        try translated { try queue.write { db in
            guard originalCreatedAt>=0 else { throw StoreError.invalidInput }
            let key = "p0-audio:" + id.uuidString.lowercased(), owner = "local-owner"
            if let row = try Row.fetchOne(db,sql:"SELECT * FROM captures WHERE id=?",arguments:[key]) {
                let prior = try Self.readCaptureRecord(row)
                guard prior.profileID==owner, prior.inputMode == .audio, prior.rawText==nil,
                      prior.createdAt==originalCreatedAt else { throw StoreError.conflict }
            } else {
                if try Int.fetchOne(db,sql:"SELECT 1 FROM profiles WHERE id=?",arguments:[owner]) == nil {
                    try Self.add(LearningProfile(id:owner,displayName:"本机学习者",goal:"",locale:"en-US",createdAt:originalCreatedAt,updatedAt:originalCreatedAt),to:db)
                }
                try Self.add(CaptureRecord(id:key,profileID:owner,inputMode:.audio,rawText:nil,createdAt:originalCreatedAt,updatedAt:originalCreatedAt),to:db)
            }
            return key
        } }
    }
}
