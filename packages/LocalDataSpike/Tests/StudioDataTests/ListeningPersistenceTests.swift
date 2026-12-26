import Foundation
import GRDB
import StudioDomain
@testable import StudioData
import XCTest

final class ListeningPersistenceTests: XCTestCase {
    private func fresh() throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        addTeardownBlock { try FileManager.default.removeItem(at: root) }
        return root.appendingPathComponent("studio.sqlite")
    }
    private func seed(_ file: URL, colliding: Bool = false) throws {
        let repo = (0..<5).reduce(URL(fileURLWithPath:#filePath)) { url,_ in url.deletingLastPathComponent() }
        let script = try String(contentsOf:repo.appendingPathComponent("config/testing/listening-v4-state.sql"),encoding:.utf8)
        var cfg=Configuration(); cfg.foreignKeysEnabled=true
        let db=try DatabaseQueue(path:file.path,configuration:cfg)
        try db.write { conn in
            try conn.execute(sql:script)
            if colliding {
                try conn.execute(sql:"CREATE TABLE listeningFacts(mine TEXT); INSERT INTO listeningFacts VALUES ('keep')")
            }
        }
        try db.close()
    }
    private static let day0 = Date(timeIntervalSince1970:1_750_000_000)
    private func fact(_ task:String="S04a",_ kind:String="completed",_ detail:String="independentFirst",
                      id: UUID=UUID(),day:Int=0,zone:TimeZone=TimeZone(secondsFromGMT:0)!) -> ListeningFact {
        ListeningFact(id:id,attemptID:UUID(),taskID:task,kind:kind,detail:detail,
                      occurredAt:Self.day0.addingTimeInterval(TimeInterval(day*86400)),timeZone:zone)
    }

    func testFrozenV4UpgradePreservesMetadataCourseAndOriginalAudioCopyWithoutInferringProgress() throws {
        let path=try fresh(), root=path.deletingLastPathComponent()
        let media=root.appendingPathComponent("P2Media"), id="f0000000-0000-4000-b000-000000000001"
        let url=media.appendingPathComponent("Audio/practice/"+id+".wav")
        try FileManager.default.createDirectory(at:url.deletingLastPathComponent(),withIntermediateDirectories:true)
        var clip=Data("RIFF".utf8); clip.append(contentsOf:[116,0,0,0]); clip.append(Data("WAVEfmt ".utf8))
        clip.append(contentsOf:[16,0,0,0,1,0,1,0,64,31,0,0,64,31,0,0,1,0,8,0])
        clip.append(Data("data".utf8)); clip.append(contentsOf:[80,0,0,0]); clip.append(Data(repeating:128,count:80))
        try clip.write(to:url)
        let bookmark=root.appendingPathComponent("synthetic-p41-bookmark.json"), sentinel=Data(#"{"version":1,"welcome":"finished"}"#.utf8)
        try sentinel.write(to:bookmark)
        try seed(path)
        let previousBytes=try Data(contentsOf:path)
        do {
            let old=try StudioDatabase(readOnlyFileURL:path)
            XCTAssertNil(try old.listeningLoad())
            XCTAssertEqual(try old.listeningGrowth(sessionID:UUID(),day:"2025-06-15"),.empty)
            XCTAssertTrue(try old.listeningReviewQueue(validTaskIDs:["S04a"]).isEmpty)
            XCTAssertTrue(try old.listeningPracticedTaskIDs(validTaskIDs:["S04a"]).isEmpty)
            XCTAssertEqual(try old.queue.read { try Int.fetchOne($0,sql:"PRAGMA user_version") },4)
        }
        XCTAssertEqual(try Data(contentsOf:path),previousBytes)
        let db=try StudioDatabase(fileURL:path,courseOnly:true)
        XCTAssertNil(try db.listeningLoad())
        try db.queue.read {
            XCTAssertEqual(try String.fetchOne($0,sql:"SELECT note FROM userMetadata"),"preserve")
            XCTAssertEqual(try Int.fetchOne($0,sql:"SELECT completedAt FROM offlineCompletions"),125)
            XCTAssertEqual(try String.fetchOne($0,sql:"SELECT token FROM offlineItemKeys"),"stable-previous")
            XCTAssertEqual(try Int.fetchOne($0,sql:"PRAGMA user_version"),5)
            XCTAssertEqual(try Int.fetchOne($0,sql:"SELECT count(*) FROM listeningFacts"),0)
            XCTAssertEqual(try Int.fetchOne($0,sql:"SELECT count(*) FROM assessments"),0)
        }
        XCTAssertEqual(try StudioAudioRepository(database:db,mediaRoot:media).verifiedBytes(id:id),clip)
        XCTAssertEqual(try Data(contentsOf:bookmark),sentinel)
    }

    func testV5CollisionRollsBackAndKeepsForeignTable() throws {
        let file=try fresh(); try seed(file,colliding:true)
        XCTAssertThrowsError(try StudioDatabase(fileURL:file))
        var cfg=Configuration();cfg.readonly=true
        let old=try DatabaseQueue(path:file.path,configuration:cfg)
        try old.read {
            XCTAssertEqual(try Int.fetchOne($0,sql:"PRAGMA user_version"),4)
            XCTAssertEqual(try String.fetchOne($0,sql:"SELECT mine FROM listeningFacts"),"keep")
            XCTAssertFalse(try $0.tableExists("listeningCheckpoints"))
            XCTAssertEqual(try Int.fetchOne($0,sql:"SELECT COUNT(*) FROM grdb_migrations"),4)
            XCTAssertEqual(try Int.fetchOne($0,sql:"SELECT completedAt FROM offlineCompletions"),125)
        }
    }

    func testCASConflictEventCollisionRollbackAndExactRetry() throws {
        let url=try fresh(), a=try StudioDatabase(fileURL:url), b=try StudioDatabase(fileURL:url)
        let session=UUID(), event=fact(), blob=Data([1]), next=Data([2])
        func save(_ db:StudioDatabase,_ expected:Int,_ bytes:Data,_ facts:[ListeningFact]) throws -> Int {
            try db.listeningSave(expected:expected,sessionID:session,courseVersion:1,payload:bytes,facts:facts)
        }
        XCTAssertEqual(try save(a,0,blob,[event]),1)
        XCTAssertEqual(try save(b,0,blob,[event]),1)
        XCTAssertThrowsError(try save(b,0,next,[event]))
        XCTAssertThrowsError(try save(b,0,blob,[fact()]))
        // The first unique insert and the new checkpoint MUST roll back if the final event collides.
        XCTAssertThrowsError(try save(a,1,next,[fact("S04b"),event]))
        XCTAssertEqual(try b.listeningLoad()?.payload,blob)
        XCTAssertEqual(try b.listeningLoad()?.revision,1)
        XCTAssertEqual(try a.queue.read { try Int.fetchOne($0,sql:"SELECT count(*) FROM listeningFacts") },1)
        XCTAssertThrowsError(try a.queue.write { try $0.execute(sql:"UPDATE listeningFacts SET detail='changed'") })
        XCTAssertThrowsError(try a.queue.write { try $0.execute(sql:"DELETE FROM listeningFacts") })
        XCTAssertEqual(try save(b,1,next,[fact("S04b")]),2)
        XCTAssertThrowsError(try save(a,0,blob,[event]))
        XCTAssertEqual(try StudioDatabase(readOnlyFileURL:url).listeningLoad()?.payload,next)
        XCTAssertEqual(try a.queue.read { try Int.fetchOne($0,sql:"SELECT count(*) FROM assessments") },0)
    }

    func testGrowthIsBoundedIdempotentProfileAndLocalDayScoped() throws {
        let db=try StudioDatabase(fileURL:fresh()), one=UUID(), repeatVisit=UUID()
        let d=fact().localDay
        var batch=["S04a","S04b","S04c","S05"].map { fact($0,"completed","assisted") }
        batch += [fact("S04a","requested","user"),fact("S04b","skipped",""),fact("S05","demoFinished",""),
                  fact("extra.pick","extensionCompleted","assisted")]
        _ = try db.listeningSave(expected:0,sessionID:one,courseVersion:1,payload:Data([1]),facts:batch)
        let g=try db.listeningGrowth(sessionID:one,day:d)
        XCTAssertEqual(g.totalXP,20); XCTAssertEqual(g.sessionXP,20); XCTAssertEqual(g.extensionCount,1)
        XCTAssertEqual(g.dayNodeCount,4); XCTAssertEqual(g.badges,Set(["deskSetup"]))
        let more=[fact(),fact(),fact("S04b",day:2),fact("S04c",day:9)]
        _ = try db.listeningSave(expected:1,sessionID:repeatVisit,courseVersion:2,payload:Data([2]),facts:more)
        let h=try db.listeningGrowth(sessionID:repeatVisit,day:d)
        XCTAssertEqual(h.totalXP,30); XCTAssertEqual(h.todayXP,20); XCTAssertEqual(h.sessionXP,10)
        XCTAssertEqual(h.badges,Set(["deskSetup","firstFind","threeDays"]))
        XCTAssertEqual(h.newBadges,Set(["firstFind","threeDays"])); XCTAssertEqual(h.extensionCount,0)
        XCTAssertEqual(try db.listeningGrowth(profileID:"another",sessionID:one,day:d).totalXP,0)
        try db.insert(LearningProfile(id:"another",displayName:"Synthetic",goal:"",locale:"en",createdAt:1,updatedAt:1))
        _ = try db.listeningSave(profileID:"another",expected:0,sessionID:one,courseVersion:1,payload:Data([3]),facts:[fact()])
        XCTAssertEqual(try db.listeningGrowth(profileID:"another",sessionID:one,day:d).todayXP,5)
        XCTAssertEqual(try db.listeningGrowth(sessionID:one,day:d).todayXP,20)
        for bad in [fact("S06","completed","independentFirst"),fact("S05","completed","skipped"),fact("extra","extensionCompleted","demo")] {
            XCTAssertThrowsError(try db.listeningSave(expected:2,sessionID:one,courseVersion:2,payload:Data([4]),facts:[bad]))
        }
        XCTAssertEqual(try db.listeningLoad()?.revision,2)
    }

    func testFrozenTimeZoneAndNoHistoryImportAcrossRelaunch() throws {
        let url=try fresh(), s=UUID(), time=Date(timeIntervalSince1970:1_735_689_600)
        let utc=TimeZone(secondsFromGMT:0)!, west=TimeZone(secondsFromGMT:-28800)!
        let a=ListeningFact(attemptID:UUID(),taskID:"S04c",kind:"completed",detail:"slow",occurredAt:time,timeZone:utc)
        let b=ListeningFact(attemptID:UUID(),taskID:"S04c",kind:"completed",detail:"afterReplay",occurredAt:time,timeZone:west)
        XCTAssertNotEqual(a.localDay,b.localDay)
        let store=try StudioDatabase(fileURL:url)
        _ = try store.listeningSave(expected:0,sessionID:s,courseVersion:1,payload:Data([3]),facts:[a,b])
        let read=try StudioDatabase(readOnlyFileURL:url)
        XCTAssertEqual(try read.listeningGrowth(sessionID:s,day:a.localDay).todayXP,5)
        XCTAssertEqual(try read.listeningGrowth(sessionID:s,day:b.localDay).totalXP,10)
        XCTAssertTrue(try read.listeningGrowth(sessionID:s,day:b.localDay).badges.isEmpty)
        XCTAssertEqual(try read.queue.read { try Set(String.fetchAll($0,sql:"SELECT zoneID FROM listeningFacts")) },Set([west.identifier,utc.identifier]))
    }
}
