import Foundation
import GRDB
import StudioDomain

/// Payloads are encoded exclusively from the app's closed lesson DTOs; no file
/// path, transcript, prompt, or learner free text is an accepted persistence field.
public enum SpeakingChange: Sendable { case keep, clear, replace(Data) }
public struct SpeakingEventWrite: Sendable {
    public let id:UUID, sessionID:UUID, attemptID:UUID, occurredMs:Int64, learningDay:String, metadata:Data, clip:UUID?
    public init(id:UUID,sessionID:UUID,attemptID:UUID,occurredMs:Int64,learningDay:String,metadata:Data,clip:UUID?) {
        self.id=id;self.sessionID=sessionID;self.attemptID=attemptID;self.occurredMs=occurredMs
        self.learningDay=learningDay;self.metadata=metadata;self.clip=clip
    }
}
public struct SpeakingClipInfo: Equatable, Sendable {
    public let id:UUID, sessionID:UUID, attemptID:UUID
    public let durationMs:Int, createdMs:Int64, state:String, exampleLineID:String?
    public var canPlay:Bool {state=="available"}
}
extension StudioDatabase {
    static func speakingEnsure(_ db:Database) throws {
        guard try Int.fetchOne(db,sql:"PRAGMA application_id")==StudioSchema.applicationID,
              try Int.fetchOne(db,sql:"PRAGMA user_version")==7 else {throw StoreError.unsupportedSchema}
    }
    static func speakingOwner(_ owner:String,_ db:Database,ms:Int64) throws {
        if owner=="local-owner" {
            try db.execute(sql:"INSERT INTO profiles(id,displayName,goal,locale,createdAt,updatedAt) VALUES(?,'本机学习者','','en-US',?,?) ON CONFLICT(id) DO NOTHING",arguments:[owner,ms,ms])
        }
        guard try Int.fetchOne(db,sql:"SELECT 1 FROM profiles WHERE id=?",arguments:[owner])==1 else {throw StoreError.notFound}
    }
    static func speakingSession(_ owner:String,_ session:UUID,_ db:Database) throws {
        try db.execute(sql:"INSERT INTO speakingSessions(owner,session,ended,generation) VALUES(?,?,0,(SELECT COALESCE(MAX(generation),0)+1 FROM speakingSessions WHERE owner=?)) ON CONFLICT(owner,session) DO NOTHING",arguments:[owner,session.uuidString,owner])
    }
    public func speakingApply(session:UUID,events:[SpeakingEventWrite],story:SpeakingChange,bookmark:SpeakingChange,finish:Bool) throws {
        try speakingApply(owner:"local-owner",session:session,events:events,story:story,bookmark:bookmark,finish:finish)
    }
    internal func speakingApply(owner:String,session:UUID,events:[SpeakingEventWrite],story:SpeakingChange,bookmark:SpeakingChange,finish:Bool) throws {
        guard events.count<=1024, events.allSatisfy({$0.sessionID==session && !$0.metadata.isEmpty && $0.metadata.count<=16384 && $0.occurredMs>=0 && $0.learningDay.utf8.count==10}) else {throw StoreError.invalidInput}
        try translated {try queue.write {db in
            try Self.speakingEnsure(db);try Self.speakingOwner(owner,db,ms:events.first?.occurredMs ?? Int64(Date().timeIntervalSince1970*1000))
            try Self.speakingSession(owner,session,db)
            let ended=try Int.fetchOne(db,sql:"SELECT ended FROM speakingSessions WHERE owner=? AND session=?",arguments:[owner,session.uuidString]) == 1
            for e in events {
                let args:StatementArguments=[owner,session.uuidString,e.id.uuidString,e.attemptID.uuidString,e.occurredMs,e.learningDay,e.metadata]
                if let existing=try Row.fetchOne(db,sql:"SELECT session,attempt,occurredMs,learningDay,payload FROM speakingEvents WHERE owner=? AND event=?",arguments:[owner,e.id.uuidString]) {
                    let a:String=existing["session"],b:String=existing["attempt"],c:Int64=existing["occurredMs"],d:String=existing["learningDay"],p:Data=existing["payload"]
                    guard a==session.uuidString && b==e.attemptID.uuidString && c==e.occurredMs && d==e.learningDay && p==e.metadata else {throw StoreError.conflict}
                    continue // A replay must never recreate links after clip deletion.
                }
                guard !ended else {throw StoreError.conflict}
                try db.execute(sql:"INSERT INTO speakingEvents(owner,session,event,attempt,occurredMs,learningDay,payload) VALUES(?,?,?,?,?,?,?)",arguments:args)
                if let clip=e.clip {
                    if let record=try Row.fetchOne(db,sql:"SELECT owner,session,attempt,state FROM speakingClips WHERE clip=?",arguments:[clip.uuidString]) {
                        let ro:String=record["owner"],rs:String=record["session"],st:String=record["state"]
                        guard ro==owner && rs==session.uuidString else {throw StoreError.conflict}
                        if st=="available" {try db.execute(sql:"INSERT INTO speakingClipLinks(owner,event,clip) VALUES(?,?,?)",arguments:[owner,e.id.uuidString,clip.uuidString])}
                    } else {throw StoreError.notFound}
                }
            }
            if finish {
                if !ended {try db.execute(sql:"UPDATE speakingSessions SET ended=1 WHERE owner=? AND session=? AND ended=0",arguments:[owner,session.uuidString])}
                try db.execute(sql:"DELETE FROM speakingStory WHERE owner=? AND session=?",arguments:[owner,session.uuidString])
            } else {
                switch story {
                case .keep:break
                case .clear:try db.execute(sql:"DELETE FROM speakingStory WHERE owner=? AND session=?",arguments:[owner,session.uuidString])
                case .replace(let p):
                    guard !ended, (1...524288).contains(p.count) else {throw StoreError.conflict}
                    // Replacing an older story explicitly closes its resume capability.
                    // A delayed callback for the superseded session can no longer reclaim the slot.
                    try db.execute(sql:"UPDATE speakingSessions SET ended=1 WHERE owner=? AND ended=0 AND session<>(?) AND session IN (SELECT session FROM speakingStory WHERE owner=?)",arguments:[owner,session.uuidString,owner])
                    try db.execute(sql:"INSERT INTO speakingStory(owner,session,payload) VALUES(?,?,?) ON CONFLICT(owner) DO UPDATE SET session=excluded.session,payload=excluded.payload",arguments:[owner,session.uuidString,p])
                }
            }
            let bookmarkPayload:Data?
            switch bookmark {
            case .keep:return
            case .clear:bookmarkPayload=nil
            case .replace(let p):guard (1...2048).contains(p.count) else {throw StoreError.invalidInput};bookmarkPayload=p
            }
            // Explicit review-page bookmark changes are legal after completion;
            // an older session must not replace or resurrect a newer bookmark.
            let head=try Int64.fetchOne(db,sql:"SELECT s.generation FROM speakingBookmark b JOIN speakingSessions s ON s.owner=b.owner AND s.session=b.session WHERE b.owner=?",arguments:[owner]) ?? 0
            guard let mine=try Int64.fetchOne(db,sql:"SELECT generation FROM speakingSessions WHERE owner=? AND session=?",arguments:[owner,session.uuidString]) else {throw StoreError.damaged}
            if mine>=head {
                try db.execute(sql:"INSERT INTO speakingBookmark(owner,session,payload) VALUES(?,?,?) ON CONFLICT(owner) DO UPDATE SET session=excluded.session,payload=excluded.payload",arguments:[owner,session.uuidString,bookmarkPayload])
            }

        }}
    }
    public func hasSpeakingSchema() throws -> Bool {try translated {try queue.read {d in try Int.fetchOne(d,sql:"PRAGMA user_version")==7}}}
    public func speakingStoryData() throws -> Data? {
        try translated {try queue.read {db in guard try Int.fetchOne(db,sql:"PRAGMA user_version")==7 else {return nil};return try Data.fetchOne(db,sql:"SELECT s.payload FROM speakingStory s JOIN speakingSessions t ON t.owner=s.owner AND t.session=s.session WHERE s.owner='local-owner' AND t.ended=0")}}
    }
    public func speakingBookmarkData() throws -> Data? {
        try translated {try queue.read {db in guard try Int.fetchOne(db,sql:"PRAGMA user_version")==7 else {return nil};return try Data.fetchOne(db,sql:"SELECT payload FROM speakingBookmark WHERE owner='local-owner' AND payload IS NOT NULL")}}
    }
}
