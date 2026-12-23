import Foundation
import XCTest
import StudioDomain
@testable import EnglishStudioSpike

final class P42ReturnRevalidationTests:XCTestCase {
    private enum Issue:Error {case timeout}
    @MainActor private func fixture() throws -> (StudioWorkspace,P42FormalCourse) {
        let root=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at:root,withIntermediateDirectories:false)
        addTeardownBlock {try? FileManager.default.removeItem(at:root)}
        return (StudioWorkspace(support:{root}),try P42FormalCourse.load())
    }
    @MainActor private func until(_ condition:()->Bool) async throws {
        let end=ProcessInfo.processInfo.systemUptime+12
        while !condition() {
            guard ProcessInfo.processInfo.systemUptime<end else{XCTFail("Timed out waiting for saved state");throw Issue.timeout}
            try await Task.sleep(nanoseconds:10_000_000)
        }
    }
    @MainActor private func seed(_ ws:StudioWorkspace,_ c:P42FormalCourse,card:Bool=false) async throws -> P42FormalState {
        var s=P42FormalState(version:c.version), facts=[ListeningFact]()
        if card {XCTAssertTrue(s.switchMode("card",course:c,ids:["W-cup"],restart:true))}
        while let node=s.node(c) {
            s.attempt.receiptCount=1;s.attempt.normalHeard=true
            let a=s.attempt.id,out=s.resolve(node,skip:false,zone:node.id=="S05" ? "on-desk":nil)
            facts.append(.init(attemptID:a,taskID:node.id,kind:card ? "practiceCompleted":"completed",detail:out))
        }
        XCTAssertTrue(s.valid(for:c))
        _=try await ws.listeningSave(expected:0,sessionID:s.session,courseVersion:s.courseVersion,payload:JSONEncoder().encode(s),facts:facts)
        return s
    }
    @MainActor private func leave(_ m:P42ListeningModel) {m.leavePresentation("leavingView");m.flagReturnCheck()}
    @MainActor private func reappear(_ m:P42ListeningModel){m.mounted=true;m.visible=true;m.checkReturnIfNeeded()}
    @MainActor func testCompletedCoreReturnsFromLinkedPracticeAndRestartsAtLatestRevision() async throws {
        let (ws,c)=try fixture(), old=try await seed(ws,c)
        let parent=P42ListeningModel(workspace:ws);parent.load()
        try await until{parent.ready};leave(parent)
        try await ws.recordRoomExploration(objectID:"cup",courseVersion:c.version,at:Date(),eventID:UUID())
        try await ws.beginLinkedRoomPractice(object:"cup",task:"W-cup")
        let child=P42ListeningModel(workspace:ws);child.load();try await until{child.ready}
        XCTAssertEqual(child.state?.group,"card")
        child.requestHelp("english");try await until{child.ready && child.displayedHelp != nil}
        let shown=try XCTUnwrap(child.displayedHelp);child.appeared(shown)
        try await until{child.ready && child.state?.attempt.help.contains("english")==true}
        child.closeHelp();child.choose("cup")
        try await until{child.ready && child.state?.feedback != nil}
        let gate=try XCTUnwrap(child.state?.feedback)
        child.advanceAfterFeedback(gate,explicit:true)
        try await until{child.ready && child.node==nil && child.state?.results.count==1}
        leave(child);try await until{!child.busy && child.queue.isEmpty}
        let before=try await ws.listeningLoad()
        reappear(parent);try await until{parent.returnSync.phase == .recap}
        let after=try await ws.listeningLoad()
        XCTAssertEqual(before,after,"Returning was read-only, including the bytes/revision and frozen grant.")
        XCTAssertEqual(parent.returnSync.anchor?.session,old.session);XCTAssertTrue(parent.returnSync.archived)
        XCTAssertEqual(parent.returnSync.anchor?.results,old.results)
        XCTAssertEqual(parent.state?.session,child.state?.session);XCTAssertNil(parent.outputToken)
        let result=await parent.restartReturnedSummary(expected:parent.revision,anchorID:old.session)
        XCTAssertEqual(result,.ready)
        XCTAssertEqual(parent.state?.group,"core");XCTAssertEqual(parent.node?.id,"S04a")
        XCTAssertNotEqual(parent.state?.session,old.session);XCTAssertNil(parent.outputToken)
        XCTAssertEqual(parent.state?.results.count,0)
        let g=try await ws.listeningGrowth(sessionID:old.session,day:ListeningFact.day(at:Date()))
        XCTAssertEqual(g.totalXP,20);XCTAssertEqual(g.sessionXP,20)
    }

    @MainActor func testUnparkedCardRecapAndStaleReplacementConsentCannotOverwriteNewerAttempt() async throws {
        let (ws,c)=try fixture(), old=try await seed(ws,c,card:true)
        let parent=P42ListeningModel(workspace:ws);parent.load();try await until{parent.ready};leave(parent)
        try await ws.beginLinkedRoomPractice(object:"book",task:"W-book")
        let before=try await ws.listeningLoad()
        reappear(parent);try await until{parent.returnSync.phase == .recap}
        XCTAssertFalse(parent.returnSync.archived);XCTAssertEqual(parent.returnSync.anchor?.session,old.session)
        let rev=parent.revision
        let answer=await parent.restartReturnedSummary(expected:rev,anchorID:old.session)
        guard case .confirmReplace = answer else{return XCTFail("Expected explicit confirmation for unfinished linked card")}
        let still=try await ws.listeningLoad();XCTAssertEqual(still,before)
        let fresh=try XCTUnwrap(still)
        _=try await ws.listeningSave(expected:fresh.revision,sessionID:fresh.sessionID,courseVersion:c.version,
            payload:fresh.payload,facts:[.init(attemptID:UUID(),taskID:"W-book",kind:"reviewMarked")])
        let winner=try await ws.listeningLoad()
        let late=await parent.restartReturnedSummary(expected:rev,anchorID:old.session,replace:true)
        guard case .unavailable = late else{return XCTFail("Stale confirmation must not replace the winner")}
        XCTAssertEqual(parent.returnSync.phase,.blocked)
        parent.checkReturnIfNeeded(retry:true)
        try await until{parent.returnSync.phase == .recap}
        let checked=try await ws.listeningLoad();XCTAssertEqual(checked,winner)
        XCTAssertEqual(parent.returnSync.anchor?.session,old.session)
        XCTAssertEqual(parent.state?.group,"card");XCTAssertEqual(parent.node?.id,"W-book");XCTAssertNil(parent.outputToken)
        let newRevision=parent.revision
        let newDecision=await parent.restartReturnedSummary(expected:newRevision,anchorID:old.session)
        guard case .confirmReplace = newDecision else{return XCTFail("New revision requires its own consent")}
        let restarted=await parent.restartReturnedSummary(expected:newRevision,anchorID:old.session,replace:true)
        XCTAssertEqual(restarted,.ready);XCTAssertEqual(parent.state?.group,"card");XCTAssertEqual(parent.node?.id,"W-cup")
        XCTAssertNotEqual(parent.state?.session,old.session);XCTAssertEqual(parent.state?.results.count,0)
        let g=try await ws.listeningGrowth(sessionID:old.session,day:ListeningFact.day(at:Date()))
        XCTAssertEqual(g.totalXP,0)
    }

    @MainActor func testConcurrentWriterConflictRequiresReadBeforeFreshChoice() async throws {
        let (ws,c)=try fixture(),old=try await seed(ws,c)
        let m=P42ListeningModel(workspace:ws);m.load();try await until{m.ready}
        try await ws.beginLinkedRoomPractice(object:"book",task:"W-book")
        let winner=try await ws.listeningLoad()
        m.changeDeck("words",restart:true) // loser still has old revision
        try await until{m.returnSync.phase == .blocked}
        XCTAssertNil(m.pending,"A known stale CAS cannot be retried on the winning payload")
        let after=try await ws.listeningLoad();XCTAssertEqual(after,winner)
        let mayLeave=await m.settleForHome()
        XCTAssertFalse(mayLeave);XCTAssertTrue(m.rejectedSave)
        m.mounted=true;m.visible=true
        m.checkReturnIfNeeded(retry:true);try await until{m.returnSync.phase == .recap}
        XCTAssertFalse(m.rejectedSave)
        XCTAssertEqual(m.returnSync.anchor?.session,old.session);XCTAssertEqual(m.state?.group,"card")
        let g=try await ws.listeningGrowth(sessionID:old.session,day:ListeningFact.day(at:Date()))
        XCTAssertEqual(g.totalXP,20)
    }
}