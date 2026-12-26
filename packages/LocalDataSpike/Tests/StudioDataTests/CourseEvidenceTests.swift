import Foundation
import GRDB
import CryptoKit
import StudioDomain
@testable import StudioData
import XCTest

final class CourseEvidenceTests: XCTestCase {
    private typealias JSON = [String:Any]
    private func root() throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString,isDirectory:true)
        try FileManager.default.createDirectory(at:root,withIntermediateDirectories:true)
        addTeardownBlock { try FileManager.default.removeItem(at:root) }
        return root
    }
    private func item(_ id: String, mode: String = "recall", keys: [String] = ["cup","desk"], kind: String = "scene",
                      auditory: Bool = false) -> JSON {
        var v:JSON=["id":id,"mode":mode,"kind":kind,"english":"The cup is on my desk.","helpZH":"Help",
                    "knowledgeIds":keys,"dimensions":["sceneUse","speaking"],"prompt":"Describe the room."]
        if ["understand","recognize"].contains(mode) {
            v["options"]=["desk","bag"]; v["answer"]="desk"; v["dimensions"] = auditory ? ["soundDiscrimination"]:["readingComprehension"]
            v["requiresPlayback"]=auditory
        }
        return v
    }
    private func pack(_ id:String="alpha", version:Int=1, items:[JSON], meaning:String="a drinking vessel") -> JSON {
        ["schemaVersion":2,"version":version,"id":id,"title":"Room","language":"en","accent":"en-US","level":"1","sourceID":"ours",
         "sources":[["id":"ours","creator":"Tests","license":"original","origin":"Synthetic test fixture"]],
         "assets":[],"knowledge":[["id":"cup","kind":"word","content":"cup","meaning":meaning],
                                   ["id":"desk","kind":"word","content":"desk","meaning":"a work table"]],
         "lessons":[["id":"first","sceneID":"room","sceneTitle":"Room","title":"Room","items":items]]]
    }
    private func publish(_ json:JSON, root:URL, db:StudioDatabase) throws {
        try JSONSerialization.data(withJSONObject:json,options:.sortedKeys).write(to:root.appendingPathComponent("manifest.json"))
        try db.importCoursePack(at:root)
    }
    private func count(_ db:StudioDatabase, _ table:String) throws -> Int {
        try db.queue.read { try Int.fetchOne($0,sql:"SELECT count(*) FROM \(table)") ?? -1 }
    }
    private func fact(_ a:CourseAction,_ attempt:UUID,_ item:String="choose",version:Int=1,time:Double=5,
                      id:UUID=UUID(),index:Int?=nil) -> CourseFact {
        .init(eventID:id,attemptID:attempt,packID:"alpha",version:version,lessonID:"first",itemID:item,
              action:a,choiceIndex:index,occurredAt:Date(timeIntervalSince1970:time))
    }

    func testKnowledgeReuseConflictAndAtomicReferences() throws {
        let dir=try root(), db=try StudioDatabase(fileURL:dir.appendingPathComponent("studio.sqlite"))
        try publish(pack(items:[item("say")]),root:dir,db:db)
        try publish(pack("beta",items:[item("again",keys:["cup"])]),root:dir,db:db)
        XCTAssertEqual(try db.knowledgeItem(id:"cup")?.content,"cup")
        XCTAssertEqual(try count(db,"knowledge"),2); XCTAssertEqual(try count(db,"courseActivityKnowledge"),3)
        XCTAssertThrowsError(try publish(pack("conflict",items:[item("a")],meaning:"different concept"),root:dir,db:db))
        for invalid in [item("missing",keys:["unknown"]),item("repeated",keys:["cup","cup"])] {
            XCTAssertThrowsError(try publish(pack("bad",items:[invalid]),root:dir,db:db))
        }
        var unusable=item("question"); unusable["mode"]="recognize"
        XCTAssertThrowsError(try publish(pack("bad",items:[unusable]),root:dir,db:db))
        var leaks=item("before-recall"); leaks["requiresPlayback"]=true
        var wrongKind=item("before-transfer",mode:"transfer"); wrongKind["kind"]="listening"
        let notListening=item("understand",mode:"understand")
        for badMode in [leaks,wrongKind,notListening] {
            XCTAssertThrowsError(try publish(pack("bad-mode",items:[badMode]),root:dir,db:db))
        }
        XCTAssertEqual(try count(db,"offlinePacks"),2); XCTAssertEqual(try count(db,"knowledge"),2)
    }

    func testAttemptFactsAreIdempotentCausalAndUnscored() throws {
        let dir=try root(), db=try StudioDatabase(fileURL:dir.appendingPathComponent("studio.sqlite"))
        try publish(pack(items:[item("choose",mode:"recognize",kind:"phonics",auditory:true),item("text",mode:"recognize"),
                                item("say",mode:"transfer"),item("model",mode:"imitate")]),root:dir,db:db)
        let a=UUID(), played=fact(.playedModel,a), correct=fact(.selectedCorrect,a,index:0)
        XCTAssertThrowsError(try db.recordCourseFact(correct)) // button tap, cancellation, or incomplete voice cannot unlock it
        try db.recordCourseFact(played); try db.recordCourseFact(played)
        XCTAssertThrowsError(try db.recordCourseFact(fact(.usedHint,a,id:played.eventID)))
        XCTAssertThrowsError(try db.recordCourseFact(fact(.playedModel,a,time:6,id:played.eventID)))
        XCTAssertThrowsError(try db.recordCourseFact(fact(.selectedCorrect,a,time:4,index:0)))
        XCTAssertThrowsError(try db.recordCourseFact(fact(.selectedCorrect,a,index:1)))
        try db.recordCourseFact(fact(.selectedIncorrect,a,index:1)); try db.recordCourseFact(correct)
        XCTAssertThrowsError(try db.recordCourseFact(fact(.selectedCorrect,a,id:correct.eventID,index:1)))
        let context = try db.queue.read { try Row.fetchOne($0,sql:"SELECT assisted,heardModel,choiceIndex FROM courseFactContext WHERE eventID=?",arguments:["course:"+correct.eventID.uuidString.lowercased()]) }
        XCTAssertEqual(context?["assisted"] as Int?,1); XCTAssertEqual(context?["heardModel"] as Int?,1)
        XCTAssertEqual(context?["choiceIndex"] as Int?,0)
        try db.recordCourseFact(fact(.selectedCorrect,UUID(),"text",index:0)) // reading choice has no artificial audio gate
        let model=UUID(); XCTAssertThrowsError(try db.recordCourseFact(fact(.followedAlong,model,"model")))
        try db.recordCourseFact(fact(.playedModel,model,"model")); try db.recordCourseFact(fact(.followedAlong,model,"model"))
        let oral=UUID()
        XCTAssertThrowsError(try db.recordCourseFact(fact(.independentlyExpressed,oral,"say")))
        try db.recordCourseFact(fact(.beganRecall,oral,"say")); try db.recordCourseFact(fact(.usedHint,oral,"say"))
        XCTAssertThrowsError(try db.recordCourseFact(fact(.transferred,oral,"say")))
        XCTAssertThrowsError(try db.recordCourseFact(fact(.independentlyExpressed,oral,"say")))
        try db.recordCourseFact(fact(.revealedAnswer,oral,"say")); try db.recordCourseFact(fact(.answeredAfterReveal,oral,"say"))
        let skip=UUID(); try db.recordCourseFact(fact(.skipped,skip,"text"))
        XCTAssertThrowsError(try db.recordCourseFact(fact(.selectedCorrect,skip,"text",index:0)))
        try db.recordCourseFact(fact(.recorded,skip,"text")) // factual late file publication, not oral skill
        for time in [10.0,20.0] {
            let later=UUID(); try db.recordCourseFact(fact(.beganRecall,later,"say",time:time))
            try db.recordCourseFact(fact(.transferred,later,"say",time:time))
        }
        XCTAssertEqual(try count(db,"events"),16); XCTAssertEqual(try count(db,"courseFactKnowledge"),32)
        XCTAssertEqual(try count(db,"assessments"),0); XCTAssertEqual(try count(db,"offlineCompletions"),0)
    }

    func testVersionSnapshotsSurviveUpgradeAndRemap() throws {
        let dir=try root(), db=try StudioDatabase(fileURL:dir.appendingPathComponent("studio.sqlite"))
        try publish(pack(items:[item("speak")]),root:dir,db:db)
        let earlier=fact(.beganRecall,UUID(),"speak"); try db.recordCourseFact(earlier)
        try db.markCourseItemComplete(packID:"alpha",lessonID:"first",itemID:"speak")
        var next=pack(version:2,items:[item("speak-again",keys:["desk"])])
        next["itemAliases"]=[["fromLesson":"first","fromItem":"speak","toLesson":"first","toItem":"speak-again"]]
        try publish(next,root:dir,db:db)
        try db.recordCourseFact(earlier) // an acknowledged old retry remains safe after upgrade
        XCTAssertThrowsError(try db.recordCourseFact(fact(.recorded,UUID(),"speak")))
        XCTAssertThrowsError(try db.recordCourseFact(fact(.recorded,earlier.attemptID,"speak-again",version:2)))
        try db.recordCourseFact(fact(.beganRecall,UUID(),"speak-again",version:2))
        XCTAssertEqual(try db.lessonProgress(packID:"alpha",lessonID:"first"),["speak-again"])
        XCTAssertEqual(try count(db,"events"),2)
        XCTAssertEqual(try db.queue.read { try String.fetchAll($0,sql:"SELECT c.version||':'||h.knowledgeID FROM courseFactContext c JOIN courseFactKnowledge h USING(eventID) ORDER BY c.version,h.position") },["1:cup","1:desk","2:desk"])
    }

    func testV3MigrationPreservesRecordedCopyAndHistoricalCompletion() throws {
        let dir=try root(), file=dir.appendingPathComponent("studio.sqlite"), media=dir.appendingPathComponent("P2Media")
        let aid="01234567-89ab-4cde-8fab-0123456789ab", relative="Audio/original/01234567-89ab-4cde-8fab-0123456789ab.wav"
        // Tiny synthetic 8 kHz WAV, no device microphone and no personal data.
        var wave=Data("RIFF".utf8); wave.append(contentsOf:[116,0,0,0]); wave.append(Data("WAVEfmt ".utf8))
        wave.append(contentsOf:[16,0,0,0,1,0,1,0,64,31,0,0,64,31,0,0,1,0,8,0])
        wave.append(Data("data".utf8)); wave.append(contentsOf:[80,0,0,0]); wave.append(Data(repeating:128,count:80))
        let sound=media.appendingPathComponent(relative)
        try FileManager.default.createDirectory(at:sound.deletingLastPathComponent(),withIntermediateDirectories:true)
        try wave.write(to:sound)
        var legacy=pack(items:[["id":"speak","kind":"scene","english":"A cup.","helpZH":"Help"]])
        legacy["schemaVersion"]=1; legacy.removeValue(forKey:"knowledge")
        let bytes=try JSONSerialization.data(withJSONObject:legacy,options:.sortedKeys)
        do {
            var cfg=Configuration(); cfg.foreignKeysEnabled=true
            let old=try DatabaseQueue(path:file.path,configuration:cfg)
            try StudioSchema.migrator().migrate(old,upTo:"studio-v3-offline-courses")
            try old.write { db in
                try db.execute(sql:"""
                    INSERT INTO profiles VALUES('local-owner','Fixture','','en-US',1,1);
                    INSERT INTO captures VALUES('old-capture','local-owner','audio',NULL,1,1);
                    """)
                try db.execute(sql:"INSERT INTO audioAssets VALUES(?,?,?,?,?,?,?,?,?,?)",
                               arguments:[aid,"old-capture","original","wav",relative,wave.count,10,CheckedPack.hash(wave),1,"ready"])
                try db.execute(sql:"INSERT INTO offlinePacks VALUES(?,?,?,?)",arguments:["alpha",1,CheckedPack.hash(bytes),bytes])
                try db.execute(sql:"""
                    INSERT INTO offlineIdentities VALUES('alpha','historic','scene');
                    INSERT INTO offlineItemKeys VALUES('alpha','first','speak','historic',1);
                    INSERT INTO offlineCompletions VALUES('local-owner','alpha','historic',9);
                    """)
            }
            try old.close()
        }
        let db=try StudioDatabase(fileURL:file,courseOnly:true), repo=StudioAudioRepository(database:db,mediaRoot:media)
        try publish(pack(version:2,items:[item("speak")]),root:dir,db:db)
        XCTAssertEqual(try db.lessonProgress(packID:"alpha",lessonID:"first"),["speak"])
        XCTAssertEqual(try repo.assets(for:"old-capture").map(\.id),[aid])
        XCTAssertEqual(try repo.verifiedBytes(id:aid),wave)
        XCTAssertEqual(try count(db,"events"),0); XCTAssertEqual(try count(db,"assessments"),0)
        XCTAssertEqual(try db.queue.read { try Int.fetchOne($0,sql:"PRAGMA user_version") },5)
        XCTAssertEqual(try db.queue.read { try Int.fetchOne($0,sql:"SELECT completedAt FROM offlineCompletions") },9)
        XCTAssertTrue(try db.queue.read { try Row.fetchAll($0,sql:"PRAGMA foreign_key_check").isEmpty })
    }
}
