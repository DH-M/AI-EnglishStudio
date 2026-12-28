import Foundation
import XCTest
import Darwin
import GRDB
import StudioDomain
@testable import StudioData

final class SpeakingStoreTests:XCTestCase {
    private enum Injected:Error{case failure}
    private let session=UUID(uuidString:"F0000000-0000-4000-A000-000000000001")!
    private let attempt=UUID(uuidString:"F0000000-0000-4000-A000-000000000002")!
    private let clip=UUID(uuidString:"F0000000-0000-4000-A000-000000000003")!
    private let other=UUID(uuidString:"F0000000-0000-4000-A000-000000000004")!
    private let bytes=Data([4,8,15,16,23,42])
    private func uniqueDir()throws -> URL {
        let url=FileManager.default.temporaryDirectory.appendingPathComponent("speaking-check-"+UUID().uuidString,isDirectory:true)
        try FileManager.default.createDirectory(at:url,withIntermediateDirectories:false)
        addTeardownBlock{try FileManager.default.removeItem(at:url)};return url
    }
    private func old(_ dir:URL)throws -> URL {
        let url=dir.appendingPathComponent("fixture.sqlite")
        let source=(0..<5).reduce(URL(fileURLWithPath:#filePath)){p,_ in p.deletingLastPathComponent()}
        let q=try DatabaseQueue(path:url.path)
        for n in ["listening-v4-state.sql","personal-knowledge-v5-extension.sql","speaking-v6-frozen.sql"] {
            let sql=try String(contentsOf:source.appendingPathComponent("config/testing").appendingPathComponent(n),encoding:.utf8)
            try q.write{try $0.execute(sql:sql)}
        }
        try q.close();return url
    }
    private func setup(_ dir:URL)throws -> (URL,StudioDatabase,SpeakingClipStore){
        let url=try old(dir),db=try StudioDatabase(fileURL:url,courseOnly:true)
        try db.enableSpeaking()
        return (url,db,SpeakingClipStore(database:db,root:dir.appendingPathComponent("SpeakingMedia")))
    }
    private func save(_ store:SpeakingClipStore,_ id:UUID)throws{
        try store.save(id:id,session:session,attempt:attempt,bytes:bytes,durationMs:500,createdMs:12000,saveFact:ev(id,clipID:id))
    }
    private func ev(_ event:UUID,clipID:UUID?=nil,content:UInt8=1)->SpeakingEventWrite {
        SpeakingEventWrite(id:event,sessionID:session,attemptID:attempt,occurredMs:123000,learningDay:"2026-12-28",metadata:Data([content]),clip:clipID)
    }
    func testV6FixtureUpgradePreservesLegacyAndUnknownData()throws {
        let root=try uniqueDir(),url=try old(root),source=root.appendingPathComponent("legacy-user-recording.m4a")
        try bytes.write(to:source)
        let oldDB=try StudioDatabase(fileURL:url,courseOnly:true),before=try oldDB.listeningLoad(),knowledge=try oldDB.personalKnowledgeSnapshot()
        XCTAssertFalse(try oldDB.hasSpeakingSchema());XCTAssertNil(try oldDB.speakingStoryData());XCTAssertEqual(knowledge.cards.count,1)
        try oldDB.enableSpeaking();try oldDB.enableSpeaking()
        let reopened=try StudioDatabase(fileURL:url)
        try reopened.enablePersonalKnowledge();XCTAssertTrue(try reopened.hasSpeakingSchema())
        XCTAssertEqual(try reopened.listeningLoad(),before)
        XCTAssertEqual(try reopened.personalKnowledgeSnapshot().cards,knowledge.cards)
        XCTAssertEqual(try reopened.personalKnowledgeSnapshot().receipts,knowledge.receipts)
        try reopened.queue.read{d in
            XCTAssertEqual(try Int.fetchOne(d,sql:"PRAGMA user_version"),7)
            XCTAssertEqual(try String.fetchOne(d,sql:"SELECT text FROM userSpeakingExtension"),"independent user extension")
            XCTAssertEqual(try String.fetchOne(d,sql:"SELECT relativePath FROM audioAssets WHERE captureID='copied-source'"),"Audio/practice/f0000000-0000-4000-b000-000000000001.wav")
            XCTAssertEqual(try Int.fetchOne(d,sql:"SELECT completedAt FROM offlineCompletions"),125)
            XCTAssertEqual(try Int.fetchOne(d,sql:"SELECT SUM(creditRule) FROM listeningFacts"),1)
            XCTAssertNil(try Row.fetchOne(d,sql:"PRAGMA foreign_key_check"))
        }
        XCTAssertEqual(try Data(contentsOf:source),bytes)
        for sql in ["PRAGMA user_version=500","DROP TABLE personalAIHeads"] {
            let badDir=try uniqueDir(),bad=try old(badDir),q=try DatabaseQueue(path:bad.path)
            try q.writeWithoutTransaction{d in try d.execute(sql:"PRAGMA foreign_keys=OFF");try d.execute(sql:sql)}
            try q.close();let prior=try Data(contentsOf:bad)
            XCTAssertThrowsError(try StudioDatabase(fileURL:bad,courseOnly:true))
            XCTAssertEqual(try Data(contentsOf:bad),prior)
        }
    }
    func testSessionCheckpointBookmarkAndImmutableReceipts()throws {
        let dir=try uniqueDir(),(url,db,store)=try setup(dir)
        let eid=UUID();try save(store,clip)
        try db.speakingApply(session:session,events:[ev(eid,clipID:clip)],story:.replace(Data([7])),bookmark:.replace(Data([9])),finish:false)
        try db.speakingApply(session:session,events:[ev(eid,clipID:clip)],story:.keep,bookmark:.keep,finish:false)
        XCTAssertThrowsError(try db.speakingApply(session:session,events:[ev(eid,content:2)],story:.clear,bookmark:.clear,finish:false))
        let cold=try StudioDatabase(readOnlyFileURL:url)
        XCTAssertEqual(try cold.speakingStoryData(),Data([7]));XCTAssertEqual(try cold.speakingBookmarkData(),Data([9]))
        try store.delete(clip)
        try db.speakingApply(session:session,events:[ev(eid,clipID:clip)],story:.keep,bookmark:.keep,finish:true)
        try db.speakingApply(session:session,events:[],story:.clear,bookmark:.keep,finish:true)
        // Changing the bookmark in the completed review is not reopening the session.
        try db.speakingApply(session:session,events:[],story:.keep,bookmark:.replace(Data([3])),finish:false)
        XCTAssertEqual(try cold.speakingBookmarkData(),Data([3]))
        let later=UUID()
        try db.speakingApply(session:later,events:[],story:.keep,bookmark:.replace(Data([4])),finish:false)
        try db.speakingApply(session:session,events:[],story:.keep,bookmark:.clear,finish:false)
        XCTAssertEqual(try cold.speakingBookmarkData(),Data([4]))
        try db.speakingApply(session:later,events:[],story:.keep,bookmark:.clear,finish:false)
        try db.speakingApply(session:session,events:[],story:.keep,bookmark:.replace(Data([9])),finish:false)
        XCTAssertNil(try cold.speakingBookmarkData())
        XCTAssertThrowsError(try db.speakingApply(session:session,events:[],story:.replace(Data([7])),bookmark:.keep,finish:false))
        XCTAssertNil(try cold.speakingStoryData());XCTAssertNil(try cold.speakingBookmarkData())
        try db.queue.read{d in
            XCTAssertEqual(try Int.fetchOne(d,sql:"SELECT count(*) FROM speakingEvents"),2)
            XCTAssertEqual(try Int.fetchOne(d,sql:"SELECT count(*) FROM speakingClipLinks"),0)
            XCTAssertEqual(try Int.fetchOne(d,sql:"SELECT count(*) FROM speakingSessions WHERE ended=1"),1)
        }
    }
    func testClipSaveCollisionMissingPendingDeletionAndRecovery()throws {
        let dir=try uniqueDir(),(url,db,store)=try setup(dir)
        XCTAssertThrowsError(try store.save(id:clip,session:session,attempt:attempt,bytes:bytes,durationMs:500,createdMs:12000,saveFact:ev(clip,clipID:clip),step:{if $0 == .published {throw Injected.failure}}))
        let stagedView=SpeakingClipStore(database:try StudioDatabase(fileURL:url),root:store.root)
        XCTAssertThrowsError(try stagedView.bytes(for:clip))
        XCTAssertEqual(try stagedView.list(session:session).map(\.state),["recoverable"])
        XCTAssertEqual(try stagedView.list(session:UUID(),includeOlderReservations:true).first?.sessionID,session)
        XCTAssertTrue(try stagedView.mediaFacts(session:session).isEmpty)
        XCTAssertEqual(try stagedView.stagedOrigin(id:clip,session:session),Data([1]))
        try stagedView.recoverStaged(id:clip,confirmed:ev(clip,clipID:clip))
        try save(store,clip);try save(store,clip);try save(store,other)
        // No UI save callback: the actual durable file commit itself created the two facts.
        let reopenedFacts=SpeakingClipStore(database:try StudioDatabase(fileURL:url),root:store.root)
        XCTAssertEqual(try reopenedFacts.mediaFacts(session:session).compactMap(\.clip).count,2)
        XCTAssertEqual(try reopenedFacts.savedOrigin(id:clip,session:session),Data([1]))
        try db.speakingApply(session:session,events:[],story:.clear,bookmark:.keep,finish:true)
        let heard=ev(UUID(),clipID:clip,content:8)
        try reopenedFacts.heard(heard,clip:clip);try reopenedFacts.heard(heard,clip:clip)
        XCTAssertEqual(try reopenedFacts.mediaFacts(session:session).count,3)
        XCTAssertNil(try db.speakingStoryData())
        XCTAssertThrowsError(try store.save(id:clip,session:session,attempt:attempt,bytes:Data([3]),durationMs:500,createdMs:12000,saveFact:ev(clip,clipID:clip)))
        XCTAssertEqual(try store.bytes(for:clip),bytes);XCTAssertEqual(try store.list(session:session).count,2)
        XCTAssertThrowsError(try store.delete(clip,step:{if $0 == .marked {throw Injected.failure}}))
        XCTAssertThrowsError(try store.bytes(for:clip))
        let restored=SpeakingClipStore(database:try StudioDatabase(fileURL:url),root:store.root)
        try restored.recoverPending();try restored.delete(clip)
        XCTAssertEqual(try restored.mediaFacts(session:session).compactMap(\.clip),[other])
        XCTAssertThrowsError(try restored.heard(heard,clip:clip))
        XCTAssertEqual(try restored.bytes(for:other),bytes)
        XCTAssertThrowsError(try save(restored,clip));XCTAssertThrowsError(try restored.bytes(for:clip))
        try FileManager.default.removeItem(at:store.root.appendingPathComponent(other.uuidString.lowercased()+".m4a"))
        XCTAssertEqual(try restored.list(session:session).map(\.state).sorted(),["deleted","missing"])
        let staged=UUID();XCTAssertThrowsError(try store.save(id:staged,session:session,attempt:attempt,bytes:bytes,durationMs:100,createdMs:1,saveFact:ev(staged,clipID:staged),step:{if $0 == .published{throw Injected.failure}}))
        try store.abandon(staged);XCTAssertThrowsError(try store.bytes(for:staged))
        XCTAssertTrue(try db.hasSpeakingSchema())
    }
    func testDeletionFileAndTransactionFailurePreserveHistory()throws{
        let dir=try uniqueDir(),(_,db,store)=try setup(dir);try save(store,clip)
        XCTAssertThrowsError(try store.delete(clip,step:{if $0 == .beforeMark{throw Injected.failure}}))
        XCTAssertEqual(try store.bytes(for:clip),bytes)
        let f=store.root.appendingPathComponent(clip.uuidString.lowercased()+".m4a"),wrong=Data([9,9,9,9,9,9]);try wrong.write(to:f)
        XCTAssertThrowsError(try store.delete(clip));XCTAssertEqual(try Data(contentsOf:f),wrong)
        XCTAssertEqual(try store.list(session:session).first?.state,"pending")
        let repair=try FileHandle(forWritingTo:f);try repair.truncate(atOffset:0);try repair.write(contentsOf:bytes);try repair.close()
        // A copied same-hash file subsequently put at the same name is not the
        // original deletion target. Its stored inode witness does not match.
        let original=dir.appendingPathComponent("held-original"),copy=dir.appendingPathComponent("replacement")
        try bytes.write(to:copy);try FileManager.default.moveItem(at:f,to:original);try FileManager.default.moveItem(at:copy,to:f)
        XCTAssertThrowsError(try store.recoverPending());XCTAssertEqual(try Data(contentsOf:f),bytes)
        try FileManager.default.removeItem(at:f);try FileManager.default.moveItem(at:original,to:f)
        XCTAssertThrowsError(try store.delete(clip,step:{if $0 == .beforeFinish{throw Injected.failure}}))
        XCTAssertFalse(FileManager.default.fileExists(atPath:f.path));XCTAssertThrowsError(try store.bytes(for:clip))
        try store.recoverPending()
        XCTAssertEqual(try store.list(session:session).map(\.state),["deleted"])
        try db.queue.read{d in XCTAssertEqual(try Int.fetchOne(d,sql:"SELECT COUNT(*) FROM speakingClips WHERE deletion IS NOT NULL"),1)}
        // Exercise the descriptor reader at a chunk boundary and past one and two chunks.
        for size in [65536,65537,131073] {
            let id=UUID()
            let payload=Data((0..<size).map { UInt8(truncatingIfNeeded:$0 ^ ($0 >> 16)) })
            try store.save(id:id,session:session,attempt:attempt,bytes:payload,durationMs:500,
                           createdMs:12000,saveFact:ev(id,clipID:id))
            XCTAssertEqual(try store.bytes(for:id),payload)
            let path=store.root.appendingPathComponent(id.uuidString.lowercased()+".m4a")
            var changed=payload;changed[size-1] ^= 0xff
            try changed.write(to:path)
            XCTAssertThrowsError(try store.bytes(for:id))
            XCTAssertEqual(try Data(contentsOf:path),changed)
        }
    }
    func testUnrelatedFilesLinksAndForeignClipsAreNeverRemoved()throws{
        let dir=try uniqueDir(),(_,db,store)=try setup(dir)
        try save(store,clip);let f=store.root.appendingPathComponent(clip.uuidString.lowercased()+".m4a")
        let orphan=store.root.appendingPathComponent(UUID().uuidString+".m4a");try bytes.write(to:orphan)
        let foreign=SpeakingClipStore(database:db,root:store.root,owner:"second-fixture")
        XCTAssertThrowsError(try foreign.delete(clip));XCTAssertThrowsError(try save(foreign,clip))
        try FileManager.default.linkItem(at:f,to:dir.appendingPathComponent("shared"))
        XCTAssertThrowsError(try store.delete(clip));XCTAssertTrue(FileManager.default.fileExists(atPath:f.path))
        try FileManager.default.removeItem(at:f)
        try FileManager.default.createSymbolicLink(at:f,withDestinationURL:orphan)
        XCTAssertThrowsError(try store.recoverPending());XCTAssertEqual(try Data(contentsOf:orphan),bytes)
        try FileManager.default.removeItem(at:f)
        try store.recoverPending();XCTAssertEqual(try Data(contentsOf:orphan),bytes)
    }
    func testCrossProcessCrashDuringDeleteAndReopen()throws{
        #if os(macOS)
        let fm=FileManager.default,env=ProcessInfo.processInfo.environment
        if let nonce=env["P43_SYNTHETIC_XCTEST_CHILD"],let uid=UUID(uuidString:nonce),uid.uuidString==nonce {
            let dir=fm.temporaryDirectory.appendingPathComponent("speaking-check-"+nonce,isDirectory:true)
            let marker=dir.appendingPathComponent("isolated.fixture")
            guard try String(contentsOf:marker,encoding:.utf8)==nonce else{XCTFail("Not an isolated fixture");return}
            let db=try StudioDatabase(fileURL:dir.appendingPathComponent("fixture.sqlite"))
            let store=SpeakingClipStore(database:db,root:dir.appendingPathComponent("SpeakingMedia"))
            guard try db.speakingStoryData()==Data([0x56]),try db.speakingBookmarkData()==Data([0x42]) else{XCTFail("Real cold restoration failed");return}
            try store.delete(clip,step:{stage in if stage == .unlinked {
                try String(getpid()).write(to:dir.appendingPathComponent("child-pid.proof"),atomically:true,encoding:.utf8)
                _exit(73)
            }})
            XCTFail("Expected deliberate isolated child exit");return
        }
        let dir=try uniqueDir(),nonce=String(dir.lastPathComponent.dropFirst("speaking-check-".count))
        try nonce.write(to:dir.appendingPathComponent("isolated.fixture"),atomically:true,encoding:.utf8)
        let (url,db,store)=try setup(dir);try save(store,clip);try save(store,other)
        let legacyRel="Audio/practice/f0000000-0000-4000-b000-000000000001.wav"
        let legacy=dir.appendingPathComponent("P2Media").appendingPathComponent(legacyRel)
        let expected=try XCTUnwrap(Data(base64Encoded:"UklGRnQAAABXQVZFZm10IBAAAAABAAEAQB8AAEAfAAABAAgAZGF0YVAAAACAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgA=="))
        try fm.createDirectory(at:legacy.deletingLastPathComponent(),withIntermediateDirectories:true);try expected.write(to:legacy)
        let oldListening=try db.listeningLoad(),oldCards=try db.personalKnowledgeSnapshot(),oldRewards=try db.queue.read{d in try Int.fetchOne(d,sql:"SELECT SUM(creditRule) FROM listeningFacts")}
        guard oldListening != nil,oldCards.cards.count==1,oldRewards==1 else {XCTFail("Old fixture data missing");return}
        try db.speakingApply(session:session,events:[ev(UUID())],story:.replace(Data([0x56])),bookmark:.replace(Data([0x42])),finish:false)
        let proc=Process();proc.executableURL=URL(fileURLWithPath:"/usr/bin/xcrun")
        proc.arguments=["xctest","-XCTest",NSStringFromClass(type(of:self))+"/testCrossProcessCrashDuringDeleteAndReopen",Bundle(for:type(of:self)).bundleURL.path]
        var e=env;e["P43_SYNTHETIC_XCTEST_CHILD"]=nonce;proc.environment=e;proc.standardOutput=FileHandle.nullDevice;proc.standardError=FileHandle.nullDevice
        try proc.run()
        let deadline=Date().addingTimeInterval(45)
        while proc.isRunning && Date()<deadline {Thread.sleep(forTimeInterval:0.05)}
        if proc.isRunning {proc.terminate();XCTFail("Isolated child timed out");return}
        guard proc.terminationStatus==73 else {XCTFail("Isolated child did not reach requested kill point");return}
        let pid=try String(contentsOf:dir.appendingPathComponent("child-pid.proof"),encoding:.utf8)
        XCTAssertNotEqual(pid,String(getpid()))
        let fresh=try StudioDatabase(fileURL:url),restored=SpeakingClipStore(database:fresh,root:store.root)
        XCTAssertEqual(try restored.list(session:session).first(where:{$0.id==clip})?.state,"pending")
        XCTAssertThrowsError(try restored.bytes(for:clip));try restored.recoverPending()
        XCTAssertEqual(try restored.list(session:session).first(where:{$0.id==clip})?.state,"deleted")
        XCTAssertEqual(try restored.bytes(for:other),bytes);XCTAssertEqual(try fresh.speakingStoryData(),Data([0x56]))
        let preserved=try fresh.queue.read {d -> Bool in
            guard let row=try Row.fetchOne(d,sql:"SELECT relativePath,checksum,byteCount FROM audioAssets WHERE captureID='copied-source'") else{return false}
            let path:String=row["relativePath"],sum:String=row["checksum"],size:Int=row["byteCount"]
            let actual=try Data(contentsOf:legacy),rewards=try Int.fetchOne(d,sql:"SELECT SUM(creditRule) FROM listeningFacts")
            return path==legacyRel && actual==expected && SpeakingClipStore.digest(actual)==sum && actual.count==size && rewards==oldRewards
        }
        let cards=try fresh.personalKnowledgeSnapshot()
        guard preserved,try fresh.listeningLoad()==oldListening,cards.cards==oldCards.cards,cards.receipts==oldCards.receipts,
              try fresh.speakingBookmarkData()==Data([0x42]),Int32(pid) != nil,pid != String(getpid()),try restored.list(session:session).first(where:{$0.id==clip})?.state=="deleted",try restored.bytes(for:other)==bytes,try fresh.speakingStoryData()==Data([0x56]) else {XCTFail("Cross-process evidence incomplete");return}
        print("P43_CROSS_PROCESS_RECEIPT parent="+String(getpid())+" child="+pid+" childExit=73 checkpointRestored=true deletionRecovered=true legacyPreserved=true")
        #else
        XCTFail("Independent-process fixture is a macOS SwiftPM gate.")
        #endif
    }
}
