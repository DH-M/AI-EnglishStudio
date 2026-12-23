import Foundation
import StudioDomain
@testable import StudioData
import XCTest

final class ListeningPracticeQueueTests: XCTestCase {
    private func fresh() throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at:dir,withIntermediateDirectories:false)
        addTeardownBlock { try FileManager.default.removeItem(at:dir) }
        return dir.appendingPathComponent("studio.sqlite")
    }

    private func facts(_ task:String, _ events:[(String,String)], day:Int=0) -> [ListeningFact] {
        let attempt = UUID()
        let date = Date(timeIntervalSince1970:1_750_000_000 + Double(day)*86400)
        return events.map { ListeningFact(attemptID:attempt,taskID:task,kind:$0.0,detail:$0.1,
                                        occurredAt:date,timeZone:TimeZone(secondsFromGMT:0)!) }
    }

    func testRankUsesPersonalCompletionAndActualPresentedHelpOnly() throws {
        let db=try StudioDatabase(fileURL:fresh()), s=UUID()
        let before=Date(timeIntervalSince1970:1_750_000_000)
        var entries = facts("retired",[("reviewMarked","")])
        entries += facts("chair",[("reviewMarked","")])
        entries += facts("S05",[("demoCompleted",""),("wrongConfirmed","cup"),("completed","afterDemo")])
        entries += facts("S04a",[("wrongConfirmed","cup"),("helpPresented","english"),("completed","assisted")])
        entries += facts("word",[("helpPresented","chinese"),("practiceCompleted","assisted")])
        entries += facts("one",[("userReplay",""),("practiceCompleted","afterReplay")])
        entries += facts("two",[("userReplay",""),("userReplay",""),("practiceCompleted","afterReplay")])
        entries += facts("S04b",[("mistapCorrected","cup"),("helpRequested","english"),("completed","corrected")])
        entries += facts("skipped",[("demoCompleted",""),("helpPresented","demo"),("skipped","skipped")])
        entries += facts("viewOnly",[("helpPresented","card"),("audioStarted","")])
        entries += facts("early",[("helpPresented","english"),("beforePromptFinished",""),("practiceCompleted","earlyAction")])
        entries += facts("S04c",[("completed","independentFirst"),("helpPresented","english")])
        entries += facts("distinct",[("userReplay",""),("practiceCompleted","afterReplay")])
        entries += facts("distinct",[("userReplay",""),("practiceCompleted","afterReplay")])
        let all=Set(entries.map(\.taskID)).subtracting(["retired"])
        _ = try db.listeningSave(expected:0,sessionID:s,courseVersion:2,payload:Data([1]),facts:entries)
        let queue=try db.listeningReviewQueue(validTaskIDs:all)
        XCTAssertEqual(queue.map(\.taskID),["chair","S05","S04a","word","two"])
        XCTAssertEqual(queue.map(\.reason),["marked","afterDemo","correctedError","assisted","repeatedReplay"])
        let practiced=try db.listeningPracticedTaskIDs(validTaskIDs:all)
        XCTAssertEqual(practiced,Set(["S05","S04a","word","one","two","S04b","S04c","distinct"]))
        XCTAssertEqual(try db.listeningGrowth(sessionID:s,day:ListeningFact.day(at:before,timeZone:TimeZone(secondsFromGMT:0)!)).totalXP,20)
        XCTAssertThrowsError(try db.listeningSave(expected:1,sessionID:s,courseVersion:2,payload:Data([2]),
                                                 facts:facts("S04a",[("practiceCompleted","skipped")])))
        XCTAssertEqual(try db.listeningLoad()?.revision,1)
    }

    func testRemovalAcrossDaysProfilesAndCourseVersionsNeverReplaysOldSuggestion() throws {
        let file=try fresh(), db=try StudioDatabase(fileURL:file), s=UUID()
        let other="other", task="S04a", valid:Set<String>=[task]
        try db.insert(LearningProfile(id:other,displayName:"Fixture",goal:"",locale:"en",createdAt:1,updatedAt:1))
        let old=facts(task,[("helpPresented","english"),("completed","assisted")])
        _ = try db.listeningSave(expected:0,sessionID:s,courseVersion:1,payload:Data([1]),facts:old)
        let iso=facts(task,[("reviewMarked","")])
        _ = try db.listeningSave(profileID:other,expected:0,sessionID:s,courseVersion:2,payload:Data([1]),facts:iso)
        XCTAssertEqual(try db.listeningReviewQueue(validTaskIDs:valid).first?.reason,"assisted")
        let removed=facts(task,[("reviewRemoved","")],day:1)
        _ = try db.listeningSave(expected:1,sessionID:s,courseVersion:2,payload:Data([2]),facts:removed)
        // Exact transaction retry (including a new clock day in the test harness) is idempotent.
        XCTAssertEqual(try db.listeningSave(expected:1,sessionID:s,courseVersion:2,payload:Data([2]),facts:removed),2)
        let reopened=try StudioDatabase(readOnlyFileURL:file)
        XCTAssertTrue(try reopened.listeningReviewQueue(validTaskIDs:valid).isEmpty)
        XCTAssertEqual(try reopened.listeningPracticedTaskIDs(validTaskIDs:valid),valid)
        XCTAssertEqual(try reopened.listeningReviewQueue(profileID:other,validTaskIDs:valid).first?.reason,"marked")
        // Unrelated navigation, preview and a clean retest do not resurrect removed evidence.
        _ = try db.listeningSave(expected:2,sessionID:UUID(),courseVersion:2,payload:Data([3]),
                                 facts:facts(task,[("practiceCompleted","independentFirst")],day:5))
        XCTAssertTrue(try db.listeningReviewQueue(validTaskIDs:valid).isEmpty)
        let newer=facts(task,[("helpPresented","chinese"),("practiceCompleted","assisted")],day:6)
        _ = try db.listeningSave(expected:3,sessionID:UUID(),courseVersion:2,payload:Data([4]),facts:newer)
        XCTAssertEqual(try db.listeningReviewQueue(validTaskIDs:valid).first?.reason,"assisted")
        XCTAssertTrue(try db.listeningReviewQueue(validTaskIDs:["different-current-task"]).isEmpty)
        XCTAssertEqual(try db.listeningGrowth(sessionID:s,day:old[0].localDay).totalXP,5)
    }

    func testInterruptedAttemptKeepsV1HelpWhenFinishedUnderV2() throws {
        let url=try fresh(), db=try StudioDatabase(fileURL:url), session=UUID(), attempt=UUID()
        let help=ListeningFact(attemptID:attempt,taskID:"S04c",kind:"helpPresented",detail:"english")
        _ = try db.listeningSave(expected:0,sessionID:session,courseVersion:1,payload:Data([1]),facts:[help])
        let result=ListeningFact(attemptID:attempt,taskID:"S04c",kind:"completed",detail:"assisted")
        _ = try db.listeningSave(expected:1,sessionID:session,courseVersion:2,payload:Data([2]),facts:[result])
        let reopened=try StudioDatabase(readOnlyFileURL:url)
        XCTAssertEqual(try reopened.listeningReviewQueue(validTaskIDs:["S04c"]),
                       [ListeningReviewItem(taskID:"S04c",reason:"assisted")])
        XCTAssertEqual(try reopened.listeningLoad()?.courseVersion,2)
        XCTAssertEqual(try reopened.listeningGrowth(sessionID:session,day:result.localDay).totalXP,5)
    }

    func testFreeExplorationWritesOnlyIdempotentP2ObservationAndLeavesResumeUntouched() throws {
        let db=try StudioDatabase(fileURL:fresh()), id=UUID(), s=UUID()
        let date=Date(timeIntervalSince1970:1_750_000_000)
        for _ in 0..<2 { try db.recordRoomExploration(objectID:"book",courseVersion:2,at:date,eventID:id) }
        let found=try XCTUnwrap(db.learningEvent(id:"p42-explore:" + id.uuidString.lowercased()))
        XCTAssertEqual(found.result,"my-room/v2/book"); XCTAssertEqual(found.kind,"roomObjectExplored")
        XCTAssertNil(found.knowledgeID); XCTAssertNil(found.lessonID)
        XCTAssertNil(try db.listeningLoad())
        XCTAssertEqual(try db.listeningGrowth(sessionID:s,day:"2025-06-15"),.empty)
        XCTAssertEqual(try db.validationSnapshot().events,1); XCTAssertEqual(try db.validationSnapshot().assessments,0)
        XCTAssertThrowsError(try db.recordRoomExploration(objectID:"chair",courseVersion:2,at:date,eventID:id))
        XCTAssertThrowsError(try db.recordRoomExploration(objectID:"free text!",courseVersion:2,at:date,eventID:UUID()))
        _ = try db.listeningSave(expected:0,sessionID:s,courseVersion:2,payload:Data([17]),facts:[])
        let prior=try db.listeningLoad()
        try db.recordRoomExploration(objectID:"chair",courseVersion:2,at:date,eventID:UUID())
        XCTAssertEqual(try db.listeningLoad(),prior)
        XCTAssertTrue(try db.listeningPracticedTaskIDs(validTaskIDs:["book","S04a"]).isEmpty)
        XCTAssertTrue(try db.listeningReviewQueue(validTaskIDs:["book","S04a"]).isEmpty)
    }

    func testOnlyEffectivePracticeOnThreeDistinctDaysUnlocksWithoutExtraXP() throws {
        let db=try StudioDatabase(fileURL:fresh()), old=UUID(), one=UUID(), two=UUID(), three=UUID()
        // Preserve the historical v1 projection, even with prior extension-only days.
        var historical=facts("extra",[("extensionCompleted","assisted")],day:0)
        historical += facts("extra",[("extensionCompleted","assisted")],day:1)
        _ = try db.listeningSave(expected:0,sessionID:old,courseVersion:1,payload:Data([1]),facts:historical)
        var first=facts("W-cup",[("practiceCompleted","afterReplay")],day:2)
        first += facts("S05",[("practiceCompleted","assisted")],day:2)
        _ = try db.listeningSave(expected:1,sessionID:one,courseVersion:2,payload:Data([2]),facts:first)
        var second=facts("extra",[("extensionCompleted","afterRetry")],day:5)
        second += facts("S05",[("reviewMarked",""),("demoCompleted",""),("skipped","skipped")],day:6)
        second += facts("S04a",[("beforePromptFinished",""),("practiceCompleted","earlyAction")],day:7)
        _ = try db.listeningSave(expected:2,sessionID:two,courseVersion:2,payload:Data([3]),facts:second)
        XCTAssertTrue(try db.listeningGrowth(sessionID:two,day:second[0].localDay).badges.isEmpty)
        let final=facts("S04c",[("practiceCompleted","independentFirst")],day:10)
        _ = try db.listeningSave(expected:3,sessionID:three,courseVersion:2,payload:Data([4]),facts:final)
        let g=try db.listeningGrowth(sessionID:three,day:final[0].localDay)
        XCTAssertEqual(g.totalXP,0); XCTAssertEqual(g.todayXP,0); XCTAssertEqual(g.dayNodeCount,0)
        XCTAssertEqual(g.badges,Set(["threeDays"])); XCTAssertEqual(g.newBadges,Set(["threeDays"]))
    }
}
