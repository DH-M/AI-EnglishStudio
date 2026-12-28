import Foundation
import StudioData

extension StudioWorkspace {
    private func speakingEncode<T:Encodable>(_ v:T)throws -> Data {
        let e=JSONEncoder();e.outputFormatting=[.sortedKeys];return try e.encode(v)
    }
    private func speakingDay(_ date:Date)->String {
        let f=DateFormatter();f.locale=Locale(identifier:"en_US_POSIX");f.calendar=Calendar(identifier:.gregorian);f.timeZone=TimeZone.current;f.dateFormat="yyyy-MM-dd";return f.string(from:date)
    }
    private func speakingWrite(_ f:P43Fact)throws -> SpeakingEventWrite{
        guard var rec=try JSONSerialization.jsonObject(with:speakingEncode(f)) as? [String:Any] else {throw Issue.fixture}
        rec.removeValue(forKey:"clipRef")
        let fields:[String:Any]=["packageID":P43Content.packageID,"packageVersion":P43Content.edition,"courseID":P43Content.courseID,"lessonID":P43Content.lessonID,"fact":rec]
        let data=try JSONSerialization.data(withJSONObject:fields,options:[.sortedKeys])
        return .init(id:f.id,sessionID:f.scope.sessionID,attemptID:f.scope.attemptID,occurredMs:Int64(f.occurredAtUTC.timeIntervalSince1970*1000),learningDay:f.learningDay,metadata:data,clip:f.clipRef)
    }
    private func speakingDecodeMedia(_ data:Data,clip:UUID?)throws -> P43Fact {
        guard let env=try JSONSerialization.jsonObject(with:data) as? [String:Any],
              env["packageVersion"] as? String==P43Content.edition,env["courseID"] as? String==P43Content.courseID,
              var rec=env["fact"] as? [String:Any],rec["clipRef"]==nil else{throw Issue.fixture}
        rec["clipRef"]=clip?.uuidString
        return try JSONDecoder().decode(P43Fact.self,from:JSONSerialization.data(withJSONObject:rec))
    }
    func speakingApply(_ effects:[P43Effect],sessionID:UUID)throws {
        var parts:[(UUID,[P43Effect])]=[],current=sessionID
        for e in effects {
            switch e {case .event(let f):current=f.scope.sessionID
            case .checkpoint(let point):if let point{current=point.sessionID}
            case .stop,.play:continue
            default:break}
            if parts.last?.0 != current{parts.append((current,[]))}
            parts[parts.count-1].1.append(e)
        }
        for (sid,part) in parts {try speakingApplyPart(part,session:sid)}
    }
    private func speakingApplyPart(_ effects:[P43Effect],session:UUID)throws{
        var events:[SpeakingEventWrite]=[],story=SpeakingChange.keep,bookmark=SpeakingChange.keep,finish=false,changed=false
        for effect in effects {
            switch effect {
            case .event(let f):
                guard f.scope.sessionID==session else {throw Issue.fixture}
                // Actual save/playback owns durable media facts. A delayed UI mirror may never synthesize a second one.
                if ["clipSaved","clipHeard"].contains(f.kind){continue}
                events.append(try speakingWrite(f));changed=true
                if f.kind=="sessionEnded" && ["completed","restarted"].contains(f.phase){finish=true}
            case .checkpoint(let point):
                if let point {
                    guard point.sessionID==session,P43Content.canRestore(point),
                          var object=try JSONSerialization.jsonObject(with:speakingEncode(point)) as? [String:Any] else {throw Issue.fixture}
                    // Build media history from the durable ledger on restoration, NOT from stale path-bearing clip references.
                    object["facts"]=try point.facts.filter{!["clipSaved","clipHeard"].contains($0.kind)}.map{try JSONSerialization.jsonObject(with:speakingEncode($0))}
                    story = .replace(try JSONSerialization.data(withJSONObject:object,options:[.sortedKeys]))
                } else {story = .clear}
                changed=true
            case .bookmark(let point):
                if let point {guard P43Content.canRestore(point) else {throw Issue.fixture};bookmark = .replace(try speakingEncode(point))} else {bookmark = .clear}
                changed=true
            default:break
            }
        }
        if changed{try speakingStore().speakingApply(session:session,events:events,story:story,bookmark:bookmark,finish:finish)}
    }
    func speakingResume()throws -> P43Snapshot? {
        guard let data=try speakingReadStore()?.speakingStoryData() else{return nil}
        let raw=try JSONDecoder().decode(P43Snapshot.self,from:data)
        guard P43Content.canRestore(raw), var object=try JSONSerialization.jsonObject(with:data) as? [String:Any] else {throw Issue.fixture}
        let all=(raw.facts.filter{!["clipSaved","clipHeard"].contains($0.kind)} + (try speakingMediaFacts(raw.sessionID))).sorted{
            $0.occurredAtUTC != $1.occurredAtUTC ? $0.occurredAtUTC<$1.occurredAtUTC : $0.id.uuidString<$1.id.uuidString
        }
        object["facts"]=try all.map{try JSONSerialization.jsonObject(with:speakingEncode($0))}
        let result=try JSONDecoder().decode(P43Snapshot.self,from:JSONSerialization.data(withJSONObject:object))
        guard P43Content.canRestore(result) else {throw Issue.fixture};return result
    }
    func speakingHasValidStoryCheckpoint()throws -> Bool {try speakingResume() != nil}
    func speakingBookmark()throws -> P43Bookmark?{
        guard let data=try speakingReadStore()?.speakingBookmarkData() else{return nil}
        let b=try JSONDecoder().decode(P43Bookmark.self,from:data);guard P43Content.canRestore(b) else {throw Issue.fixture};return b
    }
    private func speakingClipWriter()throws -> SpeakingClipStore {try SpeakingClipStore(database:speakingStore(),root:speakingMediaDirectory())}
    func speakingMediaFacts(_ session:UUID)throws -> [P43Fact]{
        guard let db=try speakingReadStore(),try db.hasSpeakingSchema() else{return []}
        let store=try SpeakingClipStore(database:db,root:speakingMediaDirectory(create:false))
        return try store.mediaFacts(session:session).map{row in
            let f=try speakingDecodeMedia(row.metadata,clip:row.clip)
            guard f.scope.sessionID==session,f.phase=="completed",["clipSaved","clipHeard"].contains(f.kind) else {throw Issue.fixture}
            return f
        }
    }
    func speakingSaveClip(_ id:UUID,_ scope:P43MediaScope,bytes:Data,duration:Int,created:Int64)throws {
        guard let page=scope.pageID,let layout=P43LayoutID(rawValue:scope.layoutID),P43Mode(rawValue:scope.mode) != nil else{throw Issue.fixture}
        let origin=P43Scope(pageID:page,sessionID:scope.sessionID,attemptID:scope.attemptID,taskID:scope.node,layout:layout,layoutRevision:scope.revision)
        let date=Date(),f=P43Fact(id:id,scope:origin,activityID:"my-room.speaking."+scope.mode,source:scope.source,kind:"clipSaved",phase:"completed",objectID:scope.objectID,lineID:nil,helpKind:nil,clipRef:id,revealed:false,knowledgeIDs:[],dimensions:[],occurredAtUTC:date,learningDay:speakingDay(date))
        try speakingClipWriter().save(id:id,session:scope.sessionID,attempt:scope.attemptID,bytes:bytes,durationMs:duration,createdMs:created,exampleLineID:scope.exampleLineID,saveFact:try speakingWrite(f))
    }
    func speakingClipHeard(_ id:UUID,session:UUID,eventID:UUID,at date:Date)throws {
        let store=try speakingClipWriter()
        let old=try speakingDecodeMedia(store.savedOrigin(id:id,session:session),clip:id)
        let f=P43Fact(id:eventID,scope:old.scope,activityID:old.activityID,source:old.source,kind:"clipHeard",phase:"completed",objectID:old.objectID,lineID:nil,helpKind:nil,clipRef:id,revealed:false,knowledgeIDs:[],dimensions:[],occurredAtUTC:date,learningDay:speakingDay(date))
        try store.heard(try speakingWrite(f),clip:id)
    }
    func speakingRecoverClip(_ id:UUID,originSession:UUID)throws {
        let store=try speakingClipWriter()
        let old=try speakingDecodeMedia(store.stagedOrigin(id:id,session:originSession),clip:id)
        let date=Date()
        guard old.id==id,old.scope.sessionID==originSession,old.kind=="clipSaved" else {throw Issue.fixture}
        let f=P43Fact(id:id,scope:old.scope,activityID:old.activityID,source:old.source,kind:"clipSaved",phase:"completed",objectID:old.objectID,lineID:nil,helpKind:nil,clipRef:id,revealed:false,knowledgeIDs:[],dimensions:[],occurredAtUTC:date,learningDay:speakingDay(date))
        try store.recoverStaged(id:id,confirmed:speakingWrite(f))
    }
    func speakingClipBytes(_ id:UUID)throws -> Data{try speakingClipWriter().bytes(for:id)}
    func speakingDeleteClip(_ id:UUID)throws {try speakingClipWriter().delete(id)}
    func speakingAbandonClip(_ id:UUID)throws {try speakingClipWriter().abandon(id)}
    func speakingClips(_ session:UUID)throws -> [SpeakingClipInfo]{
        guard let db=try speakingReadStore(),try db.hasSpeakingSchema() else{return []}
        let store=try speakingClipWriter()
        try? store.recoverPending()
        return try store.list(session:session,includeOlderReservations:true)
    }
}
