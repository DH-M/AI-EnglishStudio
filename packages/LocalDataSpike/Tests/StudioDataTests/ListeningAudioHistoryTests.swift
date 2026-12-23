import Foundation
import XCTest
import StudioDomain
@testable import StudioData

final class ListeningAudioHistoryTests:XCTestCase {
    func testV2SamFactSurvivesV3FailureRetryAndRetainsOriginalSource() throws {
        let dir=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at:dir,withIntermediateDirectories:false)
        defer { try? FileManager.default.removeItem(at:dir) }
        let url=dir.appendingPathComponent("fixture.sqlite"), db=try StudioDatabase(fileURL:url)
        let session=UUID(), attempt=UUID(), day=Date(timeIntervalSince1970:1_700_000_000)
        func f(_ kind:String,_ details:String,_ task:String="W-cup") -> ListeningFact {
            ListeningFact(attemptID:attempt,taskID:task,kind:kind,detail:details,occurredAt:day,timeZone:TimeZone(secondsFromGMT:0)!)
        }
        let old=f("audioFinished",#"{"clip":"sam-word-cup","source":"bundled","actualRate":0.8}"#)
        let unknown=f("audioFinished","{}"), request=f("audioRequested","{}"), bonus=f("completed","assisted","S04a")
        let v2=Data("fixture v2 preserved".utf8),v3=Data("fixture v3 resumed".utf8)
        XCTAssertEqual(try db.listeningSave(expected:0,sessionID:session,courseVersion:2,payload:v2,facts:[old,unknown,request,bonus]),1)
        let prior=try XCTUnwrap(db.listeningAudioReceipt(eventID:old.id))
        XCTAssertEqual(prior.courseVersion,2); XCTAssertEqual(prior.clipID,"sam-word-cup")
        XCTAssertEqual(prior.source,"bundled"); XCTAssertEqual(prior.actualRate,0.8)
        XCTAssertEqual(prior.sessionID,session); XCTAssertEqual(prior.attemptID,attempt)
        XCTAssertNil(try db.listeningAudioReceipt(profileID:"another",eventID:old.id))
        XCTAssertNil(try db.listeningAudioReceipt(eventID:request.id))
        XCTAssertNil(try XCTUnwrap(db.listeningAudioReceipt(eventID:unknown.id)).source)
        let newer=f("audioFinished",#"{"clip":"word-cup","source":"installedVoice","actualRate":1.0}"#)
        // Late collision rolls back the new event and its proposed checkpoint as a unit.
        XCTAssertThrowsError(try db.listeningSave(expected:1,sessionID:session,courseVersion:3,payload:v3,facts:[newer,old]))
        XCTAssertNil(try db.listeningAudioReceipt(eventID:newer.id))
        XCTAssertEqual(try db.listeningLoad()?.payload,v2)
        let repeatedCore=f("completed","assisted","S04a")
        for _ in 0..<2 {
            XCTAssertEqual(try db.listeningSave(expected:1,sessionID:session,courseVersion:3,payload:v3,facts:[newer,repeatedCore]),2)
        }
        let ro=try StudioDatabase(readOnlyFileURL:url)
        XCTAssertEqual(try ro.listeningAudioReceipt(eventID:old.id),prior)
        let latest=try XCTUnwrap(ro.listeningAudioReceipt(eventID:newer.id))
        XCTAssertEqual(latest.courseVersion,3); XCTAssertEqual(latest.source,"installedVoice")
        XCTAssertEqual(latest.clipID,"word-cup"); XCTAssertEqual(try ro.listeningLoad()?.payload,v3)
        XCTAssertEqual(try ro.listeningGrowth(sessionID:session,day:old.localDay).totalXP,5)
    }
}
