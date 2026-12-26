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
    /// Real bundled sound, course checkpoint and SQLite queue, but only a unique
    /// temporary learner. No provider/key and no async callback is allowed to
    /// manufacture an answer, reschedule an automatic prompt or complete a task.
    @MainActor func testRealPracticeAudioStopsAndOnlyDisplayedRangeSurvivesOfflineReopen() async throws {
        let root=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString,isDirectory:true)
        try FileManager.default.createDirectory(at:root,withIntermediateDirectories:false)
        addTeardownBlock { try FileManager.default.removeItem(at:root) }
        let workspace=StudioWorkspace(support:{root})
        let m=P42ListeningModel(workspace:workspace)
        let host=StudioCourseHost()
        m.load()
        func until(_ condition:()->Bool) async throws {
            let end=ProcessInfo.processInfo.systemUptime + 10
            while !condition() {
                if ProcessInfo.processInfo.systemUptime>=end {throw NSError(domain:"course-test-timeout",code:1)}
                try await Task.sleep(nanoseconds:8_000_000)
            }
        }
        try await until {m.ready && m.node != nil}
        let original=try XCTUnwrap(m.state)
        let point=StudioCoursePoint(scene:"my-room",mode:.listening,phase:.unanswered,session:original.session,attempt:original.attempt.id)
        m.playPrompt()
        try await until {m.playing=="playing"}
        let token=try XCTUnwrap(host.begin(at:point,actual:{m.state?.attempt.id==original.attempt.id ? point:nil},
            available:{.ready},requiresResume:true,pause:{m.stop("assistant")},shownHint:{
                m.assistantRangeWasShown(session:original.session,attempt:original.attempt.id)
            }))
        try await until {m.ready && m.state?.attempt.active==nil && m.beat==nil}
        XCTAssertTrue(try XCTUnwrap(m.state?.attempt.help).isEmpty)
        guard case .prepared(let receipt)=host.prepareAssistant(source:.floating,token:token) else{return XCTFail("no scope")}
        let event=UUID()
        XCTAssertEqual(host.authorizeCourseHelp(.showHint,receipt:receipt,eventID:event),.authorized)
        XCTAssertTrue(try XCTUnwrap(m.state?.attempt.help).isEmpty)
        XCTAssertEqual(host.requestCourseHelp(.showHint,receipt:receipt,eventID:event),.shown)
        try await until {m.ready && m.state?.attempt.help.contains("range")==true}
        XCTAssertEqual(host.dismissAssistant(receipt),.awaitUser)
        XCTAssertTrue(host.awaitingUser)
        XCTAssertFalse(m.assistantRangeWasShown(session:original.session,attempt:UUID()))
        XCTAssertTrue(host.resume(token))
        let other=StudioWorkspace(support:{root})
        let stored=try await other.listeningLoad()
        let bytes=try XCTUnwrap(stored?.payload)
        let reopened=try JSONDecoder().decode(P42FormalState.self,from:bytes)
        XCTAssertEqual(reopened.session,original.session);XCTAssertEqual(reopened.attempt.id,original.attempt.id)
        XCTAssertEqual(reopened.attempt.help,["range"]);XCTAssertEqual(reopened.attempt.permits,["range"])
        XCTAssertTrue(reopened.results.isEmpty);XCTAssertNil(reopened.feedback)
        XCTAssertNil(reopened.attempt.active);XCTAssertNil(m.beat)
    }
    @MainActor func testLibraryPlaybackUsesAuthoredWordAndDoesNotInventAnUninstalledVoiceOrInterruptCapture() throws {
        var lookups=0
        let audio=StudioKnowledgeAudio(availableOfflineVoices:{lookups+=1;return []}),lock=StudioCaptureUse(),owner=UUID()
        audio.lock=lock;audio.course=try P42FormalCourse.load()
        lock.set(owner,true)
        XCTAssertFalse(audio.playAuthorizedExact(text:"book",part:.word,requiredVoice:.kristin))
        XCTAssertFalse(audio.speakWithInstalledVoiceOnly(text:"A new example."))
        XCTAssertEqual(lookups,0)
        lock.set(owner,false)
        XCTAssertFalse(audio.playAuthorizedExact(text:"book",part:.word,requiredVoice:.sam))
        XCTAssertTrue(audio.playAuthorizedExact(text:"book",part:.word,requiredVoice:.kristin))
        audio.stop()
        XCTAssertFalse(audio.speakWithInstalledVoiceOnly(text:"A new example."))
        XCTAssertEqual(lookups,1)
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
