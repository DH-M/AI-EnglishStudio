import Foundation
import GRDB
import StudioDomain

extension StudioDatabase {
    /// Persist one raw P2 LearningEvent plus its immutable course context in a single writer
    /// transaction. The client owns the event id (retry) and the attempt id (practice session).
    /// Never promote actions to assessments or award a completion here.
    public func recordCourseFact(_ fact: CourseFact) throws {
        let seconds = fact.occurredAt.timeIntervalSince1970
        guard seconds.isFinite, seconds >= 0, seconds < 253_402_300_800, fact.version > 0 else { throw StoreError.invalidInput }
        let ms = Int64(seconds * 1000)
        let id = "course:" + fact.eventID.uuidString.lowercased(), attempt = fact.attemptID.uuidString.lowercased()
        try translated { try queue.write { db in
            if let existing = try Row.fetchOne(db,sql:"""
                SELECT c.packID,c.version,c.lessonID,c.itemID,c.attemptID,c.choiceIndex,e.kind,e.createdAt FROM courseFactContext c
                JOIN events e ON e.id=c.eventID WHERE c.eventID=?
                """,arguments:[id]) {
                let pack:String=existing["packID"], rev:Int=existing["version"], lesson:String=existing["lessonID"]
                let item:String=existing["itemID"], session:String=existing["attemptID"], kind:String=existing["kind"]
                let happened:Int64=existing["createdAt"], choice:Int?=existing["choiceIndex"]
                guard pack == fact.packID, rev == fact.version, lesson == fact.lessonID, item == fact.itemID,
                      session == attempt, kind == fact.action.rawValue, happened == ms, choice == fact.choiceIndex else { throw StoreError.conflict }
                return // also works after upgrading or retiring the authored item
            }
            guard let target = try Row.fetchOne(db,sql:"""
                SELECT k.token,a.mode,a.dimensions,a.hasChoice,a.needsListening,a.choiceCount,a.answerIndex
                FROM offlinePacks p JOIN offlineItemKeys k ON k.packID=p.id
                JOIN courseActivityMap a ON a.packID=k.packID AND a.token=k.token
                WHERE p.id=? AND p.version=? AND k.lessonID=? AND k.itemID=? AND k.active=1
                """,arguments:[fact.packID,fact.version,fact.lessonID,fact.itemID]) else { throw StoreError.notFound }
            let token:String=target["token"], modeRaw:String=target["mode"], dimensions:String=target["dimensions"]
            let choices:Bool=target["hasChoice"], needsListening:Bool=target["needsListening"]
            guard let mode = CourseActivityMode(rawValue:modeRaw) else { throw StoreError.damaged }
            var heard = false, assisted = false
            if let last = try Row.fetchOne(db,sql:"""
                SELECT c.packID,c.version,c.lessonID,c.itemID,c.assisted,c.heardModel,e.createdAt
                FROM courseFactContext c JOIN events e ON e.id=c.eventID WHERE c.attemptID=? ORDER BY c.rowid DESC LIMIT 1
                """,arguments:[attempt]) {
                let pack:String=last["packID"], rev:Int=last["version"], lesson:String=last["lessonID"], item:String=last["itemID"], prev:Int64=last["createdAt"]
                guard pack == fact.packID, rev == fact.version, lesson == fact.lessonID, item == fact.itemID,
                      ms >= prev else { throw StoreError.conflict }
                heard = last["heardModel"]; assisted = last["assisted"]
            }
            let prior = Set(try String.fetchAll(db,sql:"SELECT DISTINCT e.kind FROM courseFactContext c JOIN events e ON e.id=c.eventID WHERE c.attemptID=?",arguments:[attempt]))
            guard !prior.contains("skipped") || fact.action == .recorded else { throw StoreError.invalidInput }
            let generates = [CourseActivityMode.recall,.apply,.transfer,.review].contains(mode)
            let isChoice = fact.action == .selectedCorrect || fact.action == .selectedIncorrect
            guard isChoice == (fact.choiceIndex != nil) else { throw StoreError.invalidInput }
            let hasExpression = !prior.isDisjoint(with:["independentlyExpressed","answeredAfterReveal","transferred","respondedWithSupport"])
            switch fact.action {
            case .playedModel:
                heard = true
                if [.recall,.apply,.transfer,.review].contains(mode) { assisted = true }
            case .selectedCorrect, .selectedIncorrect:
                let count:Int=target["choiceCount"], answer:Int?=target["answerIndex"]
                guard choices, !needsListening || heard, !prior.contains("selectedCorrect"),
                      let choice = fact.choiceIndex, (0..<count).contains(choice), let answer,
                      (answer == choice) == (fact.action == .selectedCorrect) else { throw StoreError.invalidInput }
                if prior.contains("selectedIncorrect") { assisted = true }
            case .usedHint, .revealedAnswer, .skipped:
                assisted = true
            case .answeredAfterReveal, .respondedWithSupport:
                guard generates, prior.contains("beganRecall"), !hasExpression, assisted,
                      fact.action == .answeredAfterReveal ? prior.contains("revealedAnswer") : !prior.contains("revealedAnswer")
                else { throw StoreError.invalidInput }
            case .independentlyExpressed:
                guard !assisted, prior.contains("beganRecall"), !hasExpression, generates else { throw StoreError.invalidInput }
            case .followedAlong: guard mode == .imitate, heard, !prior.contains("followedAlong") else { throw StoreError.invalidInput }
            case .transferred: guard mode == .transfer, !assisted, prior.contains("beganRecall"), !hasExpression else { throw StoreError.invalidInput }
            case .beganRecall: guard generates, !prior.contains("beganRecall") else { throw StoreError.invalidInput }
            case .recorded: break
            }
            let keys = try String.fetchAll(db,sql:"SELECT knowledgeID FROM courseActivityKnowledge WHERE packID=? AND token=? ORDER BY position",arguments:[fact.packID,token])
            guard let first = keys.first else { throw StoreError.damaged }
            try db.execute(sql:"""
                INSERT INTO profiles(id,displayName,goal,locale,createdAt,updatedAt) VALUES('local-owner','Local learner','','en-US',?,?)
                ON CONFLICT(id) DO NOTHING
                """,arguments:[ms,ms])
            // P2's optional lessonID is an FK to authored P2 lessons (not namespaced pack lessons).
            // The pack lesson, item and all knowledge IDs are captured without minting fake P2 lessons.
            try Self.add(LearningEvent(id:id,profileID:"local-owner",knowledgeID:first,lessonID:nil,kind:fact.action.rawValue,
                                        result:"observed",createdAt:ms,updatedAt:ms),to:db)
            try db.execute(sql:"INSERT INTO courseFactContext VALUES(?,?,?,?,?,?,?,?,?,?,?,?)",
                           arguments:[id,attempt,fact.packID,fact.version,fact.lessonID,fact.itemID,token,modeRaw,dimensions,assisted,heard,fact.choiceIndex])
            for (n,key) in keys.enumerated() {
                try db.execute(sql:"INSERT INTO courseFactKnowledge VALUES(?,?,?)",arguments:[id,n,key])
            }
        } }
    }
}
