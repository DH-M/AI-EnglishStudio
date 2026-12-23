import Foundation
import GRDB
import StudioDomain

/// Historical observation, not a playback command. Missing source/rate remain unknown.
public struct ListeningAudioReceipt: Sendable, Equatable {
    public let taskID:String
    public let sessionID, attemptID:UUID
    public let courseVersion:Int
    public let clipID, source:String?
    public let actualRate:Double?
}

extension StudioDatabase {
    public func listeningAudioReceipt(profileID:String = "local-owner", eventID:UUID) throws -> ListeningAudioReceipt? {
        try translated { try queue.read { db in
            guard (try Int.fetchOne(db,sql:"PRAGMA user_version") ?? 0) >= 5 else { return nil }
            guard let row = try Row.fetchOne(db,sql:"""
                SELECT taskID,sessionID,attemptID,courseVersion,detail FROM listeningFacts
                WHERE profileID=? AND eventID=? AND kind='audioFinished'
                """,arguments:[profileID,eventID.uuidString]) else { return nil }
            let session:String=row["sessionID"], attempt:String=row["attemptID"], detail:String=row["detail"]
            guard let sid=UUID(uuidString:session), let aid=UUID(uuidString:attempt) else { throw StoreError.damaged }
            struct Metadata:Decodable { let clip, source:String?; let actualRate:Double? }
            // Some early diagnostic events lack these fields. Never guess them from current assets.
            let meta=try? JSONDecoder().decode(Metadata.self,from:Data(detail.utf8))
            return ListeningAudioReceipt(taskID:row["taskID"],sessionID:sid,attemptID:aid,courseVersion:row["courseVersion"],
                                         clipID:meta?.clip,source:meta?.source,actualRate:meta?.actualRate)
        } }
    }
}
