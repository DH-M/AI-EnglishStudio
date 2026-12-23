import Foundation
import XCTest
import StudioDomain
@testable import EnglishStudioSpike

final class P42HomeContinuityTests:XCTestCase {
    private enum Problem:Error { case timeout }
    @MainActor private func workspace()throws->StudioWorkspace {
        let r=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at:r,withIntermediateDirectories:false)
        addTeardownBlock {try FileManager.default.removeItem(at:r)}
        return StudioWorkspace(support:{r})
    }
    @MainActor private func until(_ condition:()->Bool) async throws {
        let end=ProcessInfo.processInfo.systemUptime+12
        while !condition() {
            if ProcessInfo.processInfo.systemUptime>=end { XCTFail("Timed out waiting for actual state/AV receipt");throw Problem.timeout }
            try await Task.sleep(nanoseconds:6_000_000)
        }
    }
    @MainActor func testExitDuringRealFeedbackAndWaitFreezesOneDurableResult() async throws {
        let ws=try workspace(), m=P42ListeningModel(workspace:ws)
        m.load();try await until{m.ready}
        m.playPrompt();try await until{m.ready && m.state?.attempt.receiptCount==1}
        m.choose("book");try await until{m.ready && m.playing=="playing" && m.playingEntry=="feedback"}
        let success=try XCTUnwrap(m.state?.feedback?.completedAttempt)
        let initialExit=await m.settleForHome()
        XCTAssertTrue(initialExit);XCTAssertNil(m.outputToken);XCTAssertNil(m.voice.currentBundledTime);XCTAssertNil(m.beat)
        try await Task.sleep(nanoseconds:900_000_000)
        XCTAssertEqual(m.state?.feedback?.completedAttempt,success);XCTAssertEqual(m.state?.results.count,1)
        let reopened=P42ListeningModel(workspace:ws);reopened.load();try await until{reopened.ready}
        XCTAssertEqual(reopened.state?.feedback?.phase,.feedback);XCTAssertNil(reopened.outputToken)
        reopened.resumeFeedback()
        try await until{reopened.ready && reopened.beat != nil}
        let waitingExit=await reopened.settleForHome()
        XCTAssertTrue(waitingExit);XCTAssertNil(reopened.beat)
        let g=try XCTUnwrap(reopened.state?.feedback);XCTAssertEqual(g.phase,.waiting);XCTAssertEqual(g.completedAttempt,success)
        let back=P42ListeningModel(workspace:ws);back.load();try await until{back.ready}
        try await Task.sleep(nanoseconds:900_000_000)
        XCTAssertEqual(back.state?.feedback,g);XCTAssertNil(back.outputToken)
        back.resumeFeedback()
        back.systemStop("routeLost");back.systemStop("systemInterruption")
        try await until{back.ready && back.queue.isEmpty}
        try await Task.sleep(nanoseconds:900_000_000)
        XCTAssertEqual(back.state?.feedback?.completedAttempt,success);XCTAssertNil(back.outputToken);XCTAssertNil(back.beat)
        back.resumeFeedback()
        try await until{back.ready && back.node?.id=="S04b" && back.state?.attempt.receiptCount==1}
        let rewards=try await ws.listeningGrowth(sessionID:g.session,day:ListeningFact.day(at:Date(),timeZone:.current))
        XCTAssertEqual(rewards.sessionXP,5);XCTAssertEqual(back.state?.results.count,1)
    }

    @MainActor func testClosingCardAndLoopPreservesExplicitPauseWithoutGrantingReceipt() async throws {
        let m=P42ListeningModel(workspace:try workspace())
        m.load();try await until{m.ready}
        m.playPrompt()
        try await until{m.ready && m.playing=="playing" && (m.voice.currentBundledTime ?? 0)>0.05}
        let aid=try XCTUnwrap(m.state?.attempt.id), token=try XCTUnwrap(m.state?.attempt.active?.token)
        m.pauseOrResume();try await until{m.ready && m.playing=="paused"}
        let at=try XCTUnwrap(m.voice.currentBundledTime)
        m.stop("helpOpened")
        m.play("word-book",task:"S04a",entry:"card",slow:true,repeatClip:true)
        try await until{m.ready && m.referenceLine?.source=="bundled"}
        XCTAssertNotEqual(m.referenceLine?.token,token);XCTAssertEqual(m.state?.attempt.active?.token,token)
        m.stop("sheetClosed");try await until{m.ready}
        try await Task.sleep(nanoseconds:920_000_000)
        XCTAssertNil(m.referenceLine);XCTAssertNil(m.referenceVoice.currentBundledTime);XCTAssertNil(m.referenceTask)
        XCTAssertEqual(m.playing,"paused");XCTAssertEqual(m.state?.attempt.receiptCount,0)
        XCTAssertEqual(try XCTUnwrap(m.voice.currentBundledTime),at,accuracy:0.04)
        XCTAssertEqual(m.state?.attempt.id,aid);XCTAssertTrue(m.state?.results.isEmpty==true)
        m.pauseOrResume();try await until{m.ready && m.state?.attempt.receiptCount==1}
        XCTAssertEqual(m.state?.attempt.id,aid)
    }

    @MainActor func testWordAndSentencePlaybackUseBoundRolesAtActualStart() async throws {
        let ws=try workspace(), m=P42ListeningModel(workspace:ws)
        m.load();try await until{m.ready}
        let launch=await m.applyEntry(.words);XCTAssertEqual(launch,.ready)
        var seen=Set<String>()
        for index in 0..<6 {
            try await until{m.ready && m.state?.feedback==nil && m.state?.index==index}
            let node=try XCTUnwrap(m.node)
            XCTAssertEqual(node.group,"word");XCTAssertTrue(seen.insert(node.target).inserted)
            let slow=index==0
            if index==0 {m.playPrompt(slow:slow)}
            try await until{m.ready && m.state?.attempt.active?.entry=="prompt" && m.state?.attempt.active?.source=="bundled"}
            let prompt=try XCTUnwrap(m.state?.attempt.active)
            XCTAssertEqual(prompt.clipID,"word-"+node.target);XCTAssertEqual(m.course?.clip(prompt.clipID)?.voice,"Kristin")
            XCTAssertEqual(try XCTUnwrap(prompt.actualRate),slow ? 0.8:1.0,accuracy:0.015)
            try await until{m.ready && (m.state?.attempt.receiptCount ?? 0)>0}
            if index==0 {
                m.playPrompt()
                try await until{m.ready && m.state?.attempt.receiptCount==2}
                XCTAssertEqual(m.state?.attempt.voluntaryReplay,true)
            }
            m.choose(node.target)
            try await until{m.ready && m.state?.attempt.active?.entry=="feedback" && m.state?.attempt.active?.source=="bundled"}
            let feedback=try XCTUnwrap(m.state?.attempt.active)
            XCTAssertEqual(feedback.clipID,node.correctFeedbackAudioID)
            XCTAssertEqual(m.course?.clip(feedback.clipID)?.voice,"Sam")
        }
        try await until{m.ready && m.node==nil}
        XCTAssertEqual(seen.count,6)
        let c=try XCTUnwrap(m.course)
        let guide=P42GuidedChoice.guideClipIDs(for:try XCTUnwrap(c.core.last))
        XCTAssertEqual(guide.first,"word-book");XCTAssertTrue(guide.dropFirst().allSatisfy{c.clip($0)?.voice=="Sam"})
        for word in ["book","cup"] {
            let n=try XCTUnwrap(c.wordTasks.first{$0.target==word})
            m.play(n.audioID,task:n.id,entry:"summary",slow:true)
            try await until{m.ready && m.state?.attempt.active?.source=="bundled"}
            XCTAssertEqual(m.state?.attempt.active?.clipID,"word-"+word)
            try await until{m.ready && m.playing=="finished"}
        }
        XCTAssertEqual(m.state?.results.count,6);XCTAssertEqual(m.state?.attempt.receiptCount,0)
    }
}
