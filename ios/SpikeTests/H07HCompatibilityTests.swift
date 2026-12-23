import Foundation
import XCTest
@testable import EnglishStudioSpike

final class H07HCompatibilityTests:XCTestCase {
    // Independent v2 wire fixture; no v3 Codable initializer participates in producing it.
    private func fixture(parentVersion:Int=2) throws -> (Data, UUID, UUID, UUID) {
        let sid=UUID(), aid=UUID(), token=UUID(), parent=UUID()
        let base:[String:Any]=["id":aid.uuidString,"receiptCount":0,"errors":0,"slowHeard":false,
            "normalHeard":false,"voluntaryReplay":false,"correctionReplay":false,"demoFinished":false,
            "permits":["english"],"help":["english"],"corrected":false]
        let core:[String:Any]=["schema":1,"courseVersion":parentVersion,"session":parent.uuidString,"group":"core",
            "index":0,"positions":[:],"results":[],"attempt":base]
        var a=base
        a["receiptCount"]=1; a["normalHeard"]=true
        a["active"]=["token":token.uuidString,"taskID":"W-cup","attempt":aid.uuidString,"clipID":"sam-word-cup",
                     "entry":"prompt","trigger":"user","requestedRate":1.0,"source":"bundled","actualRate":1.0] as [String:Any]
        let words:[String:Any]=["schema":1,"courseVersion":2,"session":sid.uuidString,"group":"words","index":0,
            "order":["W-cup","W-book","W-chair","W-window","W-picture","W-desk"],
            "positions":["book":"on-chair","cup":"on-desk"],"attempt":a,"results":[],
            "bookmarks":["core":try JSONSerialization.data(withJSONObject:core).base64EncodedString()]]
        return (try JSONSerialization.data(withJSONObject:words),sid,aid,token)
    }

    func testV2WordAndParkedDeckKeepIdentityWithoutCompletingStaleSamToken() throws {
        let (bytes,sid,aid,token)=try fixture()
        let old=try JSONDecoder().decode(P42FormalState.self,from:bytes), c=try P42FormalCourse.load()
        var new=try old.upgraded(to:c)
        XCTAssertEqual(new.courseVersion,3); XCTAssertEqual(new.session,sid); XCTAssertEqual(new.attempt.id,aid)
        XCTAssertEqual(new.positions,old.positions); XCTAssertEqual(new.order,old.order); XCTAssertEqual(new.results,old.results)
        XCTAssertEqual(new.attempt.help,["english"]); XCTAssertEqual(new.attempt.v2WordReceiptCount,1)
        XCTAssertEqual(new.attempt.active?.clipID,"sam-word-cup"); XCTAssertEqual(new.attempt.active?.originCourseVersion,2)
        XCTAssertFalse(new.finishAudio(session:sid,attempt:aid,taskID:"W-cup",token:token,course:c))
        XCTAssertEqual(new.attempt.receiptCount,1)
        var leaving=new
        let stopped=try XCTUnwrap(leaving.consumeInterruptedPlayback(reason:"historyRemove"))
        XCTAssertEqual(stopped.kind,"audioInterrupted"); XCTAssertEqual(stopped.attemptID,aid)
        let details=try XCTUnwrap(JSONSerialization.jsonObject(with:Data(stopped.detail.utf8)) as? [String:Any])
        XCTAssertEqual(details["clip"] as? String,"sam-word-cup"); XCTAssertEqual(details["originCourseVersion"] as? Int,2)
        XCTAssertNil(leaving.consumeInterruptedPlayback(reason:"historyRemove"))
        XCTAssertEqual(leaving.attempt.receiptCount,1)
        let fresh=UUID()
        new.attempt.active = .init(token:fresh,taskID:"W-cup",attempt:aid,clipID:"word-cup",entry:"prompt",
                                   trigger:"user",requestedRate:1,source:"bundled",actualRate:1)
        XCTAssertFalse(new.finishAudio(session:sid,attempt:aid,taskID:"W-cup",token:token,course:c))
        XCTAssertTrue(new.finishAudio(session:sid,attempt:aid,taskID:"W-cup",token:fresh,course:c))
        XCTAssertEqual(new.attempt.v2WordReceiptCount,1); XCTAssertEqual(new.attempt.receiptCount,2)
        let reread=try JSONDecoder().decode(P42FormalState.self,from:JSONEncoder().encode(new))
        XCTAssertTrue(reread.valid(for:c))
        XCTAssertTrue(new.switchMode("core",course:c))
        XCTAssertEqual(new.courseVersion,3); XCTAssertEqual(new.node(c)?.id,"S04a"); XCTAssertEqual(new.attempt.help,["english"])
    }

    func testMalformedParkedV2CheckpointIsNotReplacedOnUpgrade() throws {
        let (bytes,_,_,_)=try fixture(parentVersion:99)
        let saved=try JSONDecoder().decode(P42FormalState.self,from:bytes)
        XCTAssertThrowsError(try saved.upgraded(to:P42FormalCourse.load()))
        XCTAssertEqual(saved.courseVersion,2)
    }

    func testSixCurrentKristinWordsAndVersionBoundHistoricalAssets() throws {
        let current=try P42FormalCourse.load(), previous=try P42FormalCourse.archivedV2()
        XCTAssertEqual(current.version,3); XCTAssertEqual(previous.version,2)
        for task in current.wordTasks {
            let old=try XCTUnwrap(previous.wordTasks.first{$0.id==task.id})
            let clip=try XCTUnwrap(current.clip(task.audioID))
            let historical=try XCTUnwrap(current.historicalBundledClip(id:old.audioID,actualSource:"bundled",courseVersion:2))
            XCTAssertEqual(task.audioID,"word-"+task.target); XCTAssertEqual(clip.voice,"Kristin")
            XCTAssertEqual(historical.id,"sam-word-"+task.target); XCTAssertEqual(historical.voice,"Sam")
            XCTAssertNotNil(current.bytes(for:historical)); XCTAssertNotEqual(historical.sha256,clip.sha256)
            XCTAssertEqual(current.clip(task.correctFeedbackAudioID)?.voice,"Sam")
            XCTAssertNil(try current.historicalBundledClip(id:old.audioID,actualSource:"installedVoice",courseVersion:2))
            XCTAssertNil(try current.historicalBundledClip(id:old.audioID,actualSource:"bundled",courseVersion:1))
        }
        XCTAssertNotNil(try current.historicalBundledClip(id:"find-book",actualSource:"bundled",courseVersion:1))
        XCTAssertNil(try current.historicalBundledClip(id:"find-book",actualSource:"bundled",courseVersion:4))
    }
}
