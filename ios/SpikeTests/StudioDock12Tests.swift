import XCTest
import CourseAssistantKit
@testable import EnglishStudioSpike

final class StudioDock12Tests:XCTestCase {
    @MainActor func testModalEndpointOwnsOneOrbAndMasksBackgroundInSensitiveForm() {
        let center=StudioCourseAssistant(workspace:StudioWorkspace()), dock=center.dock
        let list=StudioCourseHost(), modal=StudioCourseHost()
        let lp=StudioCoursePoint(scene:"library",mode:.knowledge,phase:.knowledgeCard,title:"知识库")
        var mp:StudioCoursePoint?=StudioCoursePoint(scene:"card",mode:.knowledge,phase:.knowledgeCard,title:"desk")
        let parent=StudioDockEndpoint12(host:list,point:{lp},admit:{true},requiresResume:false,pause:{},hint:nil,shownHint:nil,card:nil)
        let child=StudioDockEndpoint12(host:modal,point:{mp},admit:{true},requiresResume:false,pause:{},hint:nil,shownHint:nil,card:nil)
        dock.mount(parent);dock.mount(child)
        XCTAssertEqual(dock.visible,modal.pageID);XCTAssertEqual(dock.location,"desk")
        dock.open(list.pageID,line:"Must not bind an underlying card")
        XCTAssertFalse(dock.pending);XCTAssertNil(center.runtime)
        mp=nil;dock.changed(child)
        XCTAssertNil(dock.position);XCTAssertEqual(dock.visible,modal.pageID)
        dock.open(modal.pageID);XCTAssertFalse(dock.pending)
        dock.leave(modal.pageID);XCTAssertEqual(dock.visible,list.pageID);XCTAssertEqual(dock.location,"知识库")
        dock.leave(list.pageID);XCTAssertNil(dock.visible);XCTAssertNil(center.runtime)
    }
    @MainActor func testCollapsedDockDoesNotClaimAudioOrStartAnUnconfiguredRequest() {
        let c=StudioCourseAssistant(workspace:StudioWorkspace()), d=c.dock, h=StudioCourseHost()
        let pt=StudioCoursePoint(scene:"test",mode:.listening,phase:.unanswered,title:"Hidden answer")
        var stops=0
        d.mount(.init(host:h,point:{pt},admit:{true},requiresResume:true,pause:{stops+=1},hint:nil,shownHint:nil,card:nil))
        XCTAssertEqual(d.location,"My Room · 当前练习")
        d.expand();d.compact();d.collapse()
        XCTAssertEqual(d.form,.ball);XCTAssertNil(d.voice);XCTAssertEqual(stops,0);XCTAssertFalse(d.pending)
        d.recordingChanged(true);d.open(h.pageID)
        XCTAssertTrue(d.recording);XCTAssertNotNil(d.guidance);XCTAssertEqual(stops,0)
        XCTAssertNil(c.runtime);d.collapse();d.leave(h.pageID)
    }
    @MainActor func testRevokedWriteAdmissionCancelsPendingOpenBeforeAnyRuntimeOrSend() async throws {
        let dir=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let c=StudioCourseAssistant(workspace:StudioWorkspace(support:{dir})),d=c.dock,h=StudioCourseHost()
        let pt=StudioCoursePoint(scene:"my-room",mode:.exploration,phase:.exploration,title:"desk")
        var allowed=true
        let ep=StudioDockEndpoint12(host:h,point:{pt},admit:{allowed},requiresResume:false,pause:{},hint:nil,shownHint:nil,card:nil)
        d.mount(ep);d.open(h.pageID,line:"On the desk.")
        let prior=try XCTUnwrap(h.currentToken)
        XCTAssertTrue(d.pending);allowed=false
        // Even BEFORE SwiftUI's change notification the host capability fails closed.
        XCTAssertNil(h.currentToken)
        XCTAssertEqual(h.prepareAssistant(source:.selection,token:prior),.unavailable(.disabled))
        d.changed(ep);await Task.yield()
        XCTAssertFalse(d.pending);XCTAssertFalse(d.admitted);XCTAssertNil(c.runtime)
        XCTAssertFalse(FileManager.default.fileExists(atPath:dir.path));d.leave(h.pageID)
    }
    @MainActor func testCoursePlaybackLeasesKeepMicBlockedUntilEveryOwnerSettles(){
        let c=StudioCourseAssistant(workspace:StudioWorkspace()), d=c.dock
        let first=UUID(),second=UUID();var stopped=Set<UUID>()
        StudioCourseOutput12.observe(d)
        StudioCourseOutput12.begin(first){stopped.insert(first);StudioCourseOutput12.end(first)}
        StudioCourseOutput12.begin(second){stopped.insert(second);StudioCourseOutput12.end(second)}
        XCTAssertTrue(d.courseAudio);StudioCourseOutput12.end(UUID());XCTAssertTrue(d.courseAudio)
        StudioCourseOutput12.end(first);XCTAssertTrue(d.courseAudio)
        d.pauseCourseForQuestion()
        XCTAssertEqual(stopped,[second]);XCTAssertFalse(d.courseAudio)
        XCTAssertNil(c.runtime);XCTAssertNil(d.voice)
    }
}
