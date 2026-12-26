import XCTest
import CourseAssistantKit
@testable import EnglishStudioSpike

final class StudioCourseAssistantHostTests:XCTestCase {
    @MainActor func testOpeningStopsTheRealOwnerButOnlyPresentedHelpCanBeCounted() throws {
        let host=StudioCourseHost()
        var live:StudioCoursePoint? = .init(scene:"my-room",mode:.listening,phase:.unanswered,session:UUID(),attempt:UUID())
        let p=try XCTUnwrap(live)
        var stops=0,shows=0
        let token=try XCTUnwrap(host.begin(at:p,actual:{live},available:{.ready},requiresResume:true,
            pause:{stops+=1},shownHint:{shows+=1;return true}))
        XCTAssertEqual(stops,1);XCTAssertEqual(shows,0);XCTAssertTrue(host.awaitingUser)
        guard case .prepared(let lease)=host.prepareAssistant(source:.floating,token:token) else{return XCTFail("missing lease")}
        XCTAssertFalse(host.resume(token))
        let e=UUID()
        XCTAssertEqual(host.requestCourseHelp(.showHint,receipt:lease,eventID:e),.denied)
        XCTAssertEqual(host.authorizeCourseHelp(.showHint,receipt:lease,eventID:e),.authorized)
        XCTAssertEqual(shows,0)
        XCTAssertEqual(host.requestCourseHelp(.helpMeSay,receipt:lease,eventID:e),.denied)
        XCTAssertEqual(host.requestCourseHelp(.showHint,receipt:lease,eventID:e),.shown)
        XCTAssertEqual(host.requestCourseHelp(.showHint,receipt:lease,eventID:e),.shown)
        XCTAssertEqual(shows,1)
        XCTAssertEqual(host.dismissAssistant(lease),.awaitUser); XCTAssertTrue(host.awaitingUser)
        XCTAssertTrue(host.resume(token));XCTAssertFalse(host.resume(token))
        live?.attempt=UUID()
        XCTAssertNil(host.currentToken);XCTAssertFalse(host.ownsAssistantPause(lease))
        XCTAssertEqual(host.requestCourseHelp(.showHint,receipt:lease,eventID:e),.stale)
        XCTAssertEqual(shows,1);XCTAssertEqual(stops,1)
    }
    @MainActor func testRecordingRefusesToInterruptAndUnconfiguredPracticeNeedsAnExplicitContinue() throws {
        let host=StudioCourseHost(),lock=StudioCaptureUse(),owner=UUID(),another=UUID()
        let p=StudioCoursePoint(scene:"my-room",mode:.listening,phase:.unanswered,attempt:UUID())
        var stops=0
        let available:()->AssistantAvailability={lock.isBusy ? .recordingBusy:.unconfigured}
        lock.set(owner,true);lock.set(another,true);lock.set(owner,false)
        XCTAssertNil(host.begin(at:p,actual:{p},available:available,requiresResume:true,pause:{stops+=1},shownHint:nil))
        XCTAssertEqual(stops,0)
        lock.set(another,false)
        let token=try XCTUnwrap(host.begin(at:p,actual:{p},available:available,requiresResume:true,pause:{stops+=1},shownHint:nil))
        XCTAssertEqual(host.prepareAssistant(source:.toolbar,token:token),.unavailable(.unconfigured))
        XCTAssertTrue(host.awaitingUser);XCTAssertEqual(stops,1)
        XCTAssertTrue(host.resume(token)); XCTAssertFalse(host.awaitingUser)
        host.invalidate();XCTAssertNil(host.currentToken);XCTAssertFalse(host.resume(token))
    }
    @MainActor func testColdCourseCompositionDoesNotCreateAStoreOrTouchAIConfiguration() throws {
        let marker=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let workspace=StudioWorkspace(support:{marker})
        let app=AppContainer.live(workspace:workspace)
        XCTAssertNil(app.assistant.runtime);XCTAssertFalse(app.assistant.libraryReady)
        XCTAssertFalse(FileManager.default.fileExists(atPath:marker.path))
        XCTAssertFalse(StudioCoursePoint(scene:"my-room",mode:.listening,phase:.unanswered).mayReference)
        XCTAssertTrue(StudioCoursePoint(scene:"my-room",mode:.exploration,phase:.exploration).mayReference)
    }
}
