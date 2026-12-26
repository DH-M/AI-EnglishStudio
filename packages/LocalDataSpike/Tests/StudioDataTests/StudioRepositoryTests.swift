import Foundation
import GRDB
import StudioDomain
import XCTest
@testable import StudioData

final class StudioRepositoryTests: XCTestCase {
    private func file() throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at:dir, withIntermediateDirectories:false)
        addTeardownBlock { try FileManager.default.removeItem(at:dir) }
        return dir.appendingPathComponent("studio.sqlite")
    }

    private func profile(_ id:String = "p") -> LearningProfile {
        LearningProfile(id:id,displayName:"Synthetic",goal:"offline",locale:"en-US",createdAt:1,updatedAt:1)
    }
    private func word(_ id:String = "w") -> KnowledgeItem {
        KnowledgeItem(id:id,kind:.word,content:"cup",meaning:"synthetic",difficulty:1,createdAt:1,updatedAt:1)
    }
    private func event(_ id:String,_ profile:String="p") -> LearningEvent {
        LearningEvent(id:id,profileID:profile,knowledgeID:"w",lessonID:nil,kind:"test",result:"synthetic",createdAt:1,updatedAt:1)
    }
    private func observation(_ id:String,_ eventID:String,_ dim:AbilityDimension,_ level:Int64,owner:String="p") -> SkillAssessment {
        SkillAssessment(id:id,profileID:owner,knowledgeID:"w",dimension:dim,eventID:eventID,level:level,evidence:"sample",createdAt:1,updatedAt:1)
    }

    /// Independent frozen SQL, never the migrator under test. v1 was a pre-release P2
    /// core format, not a previously shipped learner DB. P0/P1 archives are unrelated.
    private func frozenV1(_ url:URL, conflict:Bool=false) throws {
        let legacy=try DatabaseQueue(path:url.path)
        try legacy.write { db in
            try db.execute(sql:"""
                PRAGMA application_id=1163088964;
                PRAGMA user_version=1;
                CREATE TABLE grdb_migrations(identifier TEXT NOT NULL PRIMARY KEY);
                INSERT INTO grdb_migrations VALUES ('studio-v1-core');
                CREATE TABLE profiles(id TEXT NOT NULL PRIMARY KEY CHECK(length(trim(id))>0),displayName TEXT NOT NULL,goal TEXT NOT NULL,locale TEXT NOT NULL,
                    createdAt INTEGER NOT NULL CHECK(typeof(createdAt)='integer' AND createdAt>=0),updatedAt INTEGER NOT NULL CHECK(typeof(updatedAt)='integer' AND updatedAt>=0),
                    CHECK(updatedAt>=createdAt), CHECK(length(trim(locale))>0));
                CREATE TABLE captures(id TEXT NOT NULL PRIMARY KEY CHECK(length(trim(id))>0),profileID TEXT NOT NULL REFERENCES profiles(id) ON DELETE RESTRICT,
                    inputMode TEXT NOT NULL CHECK(inputMode IN ('text','audio','mixed')),rawText TEXT,createdAt INTEGER NOT NULL CHECK(typeof(createdAt)='integer' AND createdAt>=0),
                    updatedAt INTEGER NOT NULL CHECK(typeof(updatedAt)='integer' AND updatedAt>=0),CHECK(updatedAt>=createdAt),
                    CHECK((inputMode='audio' AND rawText IS NULL) OR (inputMode IN ('text','mixed') AND length(trim(coalesce(rawText,'')))>0)));
                INSERT INTO profiles VALUES ('old','Legacy','Keep','en-US',2,2);
                INSERT INTO captures VALUES ('old-note','old','text','Original fixture',3,3);
                """)
            if conflict { try db.execute(sql:"CREATE TABLE reviews(foreignPayload TEXT); INSERT INTO reviews VALUES ('preserve');") }
        }
    }

    func testEmptyDatabaseAndReadOnlyReopen() throws {
        let url=try file()
        XCTAssertThrowsError(try StudioDatabase(readOnlyFileURL:url)) { XCTAssertEqual($0 as? StoreError,.notFound) }
        XCTAssertFalse(FileManager.default.fileExists(atPath:url.path))
        do {
            let store=try StudioDatabase(fileURL:url)
            XCTAssertEqual(try store.validationSnapshot().profiles,0)
            try store.insert(profile())
        }
        let readonly=try StudioDatabase(readOnlyFileURL:url)
        XCTAssertEqual(try readonly.learningProfile(id:"p"),profile())
        XCTAssertThrowsError(try readonly.insert(profile("other")))
        let rw=try StudioDatabase(fileURL:url)
        XCTAssertNil(try rw.learningProfile(id:"other"))
    }

    func testFrozenV1MigrationPreservesOriginal() throws {
        let v5 = ["studio-v1-core", "studio-v2-learning", "studio-v3-offline-courses",
                  "studio-v4-course-evidence", "studio-v5-room-listening"]

        func verify(_ expected: [String], open: (URL) throws -> StudioDatabase) throws {
            let url = try file()
            try frozenV1(url)
            XCTAssertThrowsError(try StudioDatabase(readOnlyFileURL: url))

            func checkSchema(_ store: StudioDatabase) throws {
                try store.queue.read { db in
                    XCTAssertEqual(try Int.fetchOne(db, sql: "PRAGMA user_version"), expected.count)
                    XCTAssertEqual(try String.fetchAll(db, sql: "SELECT identifier FROM grdb_migrations ORDER BY rowid"), expected)
                }
            }

            do {
                let store = try open(url)
                try checkSchema(store)
                XCTAssertEqual(try store.captureRecord(id: "old-note")?.rawText, "Original fixture")
                try store.insert(CorpusRevision(id: "r", captureID: "old-note", kind: .manual,
                                                text: "New", source: "test", ordinal: 1, createdAt: 4, updatedAt: 4))
            }
            let later = try open(url)
            try checkSchema(later)
            XCTAssertEqual(try later.revisions(forCapture: "old-note").map(\.text), ["New"])
            XCTAssertEqual(try later.captureRecord(id: "old-note")?.rawText, "Original fixture")
        }

        try verify(v5) { try StudioDatabase(fileURL: $0, courseOnly: true) }
        try verify(v5 + ["studio-v6-personal-knowledge"]) { try StudioDatabase(fileURL: $0) }
    }

    func testMigrationFailureLeavesV1DataAndDDLIntact() throws {
        let url=try file(); try frozenV1(url,conflict:true)
        XCTAssertThrowsError(try StudioDatabase(fileURL:url))
        var config=Configuration(); config.readonly=true
        let inspect=try DatabaseQueue(path:url.path,configuration:config)
        try inspect.read { db in
            XCTAssertEqual(try Int.fetchOne(db,sql:"PRAGMA user_version"),1)
            XCTAssertEqual(try String.fetchAll(db,sql:"SELECT identifier FROM grdb_migrations"),["studio-v1-core"])
            XCTAssertFalse(try db.tableExists("courses")) // created early in the failed migration
            XCTAssertEqual(try String.fetchOne(db,sql:"SELECT rawText FROM captures WHERE id='old-note'"),"Original fixture")
            XCTAssertEqual(try String.fetchOne(db,sql:"SELECT foreignPayload FROM reviews"),"preserve")
            XCTAssertEqual(try String.fetchOne(db,sql:"PRAGMA integrity_check"),"ok")
        }
    }
    func testForeignFutureAndInvalidFilesAreNotReset() throws {
        let raw=try file()
        try Data("not a db: private-test-sentinel".utf8).write(to:raw)
        let bytes=try Data(contentsOf:raw)
        XCTAssertThrowsError(try StudioDatabase(fileURL:raw)) { error in
            XCTAssertTrue(error is StoreError); XCTAssertFalse(String(describing:error).contains("private-test-sentinel"))
        }
        XCTAssertEqual(try Data(contentsOf:raw),bytes)
        let foreign=try file()
        do { let q=try DatabaseQueue(path:foreign.path)
            try q.write { try $0.execute(sql:"CREATE TABLE personal(id TEXT); INSERT INTO personal VALUES ('untouched');") }
        }
        let prior=try Data(contentsOf:foreign)
        XCTAssertThrowsError(try StudioDatabase(fileURL:foreign)) { XCTAssertEqual($0 as? StoreError,.unsupportedSchema) }
        XCTAssertEqual(try Data(contentsOf:foreign),prior)
        let future=try file(); try frozenV1(future)
        do {let q=try DatabaseQueue(path:future.path);try q.write {try $0.execute(sql:"PRAGMA user_version=88")}}
        let priorFuture=try Data(contentsOf:future)
        XCTAssertThrowsError(try StudioDatabase(fileURL:future)) {XCTAssertEqual($0 as? StoreError,.unsupportedSchema)}
        XCTAssertEqual(try Data(contentsOf:future),priorFuture)
        let invalidV1=try file(); try frozenV1(invalidV1)
        do { let q=try DatabaseQueue(path:invalidV1.path); try q.write { db in
            try db.execute(sql:"DELETE FROM captures; DELETE FROM profiles; DROP TABLE profiles")
        } }
        let damagedV1=try Data(contentsOf:invalidV1)
        XCTAssertThrowsError(try StudioDatabase(fileURL:invalidV1)) {XCTAssertEqual($0 as? StoreError,.damaged)}
        XCTAssertEqual(try Data(contentsOf:invalidV1),damagedV1)
        let invalidV2=try file()
        do { let s=try StudioDatabase(fileURL:invalidV2);try s.queue.write { db in
            try db.execute(sql:"DROP TRIGGER captures_enqueue_audio; DROP TABLE audioAssets")
        } }
        let damagedV2=try Data(contentsOf:invalidV2)
        XCTAssertThrowsError(try StudioDatabase(readOnlyFileURL:invalidV2)) {XCTAssertEqual($0 as? StoreError,.damaged)}
        XCTAssertThrowsError(try StudioDatabase(fileURL:invalidV2)) {XCTAssertEqual($0 as? StoreError,.damaged)}
        XCTAssertEqual(try Data(contentsOf:invalidV2),damagedV2)
        let zero=try file();try Data().write(to:zero)
        XCTAssertThrowsError(try StudioDatabase(fileURL:zero));XCTAssertEqual(try Data(contentsOf:zero).count,0)
    }
    func testAllCatalogRepositoriesAndOwnership() throws {
        let db=try StudioDatabase(fileURL:file())
        let catalog:any CourseRepository=db, knowledge:any KnowledgeRepository=db, assets:any ResourceRepository=db
        let course=Course(id:"course",title:"Test",summary:"fixture",level:"A0",locale:"en-US",version:1,createdAt:1,updatedAt:1)
        try catalog.insert(course); XCTAssertEqual(try catalog.course(id:"course"),course)
        try catalog.insert(Scene(id:"scene",courseID:"course",title:"fixture",createdAt:1,updatedAt:1))
        try catalog.insert(CourseUnit(id:"u",courseID:"course",title:"fixture",position:0,createdAt:1,updatedAt:1))
        func les(_ id:String,_ pos:Int64,_ unit:String="u",_ scene:String="scene")->Lesson {
            Lesson(id:id,unitID:unit,sceneID:scene,title:"x",goal:"fixture",estimatedMinutes:1,position:pos,createdAt:1,updatedAt:1)
        }
        try catalog.insert(les("b",2)); try catalog.insert(les("a",1))
        XCTAssertEqual(try catalog.lessons(inUnit:"u").map(\.id),["a","b"])
        try catalog.insert(Course(id:"other",title:"Other",summary:"",level:"x",locale:"en",version:1,createdAt:1,updatedAt:1))
        try catalog.insert(Scene(id:"other-scene",courseID:"other",title:"x",createdAt:1,updatedAt:1))
        XCTAssertThrowsError(try catalog.insert(les("bad",3,"u","other-scene")))
        for sql in ["UPDATE lessons SET sceneID='other-scene' WHERE id='a'", "UPDATE scenes SET courseID='other' WHERE id='scene'", "UPDATE courseUnits SET courseID='other' WHERE id='u'"] {
            XCTAssertThrowsError(try db.queue.write {try $0.execute(sql:sql)})
        }
        XCTAssertThrowsError(try catalog.insert(les("dup",2))) {XCTAssertEqual($0 as? StoreError,.conflict)}
        let block=ContentBlock(id:"b1",lessonID:"a",kind:"text",payload:"fixture",position:0,createdAt:1,updatedAt:1)
        let exercise=Exercise(id:"q",lessonID:"a",kind:"probe",prompt:"x",answerSpec:"test",feedback:"x",createdAt:1,updatedAt:1)
        try catalog.insert(block); try catalog.insert(exercise)
        XCTAssertEqual(try catalog.contentBlock(id:"b1"),block); XCTAssertEqual(try catalog.exercise(id:"q"),exercise)
        func resource(_ path:String)->ResourceAsset {
            ResourceAsset(id:"r",lessonID:"a",relativePath:path,mediaType:"fixture",checksum:String(repeating:"a",count:64),source:"synthetic",license:"original",createdAt:1,updatedAt:1)
        }
        for path in ["../private","/absolute","F:/stuff","foo//bar","a/./b","a\\b"] {XCTAssertThrowsError(try assets.insert(resource(path)))}
        let r=resource("Courses/marker.png");try assets.insert(r);XCTAssertEqual(try assets.resourceAsset(id:"r"),r)
        try knowledge.insert(word());try knowledge.insert(KnowledgeItem(id:"phrase",kind:.phrase,content:"a cup",meaning:"sample",difficulty:1,createdAt:1,updatedAt:1))
        let pron=PronunciationEntry(id:"pron",knowledgeID:"w",ipa:"k蕦p",accent:"en-US",syllables:"cup",stress:"1",resourceID:nil,createdAt:1,updatedAt:1)
        let rel=KnowledgeRelation(id:"rel",sourceID:"w",targetID:"phrase",kind:"component",createdAt:1,updatedAt:1)
        let example=ExampleUsage(id:"ex",knowledgeID:"w",text:"a cup",context:"fixture",source:"synthetic",createdAt:1,updatedAt:1)
        try knowledge.insert(pron);try knowledge.insert(rel);try knowledge.insert(example)
        XCTAssertEqual(try knowledge.pronunciationEntry(id:"pron"),pron);XCTAssertEqual(try knowledge.knowledgeRelation(id:"rel"),rel)
        XCTAssertEqual(try knowledge.exampleUsage(id:"ex"),example);XCTAssertEqual(try knowledge.items(of:.word),[word()])
    }
    func testImmutableCaptureAndTransactionalRemoval() throws {
        let s=try StudioDatabase(fileURL:file());try s.insert(profile())
        let cap=CaptureRecord(id:"c",profileID:"p",inputMode:.text,rawText:"鍘熸枃 Test",createdAt:1,updatedAt:1)
        try s.insert(cap)
        try s.insert(CorpusRevision(id:"r2",captureID:"c",kind:.correction,text:"Edited",source:"manual",ordinal:2,createdAt:3,updatedAt:3))
        try s.insert(CorpusRevision(id:"r1",captureID:"c",kind:.transcript,text:"Transcribed",source:"local",ordinal:1,createdAt:2,updatedAt:2))
        let phrase=PhraseExtraction(id:"p1",captureID:"c",phrase:"test",meaning:"fixture",example:"x",createdAt:2,updatedAt:2)
        let job=ProcessingJob(id:"j",captureID:"c",kind:"reserved",state:.pending,providerID:nil,retryCount:0,createdAt:1,updatedAt:1)
        try s.insert(phrase);try s.insert(job)
        XCTAssertEqual(try s.phraseExtraction(id:"p1"),phrase);XCTAssertEqual(try s.processingJob(id:"j"),job)
        XCTAssertEqual(try s.revisions(forCapture:"c").map(\.id),["r1","r2"]); XCTAssertEqual(try s.captureRecord(id:"c"),cap)
        XCTAssertThrowsError(try s.queue.write {try $0.execute(sql:"UPDATE captures SET rawText='overwritten' WHERE id='c'")})
        XCTAssertThrowsError(try s.queue.write {try $0.execute(sql:"UPDATE revisions SET text='overwritten' WHERE id='r1'")})
        try s.deleteCapture(id:"c")
        XCTAssertEqual(try s.revisions(forCapture:"c"),[]);XCTAssertNil(try s.phraseExtraction(id:"p1"));XCTAssertNil(try s.processingJob(id:"j"))
        XCTAssertThrowsError(try s.deleteCapture(id:"c")){XCTAssertEqual($0 as? StoreError,.notFound)}
    }
    func testDimensionsAndProfileEvidenceStayIndependent() throws {
        let s=try StudioDatabase(fileURL:file()); try s.insert(profile());try s.insert(profile("p2"));try s.insert(word())
        try s.record(event("ev1"),assessment:observation("a1","ev1",.listeningComprehension,4))
        try s.record(event("ev2"),assessment:observation("a2","ev2",.speaking,1))
        try s.record(event("ev3","p2"),assessment:observation("a3","ev3",.listeningComprehension,2,owner:"p2"))
        XCTAssertEqual(try s.assessmentHistory(profileID:"p",knowledgeID:"w",dimension:.listeningComprehension).map(\.level),[4])
        XCTAssertEqual(try s.assessmentHistory(profileID:"p",knowledgeID:"w",dimension:.speaking).map(\.level),[1])
        XCTAssertEqual(try s.assessmentHistory(profileID:"p2",knowledgeID:"w",dimension:.listeningComprehension).map(\.level),[2])
        XCTAssertEqual(try s.assessmentHistory(profileID:"p",knowledgeID:"w",dimension:.spelling),[])
        XCTAssertEqual(try s.masteryRecord(profileID:"p",knowledgeID:"w",dimension:.listeningComprehension)?.lastAssessment?.id,"a1")
        XCTAssertNil(try s.masteryRecord(profileID:"no",knowledgeID:"w",dimension:.speaking))
        let unknown = try XCTUnwrap(s.masteryRecord(profileID:"p",knowledgeID:"w",dimension:.spelling))
        XCTAssertNil(unknown.lastAssessment); XCTAssertNil(unknown.lastReviewedAt); XCTAssertNil(unknown.nextDueAt)
        XCTAssertThrowsError(try s.insert(observation("crossed","ev1",.spelling,1,owner:"p2")))
    }
    func testEventAndAssessmentRollBackTogether() throws {
        let s=try StudioDatabase(fileURL:file());try s.insert(profile());try s.insert(word())
        XCTAssertThrowsError(try s.record(event("never"),assessment:observation("bad","never",.spelling,8))) { XCTAssertEqual($0 as? StoreError,.invalidInput) }
        XCTAssertNil(try s.learningEvent(id:"never"));XCTAssertNil(try s.skillAssessment(id:"bad"))
        XCTAssertThrowsError(try s.record(event("a"),assessment:observation("bad","b",.spelling,2)))
        XCTAssertNil(try s.learningEvent(id:"a"))
    }
    func testDueQueueAndSettingsUseStableIDs() throws {
        let s=try StudioDatabase(fileURL:file());let settings:any SettingsRepository=s;let reviews:any ReviewRepository=s
        try settings.insert(profile());try settings.insert(profile("p2"));try s.insert(word())
        let updated=LearningProfile(id:"p",displayName:"Changed",goal:"speak",locale:"en-GB",createdAt:1,updatedAt:2)
        try settings.updateProfile(updated); XCTAssertEqual(try settings.learningProfile(id:"p"),updated)
        XCTAssertThrowsError(try settings.updateProfile(profile())) {XCTAssertEqual($0 as? StoreError,.conflict)}
        for (id,p,due) in [("a","p",Int64(10)),("b","p",20),("x","p2",5)] {
            try reviews.insert(ReviewItem(id:id,profileID:p,knowledgeID:"w",dimension:.spelling,state:.due,dueAt:due,intervalDays:1,createdAt:1,updatedAt:1))
        }
        XCTAssertEqual(try reviews.dueReviews(profileID:"p",through:10).map(\.id),["a"])
        try reviews.rescheduleReview(id:"a",state:.reviewed,dueAt:30,intervalDays:2,updatedAt:2)
        XCTAssertEqual(try reviews.dueReviews(profileID:"p",through:99).map(\.id),["b"])
        XCTAssertEqual(try reviews.reviewItem(id:"a")?.intervalDays,2)
        let first = ReviewAttempt(id:"r1",reviewID:"a",occurredAt:3,outcome:.prompted)
        let second = ReviewAttempt(id:"r2",reviewID:"a",occurredAt:4,outcome:.recalled)
        try reviews.completeReview(first,nextDueAt:35,intervalDays:2)
        try reviews.completeReview(second,nextDueAt:50,intervalDays:4)
        XCTAssertThrowsError(try reviews.completeReview(ReviewAttempt(id:"bad",reviewID:"a",occurredAt:5,outcome:.notRecalled),nextDueAt:51,intervalDays:-1))
        XCTAssertThrowsError(try reviews.completeReview(first,nextDueAt:35,intervalDays:2))
        XCTAssertEqual(try reviews.reviewHistory(id:"a"), [first,second])
        XCTAssertEqual(try reviews.reviewHistory(id:"x"), [])
        XCTAssertEqual(try reviews.reviewItem(id:"a")?.dueAt,50)
        let projection = try s.masteryRecord(profileID:"p",knowledgeID:"w",dimension:.spelling)
        XCTAssertEqual(projection?.lastReviewedAt,4); XCTAssertEqual(projection?.nextDueAt,20)
        XCTAssertThrowsError(try reviews.rescheduleReview(id:"missing",state:.suspended,dueAt:0,intervalDays:0,updatedAt:3)) {XCTAssertEqual($0 as? StoreError,.notFound)}
    }
    func testSyntheticFixturePersistsAndDoesNotMixWithUserData() throws {
        let u=try file();do {let s=try StudioDatabase(fileURL:u);try s.writeValidationFixture();try s.writeValidationFixture()}
        let reopened=try StudioDatabase(readOnlyFileURL:u);let snap=try reopened.validationSnapshot()
        XCTAssertEqual(snap.profiles,1);XCTAssertEqual(snap.courses,1);XCTAssertEqual(snap.knowledge,3)
        XCTAssertEqual(snap.captures,1);XCTAssertEqual(snap.events,6);XCTAssertEqual(snap.assessments,6);XCTAssertEqual(snap.reviews,1)
        XCTAssertEqual(snap.dimensions,Set(["visualComprehension","readingComprehension","listeningComprehension","speaking","spelling","sceneUse"]))
        let real=try StudioDatabase(fileURL:file());try real.insert(profile("untouched"))
        XCTAssertThrowsError(try real.writeValidationFixture());XCTAssertNil(try real.learningProfile(id:"fixture-profile"))
        XCTAssertEqual(try real.learningProfile(id:"untouched"),profile("untouched"))
    }
    func testPrivateAudioCaptureClaimIsIdempotent() throws {
        let s=try StudioDatabase(fileURL:file());let seed=UUID()
        let id=try s.ensureRecordingCapture(id:seed,originalCreatedAt:17)
        XCTAssertEqual(try s.ensureRecordingCapture(id:seed,originalCreatedAt:17),id)
        let cap=try XCTUnwrap(s.captureRecord(id:id));XCTAssertEqual(cap.inputMode,.audio);XCTAssertNil(cap.rawText);XCTAssertEqual(cap.profileID,"local-owner")
        XCTAssertThrowsError(try s.ensureRecordingCapture(id:seed,originalCreatedAt:18)) {XCTAssertEqual($0 as? StoreError,.conflict)}
        XCTAssertEqual(try s.validationSnapshot().captures,1)
    }
    @MainActor
    func testIndependentHandlesSerializeWrites() async throws {
        let u=try file(), first=try StudioDatabase(fileURL:u)
        let second=try StudioDatabase(fileURL:u)
        try await withThrowingTaskGroup(of:Void.self) { g in
            for i in 0..<20 {
                let target=i.isMultiple(of:2) ? first:second
                g.addTask {try target.insert(LearningProfile(id:"test-\(i)",displayName:"test",goal:"",locale:"en",createdAt:1,updatedAt:1))}
            }
            try await g.waitForAll()
        }
        XCTAssertEqual(try first.validationSnapshot().profiles,20)
    }
}
