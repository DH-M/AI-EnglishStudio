import Foundation
import GRDB
import StudioDomain

extension StudioDatabase {
    /// A real tap in free exploration is an observation, not a listening attempt,
    /// prompt receipt, assessment or completion. The course resolves the selected
    /// object before calling. Store only stable content identifiers, never learner text.
    public func recordRoomExploration(objectID:String, courseVersion:Int, at date:Date,
                                      eventID:UUID) throws {
        let time = date.timeIntervalSince1970
        let bytes = objectID.utf8
        guard courseVersion >= 2, (1...64).contains(bytes.count),
              bytes.allSatisfy({ (97...122).contains($0) || (48...57).contains($0) || $0 == 45 }),
              time.isFinite, (0..<253402300800).contains(time) else { throw StoreError.invalidInput }
        let ms=Int64(time*1000), key="p42-explore:" + eventID.uuidString.lowercased()
        let event=LearningEvent(id:key,profileID:"local-owner",knowledgeID:nil,lessonID:nil,
            kind:"roomObjectExplored",result:"my-room/v\(courseVersion)/\(objectID)",createdAt:ms,updatedAt:ms)
        try translated { try queue.write { db in
            if let existing = try Row.fetchOne(db,sql:"SELECT * FROM events WHERE id=?",arguments:[key]) {
                guard try Self.readLearningEvent(existing) == event else { throw StoreError.conflict }
                return
            }
            // Match the existing stable local profile; never overwrite a chosen name.
            try db.execute(sql:"""
                INSERT INTO profiles(id,displayName,goal,locale,createdAt,updatedAt)
                VALUES('local-owner',?,'','en-US',?,?) ON CONFLICT(id) DO NOTHING
                """,arguments:["\u{672C}\u{5730}\u{5B66}\u{4E60}\u{8005}",ms,ms])
            try Self.add(event,to:db)
        } }
    }
}
