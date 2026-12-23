
import XCTest
import Foundation
import StudioDomain
@testable import EnglishStudioSpike

/// Controlled continuations force the boundary without guessing at timing.
final class P42R4EntryTests:XCTestCase {
    private enum Issue:Error {case timeout}
    @MainActor private final class ReadGate {
        var waiting:CheckedContinuation<Set<String>,Never>?
        func read(_ ids:Set<String>) async throws->Set<String> {
            XCTAssertTrue(ids.contains("S04a"))
            return await withCheckedContinuation { waiting=$0 }
        }
        func release(){let c=waiting;waiting=nil;c?.resume(returning:["S04a"])}
    }
    @MainActor private final class CommitGate {
        var armed=false
        var waiting:CheckedContinuation<Void,Never>?
        func ack() async {
            if armed {armed=false;await withCheckedContinuation {waiting=$0}}
        }
        func release(){let c=waiting;waiting=nil;c?.resume()}
    }
    @MainActor private func until(_ predicate:()->Bool) async throws {
        let end=ProcessInfo.processInfo.systemUptime+10
        while !predicate() {
            if ProcessInfo.processInfo.systemUptime>=end {XCTFail("Timed out awaiting explicit entry transition");throw Issue.timeout}
            try await Task.sleep(nanoseconds:5_000_000)
        }
    }
    @MainActor private func fixture(_ ack:@escaping @MainActor () async->Void = {},beforeEntrySave:@escaping @MainActor () throws->Void = {}) throws->P42ListeningModel {
        let root=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at:root,withIntermediateDirectories:false)
        addTeardownBlock {try FileManager.default.removeItem(at:root)}
        return P42ListeningModel(workspace:.init(support:{root}),tracksLanding:true,awaitSaveAcknowledgement:ack,beforeEntrySave:beforeEntrySave)
    }
    @MainActor private func loaded(_ ack:@escaping @MainActor () async->Void = {}) async throws->P42ListeningModel {
        let m=try fixture(ack);m.load();try await until{m.ready};return m
    }
    @MainActor private func random(_ m:P42ListeningModel,_ gate:ReadGate,origin:P42EntryOrigin = .landing) -> Task<P42EntryResult?,Never> {
        Task {await m.runEntry(origin) {live in
            await m.applyEntry(.random,replace:false,stillRequested:live,queryKnown:gate.read)
        }}
    }
    @MainActor private func assertQuiet(_ m:P42ListeningModel,file:StaticString=#filePath,line:UInt=#line) {
        XCTAssertNil(m.outputToken,file:file,line:line);XCTAssertNil(m.beat,file:file,line:line)
        XCTAssertNil(m.referenceLine,file:file,line:line);XCTAssertFalse(m.looping,file:file,line:line)
    }
    @MainActor func testR401OutputChangeWhileInitialReadReturnsToExplicitRetry() async throws {
        let m=try fixture()
        var release:CheckedContinuation<Void,Never>?
        let abandoned=m.load(readCurrent:{
            let captured=try await m.workspace.listeningLoad()
            await withCheckedContinuation { release=$0 }
            return captured
        })
        try await until{release != nil}
        var tracker=P42OutputTracker(baseline:[.init("fixture","speaker")])
        tracker.receive(.init(previous:[.init("fixture","speaker")],current:[.init("fixture","headphones")])) {
            m.systemStop("outputChanged")
        }
        XCTAssertEqual(m.landingEntry,.interrupted);XCTAssertFalse(m.loading);XCTAssertNil(m.state)
        m.retryInterruptedRead()
        try await until{m.ready && m.returnSync.phase == .idle}
        XCTAssertEqual(m.landingEntry,.waiting)
        let before=try await m.workspace.listeningLoad();XCTAssertNil(before)
        assertQuiet(m)
        await m.openEntry(.words,origin:.landing)
        let winner=try await m.workspace.listeningLoad()
        release?.resume()
        await abandoned?.value
        XCTAssertEqual(m.landingEntry,.result(.ready))
        XCTAssertEqual(m.state?.group,"words");XCTAssertEqual(m.state?.session,winner?.sessionID);assertQuiet(m)
    }

    @MainActor func testR402InterruptedRandomQueryExitsLoadingBeforeLateCallback() async throws {
        let m=try await loaded(),gate=ReadGate()
        let task=random(m,gate);try await until{gate.waiting != nil}
        XCTAssertTrue(m.landingEntry.isOpening)
        m.systemStop("systemInterruption")
        XCTAssertEqual(m.landingEntry,.interrupted)
        try await until{m.ready && m.returnSync.phase == .idle}
        XCTAssertNotNil(gate.waiting,"Recovery cannot depend on delivery of the invalidated query.")
        gate.release();let result=await task.value;XCTAssertNil(result)
        let saved=try await m.workspace.listeningLoad()
        XCTAssertNil(saved);XCTAssertEqual(m.state?.group,"core")
        XCTAssertEqual(m.landingEntry,.interrupted);assertQuiet(m)
    }

    @MainActor func testR403QueuedDeckChangeInvalidatedDuringDurableAudioStop() async throws {
        let gate=CommitGate(),m=try await loaded(gate.ack)
        let initial=try XCTUnwrap(m.state),node=try XCTUnwrap(m.node),token=UUID()
        m.submit {s,_ in
            s.attempt.active = .init(token:token,taskID:node.id,attempt:s.attempt.id,clipID:node.audioID,entry:"prompt",
                                     trigger:"user",requestedRate:1,source:"bundled",actualRate:1)
        }
        try await until{m.ready && m.state?.attempt.active?.token==token}
        gate.armed=true
        let task=Task{await m.openEntry(.words,origin:.landing)}
        try await until{gate.waiting != nil}
        XCTAssertTrue(m.busy);XCTAssertFalse(m.queue.isEmpty)
        m.systemStop("outputChanged")
        XCTAssertEqual(m.landingEntry,.interrupted)
        gate.release();await task.value
        try await until{m.ready && m.queue.isEmpty && m.returnSync.phase == .idle}
        let raw=try await m.workspace.listeningLoad()
        let saved=try XCTUnwrap(raw)
        XCTAssertEqual(saved.sessionID,initial.session);XCTAssertEqual(m.state?.group,"core")
        XCTAssertNil(m.state?.attempt.active);XCTAssertTrue(m.state?.results.isEmpty==true)
        XCTAssertEqual(m.landingEntry,.interrupted);assertQuiet(m)
    }

    @MainActor func testR404ManualRetryCanWinBeforeOldRandomReadReturns() async throws {
        let m=try await loaded(),gate=ReadGate()
        let first=random(m,gate);try await until{gate.waiting != nil}
        m.systemStop("outputChanged");try await until{m.ready && m.returnSync.phase == .idle}
        let outcome=await m.runEntry(.landing) {live in
            await m.applyEntry(.random,replace:false,stillRequested:live,queryKnown:{_ in ["S04a"]})
        }
        XCTAssertEqual(outcome,.ready);XCTAssertEqual(m.landingEntry,.result(.ready))
        let winner=try await m.workspace.listeningLoad()
        XCTAssertNotNil(winner);XCTAssertEqual(m.state?.group,"random")
        gate.release();let stale=await first.value;XCTAssertNil(stale)
        let after=try await m.workspace.listeningLoad()
        XCTAssertEqual(after,winner);XCTAssertEqual(m.landingEntry,.result(.ready));assertQuiet(m)
    }

    @MainActor func testR405HomeDoesNotWaitForAbandonedRandomRead() async throws {
        let m=try await loaded(),gate=ReadGate(),first=random(m,gate)
        try await until{gate.waiting != nil}
        m.systemStop("systemInterruption")
        m.leavePresentation("home")
        let settled=await m.settleForHome();XCTAssertTrue(settled)
        XCTAssertFalse(m.mounted);XCTAssertFalse(m.visible)
        XCTAssertEqual(m.landingEntry,.interrupted)
        gate.release();let stale=await first.value;XCTAssertNil(stale)
        let saved=try await m.workspace.listeningLoad();XCTAssertNil(saved);assertQuiet(m)
    }

    @MainActor func testR406MultipleOutputChangesInvalidatePickerWithoutRestartingRead() async throws {
        let m=try await loaded();await m.openEntry(.resume,origin:.landing)
        let firstGate=ReadGate(),first=random(m,firstGate,origin:.picker)
        try await until{firstGate.waiting != nil}
        var tracker=P42OutputTracker(baseline:[.init("fixture","speaker")])
        for (old,new) in [("speaker","btA"),("btA","btB"),("btB","speaker")] {
            tracker.receive(.init(previous:[.init("fixture",old)],current:[.init("fixture",new)])){
                m.systemStop("outputChanged")
            }
        }
        XCTAssertEqual(m.pickerEntry,.interrupted);XCTAssertEqual(m.landingEntry,.result(.ready))
        try await until{m.ready && m.returnSync.phase == .idle}
        let secondGate=ReadGate(),second=random(m,secondGate,origin:.picker)
        try await until{secondGate.waiting != nil}
        firstGate.release();let stale=await first.value;XCTAssertNil(stale)
        XCTAssertTrue(m.pickerEntry.isOpening)
        m.systemStop("systemInterruption")
        secondGate.release();let stale2=await second.value;XCTAssertNil(stale2)
        try await until{m.ready && m.returnSync.phase == .idle}
        XCTAssertEqual(m.pickerEntry,.interrupted)
        let saved=try await m.workspace.listeningLoad();XCTAssertNil(saved);assertQuiet(m)
    }

    @MainActor func testR407CommitAcknowledgedAfterInterruptionIsReadAndNotRepeated() async throws {
        let gate=CommitGate(),m=try await loaded(gate.ack)
        gate.armed=true
        let task=Task{await m.openEntry(.words,origin:.landing)}
        try await until{gate.waiting != nil}
        // A real GRDB commit is already visible to an independent read; the UI has not received it.
        let raw=try await m.workspace.listeningLoad(),durable=try XCTUnwrap(raw)
        XCTAssertEqual(m.state?.group,"core")
        m.systemStop("outputChanged")
        XCTAssertEqual(m.landingEntry,.interrupted)
        let latest=try await m.workspace.listeningSave(expected:durable.revision,sessionID:durable.sessionID,
            courseVersion:durable.courseVersion,payload:durable.payload,
            facts:[.init(attemptID:UUID(),taskID:"W-book",kind:"reviewMarked")])
        let winner=try await m.workspace.listeningLoad()
        gate.release();await task.value
        try await until{m.ready && m.returnSync.phase == .idle}
        XCTAssertEqual(m.revision,latest,"Acknowledgment alone cannot supply this newer revision.")
        XCTAssertEqual(m.state?.session,durable.sessionID);XCTAssertEqual(m.state?.group,"words")
        XCTAssertEqual(m.landingEntry,.interrupted);assertQuiet(m)
        await m.openEntry(.words,origin:.landing)
        XCTAssertEqual(m.landingEntry,.result(.ready))
        let after=try await m.workspace.listeningLoad();XCTAssertEqual(after,winner)
        let sid=try XCTUnwrap(m.state?.session)
        let growth=try await m.workspace.listeningGrowth(sessionID:sid,day:ListeningFact.day(at:Date()))
        XCTAssertEqual(growth.totalXP,0);XCTAssertEqual(growth.sessionXP,0)
        XCTAssertTrue(m.state?.results.isEmpty==true);assertQuiet(m)
    }

    @MainActor func testR408NormalEntryResumeAndReturnRetainExactAttempt() async throws {
        let m=try await loaded()
        await m.openEntry(.resume,origin:.landing)
        XCTAssertEqual(m.landingEntry,.result(.ready))
        let empty=try await m.workspace.listeningLoad();XCTAssertNil(empty)
        await m.openEntry(.words,origin:.picker)
        XCTAssertEqual(m.pickerEntry,.result(.ready))
        let attempt=m.state?.attempt.id,session=m.state?.session
        let saved=try await m.workspace.listeningLoad()
        m.leavePresentation("leavingView");m.flagReturnCheck()
        m.mounted=true;m.visible=true;m.checkReturnIfNeeded()
        try await until{m.ready && m.returnSync.phase == .idle}
        XCTAssertEqual(m.landingEntry,.result(.ready))
        await m.openEntry(.words,origin:.picker)
        XCTAssertEqual(m.pickerEntry,.result(.ready));XCTAssertEqual(m.state?.attempt.id,attempt)
        XCTAssertEqual(m.state?.session,session)
        let after=try await m.workspace.listeningLoad();XCTAssertEqual(after,saved);assertQuiet(m)
    }

    @MainActor func testR409InterruptedReplacementConsentMustBeRequestedAgain() async throws {
        let m=try fixture()
        try await m.workspace.beginLinkedRoomPractice(object:"book",task:"W-book")
        m.load();try await until{m.ready}
        let before=try await m.workspace.listeningLoad()
        await m.openEntry(.words,origin:.landing)
        guard case .result(.confirmReplace)=m.landingEntry else{return XCTFail("Expected confirmation")}
        m.systemStop("outputChanged")
        try await until{m.ready && m.returnSync.phase == .idle}
        XCTAssertEqual(m.landingEntry,.interrupted)
        await m.openEntry(.words,origin:.landing,replace:true)
        XCTAssertEqual(m.landingEntry,.interrupted)
        let after=try await m.workspace.listeningLoad();XCTAssertEqual(after,before)
        await m.openEntry(.words,origin:.landing)
        guard case .result(.confirmReplace)=m.landingEntry else{return XCTFail("Expected new confirmation")}
        await m.openEntry(.words,origin:.landing,replace:true)
        XCTAssertEqual(m.landingEntry,.result(.ready));XCTAssertEqual(m.state?.group,"words")
        assertQuiet(m)
    }

    @MainActor func testR410InterruptedCommittedRecapRestartCannotRepeatSameIntent() async throws {
        let gate=CommitGate(),m=try fixture(gate.ack),c=try P42FormalCourse.load()
        var original=P42FormalState(version:c.version),facts=[ListeningFact]()
        while let node=original.node(c) {
            let aid=original.attempt.id
            let outcome=original.resolve(node,skip:true)
            facts.append(.init(attemptID:aid,taskID:node.id,kind:"skipped",detail:outcome))
        }
        XCTAssertTrue(original.valid(for:c))
        _=try await m.workspace.listeningSave(expected:0,sessionID:original.session,courseVersion:c.version,
              payload:JSONEncoder().encode(original),facts:facts)
        m.load();try await until{m.ready};await m.openEntry(.resume,origin:.landing)
        m.leavePresentation("leavingView");m.flagReturnCheck()
        try await m.workspace.beginLinkedRoomPractice(object:"book",task:"W-book")
        m.mounted=true;m.visible=true;m.checkReturnIfNeeded()
        try await until{m.returnSync.phase == .recap}
        let rev=m.revision,id=original.session
        let answer=await m.runEntry(.recap) {live in
            await m.restartReturnedSummary(expected:rev,anchorID:id,stillRequested:live)
        }
        guard case .some(.confirmReplace(_))=answer else{return XCTFail("Expected confirmation")}
        gate.armed=true
        let task=Task {await m.runEntry(.recap) {live in
            await m.restartReturnedSummary(expected:rev,anchorID:id,replace:true,stillRequested:live)
        }}
        try await until{gate.waiting != nil}
        let durable=try await m.workspace.listeningLoad()
        XCTAssertNotNil(durable);XCTAssertEqual(m.state?.group,"card")
        m.systemStop("outputChanged");XCTAssertEqual(m.recapEntry,.interrupted)
        gate.release();let stale=await task.value;XCTAssertNil(stale)
        try await until{m.ready && m.returnSync.phase == .recap}
        XCTAssertEqual(m.state?.session,durable?.sessionID);XCTAssertEqual(m.state?.group,"core")
        XCTAssertEqual(m.returnSync.anchor?.session,id);XCTAssertEqual(m.recapEntry,.interrupted)
        let duplicate=await m.runEntry(.recap) {live in
            XCTFail("A different durable session means this interrupted restart must not run again")
            return await m.restartReturnedSummary(expected:m.revision,anchorID:id,replace:true,stillRequested:live)
        }
        XCTAssertNil(duplicate)
        let after=try await m.workspace.listeningLoad();XCTAssertEqual(after,durable)
        m.showRevalidatedCurrent();XCTAssertEqual(m.returnSync.phase,.idle);assertQuiet(m)
    }

    @MainActor func testR411DirectPickerCommitReconcilesNewerDurableRevision() async throws {
        let gate=CommitGate(),m=try await loaded(gate.ack)
        await m.openEntry(.resume,origin:.landing)
        gate.armed=true;m.changeDeck("words")
        try await until{gate.waiting != nil}
        let raw=try await m.workspace.listeningLoad(),committed=try XCTUnwrap(raw)
        m.systemStop("outputChanged")
        XCTAssertEqual(m.returnSync.phase,.checking)
        let next=try await m.workspace.listeningSave(expected:committed.revision,sessionID:committed.sessionID,
             courseVersion:committed.courseVersion,payload:committed.payload,
             facts:[.init(attemptID:UUID(),taskID:"S04a",kind:"reviewMarked")])
        gate.release();try await until{m.ready && m.returnSync.phase == .idle}
        XCTAssertEqual(m.revision,next,"A newer durable revision must be read, not just the old acknowledgment installed.")
        XCTAssertEqual(m.state?.group,"words");assertQuiet(m)
    }

    @MainActor func testR412RecoveryCannotRepresentOrAutoplayOldDemoOnRemount() async throws {
        let m=try await loaded();await m.openEntry(.resume,origin:.landing)
        m.requestHelp("demo");try await until{m.ready && m.displayedHelp != nil}
        let oldHelp=try XCTUnwrap(m.displayedHelp),gate=ReadGate()
        let task=random(m,gate,origin:.picker);try await until{gate.waiting != nil}
        m.systemStop("outputChanged");try await until{m.ready && m.returnSync.phase == .idle}
        XCTAssertNil(m.displayedHelp)
        XCTAssertTrue(m.state?.attempt.permits.contains("demo")==true)
        let before=try await m.workspace.listeningLoad()
        // Simulate the exact delayed onAppear of the removed panel.
        m.appeared(oldHelp)
        XCTAssertFalse(m.busy);assertQuiet(m)
        let after=try await m.workspace.listeningLoad();XCTAssertEqual(after,before)
        gate.release();let stale=await task.value;XCTAssertNil(stale)
    }

    @MainActor func testR413CancelledLinkedPermitCannotWriteAndAcceptedChoiceIsIdempotent() async throws {
        let m=try fixture(),permit=P42LinkedLaunchPermit()
        XCTAssertTrue(permit.cancelBeforeClaim());XCTAssertFalse(permit.claim())
        do {
            try await m.workspace.beginLinkedRoomPractice(object:"cup",task:"W-cup",permit:permit)
            XCTFail("A link cancelled before actor acceptance must not write")
        } catch is CancellationError {}
        let empty=try await m.workspace.listeningLoad();XCTAssertNil(empty)
        let accepted=P42LinkedLaunchPermit()
        try await m.workspace.beginLinkedRoomPractice(object:"cup",task:"W-cup",permit:accepted)
        XCTAssertFalse(accepted.cancelBeforeClaim())
        let saved=try await m.workspace.listeningLoad();XCTAssertNotNil(saved)
        try await m.workspace.beginLinkedRoomPractice(object:"cup",task:"W-cup",permit:P42LinkedLaunchPermit())
        let after=try await m.workspace.listeningLoad();XCTAssertEqual(after,saved)
    }

    @MainActor func testR414TapLeaseCannotStartAfterInterveningOutputChange() async throws {
        let m=try await loaded();await m.openEntry(.resume,origin:.landing)
        let tapped=m.entryLease
        m.systemStop("outputChanged")
        XCTAssertNotEqual(m.entryLease,tapped)
        // The task starts only after the interruption. It must not capture the new lease.
        await m.openEntry(.words,origin:.picker,expectedLease:tapped)
        XCTAssertEqual(m.pickerEntry,.waiting)
        let before=try await m.workspace.listeningLoad();XCTAssertNil(before)
        await m.openEntry(.words,origin:.picker,expectedLease:m.entryLease)
        XCTAssertEqual(m.pickerEntry,.result(.ready));XCTAssertEqual(m.state?.group,"words")
        assertQuiet(m)
    }

    @MainActor func testR415BackgroundCancelsInitialReadAndForegroundCanRetryIndependently() async throws {
        let m=try fixture()
        var release:CheckedContinuation<Void,Never>?
        let abandoned=m.load(readCurrent:{
            let old=try await m.workspace.listeningLoad()
            await withCheckedContinuation{release=$0}
            return old
        })
        try await until{release != nil}
        m.leavePresentation("background");m.flagReturnCheck()
        XCTAssertEqual(m.landingEntry,.interrupted);XCTAssertFalse(m.loading)
        m.mounted=true;m.visible=true;m.checkReturnIfNeeded()
        m.retryInterruptedRead();try await until{m.ready && m.returnSync.phase == .idle}
        await m.openEntry(.words,origin:.landing)
        let winner=try await m.workspace.listeningLoad()
        release?.resume();await abandoned?.value
        let after=try await m.workspace.listeningLoad()
        XCTAssertEqual(winner,after);XCTAssertEqual(m.state?.session,winner?.sessionID)
        XCTAssertEqual(m.landingEntry,.result(.ready));assertQuiet(m)
    }

    @MainActor func testR416FailedRecapSaveThenInterruptAndExplicitSaveRetryCannotRepeat() async throws {
        var deny=false
        let m=try fixture(beforeEntrySave:{
            if deny {deny=false;throw CocoaError(.fileWriteOutOfSpace)}
        }),c=try P42FormalCourse.load()
        var original=P42FormalState(version:c.version),facts=[ListeningFact]()
        while let node=original.node(c) {
            let aid=original.attempt.id
            let outcome=original.resolve(node,skip:true)
            facts.append(.init(attemptID:aid,taskID:node.id,kind:"skipped",detail:outcome))
        }
        _=try await m.workspace.listeningSave(expected:0,sessionID:original.session,courseVersion:c.version,
             payload:JSONEncoder().encode(original),facts:facts)
        m.load();try await until{m.ready};await m.openEntry(.resume,origin:.landing)
        m.leavePresentation("leavingView");m.flagReturnCheck()
        try await m.workspace.beginLinkedRoomPractice(object:"book",task:"W-book")
        m.mounted=true;m.visible=true;m.checkReturnIfNeeded();try await until{m.returnSync.phase == .recap}
        let rev=m.revision,id=original.session
        let consent=await m.runEntry(.recap){live in
            await m.restartReturnedSummary(expected:rev,anchorID:id,stillRequested:live)
        }
        guard case .some(.confirmReplace(_))=consent else{return XCTFail("Expected confirmation")}
        deny=true
        let failure=await m.runEntry(.recap){live in
            await m.restartReturnedSummary(expected:rev,anchorID:id,replace:true,stillRequested:live)
        }
        guard case .some(.unavailable(_))=failure else{return XCTFail("Expected unconfirmed save")}
        XCTAssertNotNil(m.pending);XCTAssertNil(m.recapCommittedSession)
        m.systemStop("outputChanged");m.retry()
        try await until{m.ready && m.returnSync.phase == .recap}
        XCTAssertNotNil(m.recapCommittedSession);XCTAssertEqual(m.recapCommittedSession,m.state?.session)
        let winner=try await m.workspace.listeningLoad()
        let duplicate=await m.runEntry(.recap){_ in XCTFail("Already saved");return .unavailable("duplicate")}
        XCTAssertNil(duplicate)
        let after=try await m.workspace.listeningLoad();XCTAssertEqual(winner,after)
        assertQuiet(m)
    }

    @MainActor func testR417StaleReviewReplacementLeaseCannotMutateUnfinishedSet() async throws {
        let m=try await loaded();await m.openEntry(.resume,origin:.landing)
        m.changeDeck("review",ids:["S04a"],restart:true);try await until{m.ready}
        let consent=m.entryLease,old=try await m.workspace.listeningLoad()
        m.systemStop("outputChanged")
        m.changeDeck("review",ids:["S04b"],restart:true,expectedLease:consent)
        let after=try await m.workspace.listeningLoad()
        XCTAssertEqual(after,old);XCTAssertEqual(m.state?.order,["S04a"])
        m.changeDeck("review",ids:["S04b"],restart:true,expectedLease:m.entryLease)
        try await until{m.ready};XCTAssertEqual(m.state?.order,["S04b"]);assertQuiet(m)
    }
}
