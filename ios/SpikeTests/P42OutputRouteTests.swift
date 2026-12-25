import XCTest
import Foundation
import StudioDomain
@testable import EnglishStudioSpike

final class P42OutputRouteTests:XCTestCase {
    private let speaker:Set<P42OutputPort>=[.init("Speaker","fixture.phone")]
    private let cable:Set<P42OutputPort>=[.init("Headphones","fixture.wired")]
    private let bt:Set<P42OutputPort>=[.init("BluetoothA2DPOutput","fixture.a")]
    private let secondBT:Set<P42OutputPort>=[.init("BluetoothA2DPOutput","fixture.b")]
    private func transition(_ before:P42OutputSet?,_ after:P42OutputSet)->P42OutputChange {
        .init(previous:before,current:after)
    }
    func testCompareOnlyPhysicalOutputIdentityAcrossWiredBluetoothAndOverrides() {
        var t=P42OutputTracker(baseline:speaker), stops=0
        func event(_ old:P42OutputSet?,_ new:P42OutputSet,_ expected:Bool,file:StaticString=#filePath,line:UInt=#line) {
            let prior=stops;t.receive(transition(old,new)){stops+=1}
            XCTAssertEqual(stops-prior,expected ? 1:0,file:file,line:line)
        }
        event(speaker,speaker,false) // a category change on first play, or input-only change
        event(speaker,cable,true);event(speaker,cable,false) // insertion, duplicate notification
        event(cable,speaker,true) // unplug
        event(nil,bt,true);event(nil,bt,false) // Bluetooth connect, no previousRoute metadata
        event(bt,secondBT,true) // selecting a different headset of the same port type
        event(secondBT,speaker,true) // explicit speaker override or BT disconnect
        event(speaker,[],true);event([],speaker,true) // output disappears, then returns
        let both=speaker.union(cable)
        event(speaker,both,true);event(both,cable.union(speaker),false) // reordered multi-route outputs
        var late=P42OutputTracker(baseline:speaker)
        XCTAssertTrue(late.changed(transition(bt,speaker))) // fast round trip before UI processing
        XCTAssertFalse(late.changed(transition(bt,speaker)))
        var unknown=P42OutputTracker()
        XCTAssertFalse(unknown.changed(transition(nil,speaker))) // unknown baseline is not a change
    }

    @MainActor private func fixture()throws->P42ListeningModel {
        let root=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at:root,withIntermediateDirectories:false)
        addTeardownBlock { try FileManager.default.removeItem(at:root) }
        let model=P42ListeningModel(workspace:.init(support:{root}));model.load();return model
    }
    private enum Timed:Error {case timeout}
    @MainActor private func until(_ name:String,_ predicate:()->Bool) async throws {
        let end=ProcessInfo.processInfo.systemUptime+12
        while !predicate() {
            if ProcessInfo.processInfo.systemUptime>=end {XCTFail(name);throw Timed.timeout}
            try await Task.sleep(nanoseconds:6_000_000)
        }
    }
    // Feed synthetic route snapshots through the same detector and stop path as SwiftUI.
    // Use real local players and a temporary GRDB workspace, never a physical device's route.
    @MainActor func testActualRouteInvalidatesPausedPromptReferenceAndLoop() async throws {
        let m=try fixture()
        var routes=P42OutputTracker(baseline:speaker)
        try await until("load"){m.ready}
        m.playPrompt()
        try await until("actual prompt started"){m.ready && m.playing=="playing" && m.state?.attempt.active?.source=="bundled"}
        let token=try XCTUnwrap(m.outputToken), session=try XCTUnwrap(m.state?.session)
        routes.receive(transition(speaker,speaker)){m.systemStop("outputChanged")}
        XCTAssertEqual(m.outputToken,token)
        m.pauseOrResume();try await until("pause saved"){m.ready && m.hasPausedLine}
        m.play("word-book",task:"S04a",entry:"card",repeatClip:true)
        try await until("actual reference started"){m.ready && m.referenceLine?.source=="bundled" && m.referenceLoop}
        let epoch=m.epoch, ref=m.referenceGeneration, lease=m.presentation
        routes.receive(transition(speaker,cable)){m.systemStop("outputChanged")}
        XCTAssertNotEqual(m.epoch,epoch);XCTAssertNotEqual(m.referenceGeneration,ref);XCTAssertNotEqual(m.presentation,lease)
        XCTAssertNil(m.outputToken);XCTAssertNil(m.voice.currentBundledTime);XCTAssertNil(m.referenceVoice.currentBundledTime)
        XCTAssertFalse(m.referenceLoop);XCTAssertNil(m.referenceTask);XCTAssertNil(m.loopTask);XCTAssertNil(m.beat)
        try await until("interruption recorded"){m.ready && m.queue.isEmpty && m.state?.attempt.active==nil}
        try await Task.sleep(nanoseconds:1_100_000_000)
        XCTAssertEqual(m.state?.session,session);XCTAssertEqual(m.state?.attempt.receiptCount,0)
        XCTAssertTrue(m.state?.results.isEmpty==true);XCTAssertNil(m.outputToken);XCTAssertNil(m.referenceLine)
        m.playPrompt();try await until("user initiated fresh play"){m.ready && m.state?.attempt.receiptCount==1}
    }
    func testResultRecordDistinguishesShownHelpCompletedPlaybackAndUnconfirmedPermission() {
        var attempt = P42FormalState.Attempt()
        func record(_ outcome: String) -> String {
            P42ResultRecord.description(.init(taskID: "W-desk", outcome: outcome, attempt: attempt))
        }
        XCTAssertEqual(record("skipped"), "已跳过")
        attempt.permits.insert("chinese")
        XCTAssertEqual(record("assisted"), "已完成")
        attempt.normalHeard = true
        attempt.receiptCount = 1
        XCTAssertEqual(record("assisted"), "原速听完 · 已完成")
        attempt.help.insert("chinese")
        XCTAssertEqual(record("assisted"), "原速听完 · 看过中文帮助 · 提示后完成")
        attempt = .init()
        attempt.receiptCount = 1
        attempt.slowHeard = true
        XCTAssertEqual(record("slow"), "慢速听完 · 慢听后完成")
        attempt = .init()
        XCTAssertFalse(record("slow").contains("慢"))
        XCTAssertFalse(record("unrecognized").contains("完成"))

        // A corrected mis-tap may still finish the already scheduled system
        // replay. Do not infer an incorrect answer from that playback receipt.
        attempt.receiptCount = 2
        attempt.normalHeard = true
        attempt.corrected = true
        attempt.correctionReplay = true
        XCTAssertEqual(attempt.errors, 0)
        XCTAssertEqual(P42FormalState.classify(attempt), "afterRetry")
        XCTAssertEqual(record(P42FormalState.classify(attempt)),
                       "原速听完 · 系统重播过 · 改正了误触 · 再试后完成")
        XCTAssertEqual(P42ReviewReason.label("assisted"), "建议再独立试一次")
    }

    @MainActor func testRecapActualPlaybackAtBothRatesAndInterruptedReplayKeepSavedResultsAndGrowth() async throws {
        let m = try fixture()
        try await until("loaded isolated workspace") { m.ready }
        m.playPrompt()
        try await until("prompt completed") { m.ready && m.state?.attempt.receiptCount == 1 }
        m.choose("book")
        try await until("feedback completed and next question opened") { m.ready && m.node?.id == "S04b" && m.state?.feedback == nil }
        for (index, id) in ["S04b", "S04c", "S05"].enumerated() {
            let node = try XCTUnwrap(m.node)
            XCTAssertEqual(node.id, id)
            m.finish(node, skip: true)
            try await until("skip saved") { m.ready && m.state?.results.count == index + 2 }
        }
        let original = try XCTUnwrap(m.state)
        let first = try XCTUnwrap(original.results.first)
        XCTAssertNil(m.node)
        XCTAssertEqual(first.outcome, "independentFirst")
        let day = ListeningFact.day(at: Date(), timeZone: .current)
        let growth = try await m.workspace.listeningGrowth(sessionID: original.session, day: day)
        XCTAssertEqual(growth.sessionXP, 5)
        m.recordResultTranslation(task: first.taskID, attempt: first.attempt.id, clip: "find-book")
        try await until("translation saved") { m.ready && m.queue.isEmpty }
        for rate in [1.0, 0.8] {
            m.play("find-book", task: first.taskID, entry: "summary", slow: rate == 0.8)
            try await until("original bundled line actually started") { m.ready && m.state?.attempt.active?.source == "bundled" }
            let active = try XCTUnwrap(m.state?.attempt.active)
            XCTAssertEqual(active.clipID, "find-book")
            XCTAssertEqual(active.originAttempt, first.attempt.id)
            XCTAssertEqual(active.entry, "summary")
            XCTAssertEqual(try XCTUnwrap(active.actualRate), rate, accuracy: 0.01)
            try await until("audio delegate finished recap") { m.ready && m.playing == "finished" && m.state?.attempt.active == nil }
            XCTAssertEqual(m.state?.results, original.results)
        }
        m.play("put-book", task: "S05", entry: "summary", slow: true)
        try await until("summary interruption has a live token") { m.ready && m.state?.attempt.active?.source == "bundled" }
        let token = try XCTUnwrap(m.outputToken)
        var routes = P42OutputTracker(baseline: speaker)
        routes.receive(transition(speaker, cable)) { m.systemStop("outputChanged") }
        try await until("interrupted receipt invalidated") { m.ready && m.state?.attempt.active == nil }
        let saved = try await m.workspace.listeningLoad()
        let data = try XCTUnwrap(saved?.payload)
        var restored = try JSONDecoder().decode(P42FormalState.self, from: data)
        let course = try XCTUnwrap(m.course)
        XCTAssertFalse(restored.finishAudio(session: original.session, attempt: original.attempt.id,
                                            taskID: "S05", token: token, course: course))
        XCTAssertEqual(restored.results, original.results)
        XCTAssertEqual(restored.attempt, original.attempt)
        XCTAssertEqual(restored.learned, original.learned)
        XCTAssertEqual(restored.positions, original.positions)
        XCTAssertEqual(restored.index, original.index)
        let after = try await m.workspace.listeningGrowth(sessionID: original.session, day: day)
        XCTAssertEqual(after, growth)
        XCTAssertNil(m.outputToken)
        XCTAssertNil(m.beat)
    }

    @MainActor func testInitialReadReturningAfterLeaveCannotClearRevalidationBarrier() async throws {
        let root=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at:root,withIntermediateDirectories:false)
        addTeardownBlock{try FileManager.default.removeItem(at:root)}
        let ws=StudioWorkspace(support:{root}),c=try P42FormalCourse.load()
        var s=P42FormalState(version:c.version)
        let r1=try await ws.listeningSave(expected:0,sessionID:s.session,courseVersion:c.version,payload:JSONEncoder().encode(s),facts:[])
        var release:CheckedContinuation<Void,Never>?
        let m=P42ListeningModel(workspace:ws)
        m.load(readCurrent:{
            let old=try await ws.listeningLoad()
            await withCheckedContinuation { release=$0 }
            return old
        })
        try await until("initial read was captured before release"){release != nil}
        m.leavePresentation("leavingView");m.flagReturnCheck()
        let first=try XCTUnwrap(s.node(c)),aid=s.attempt.id
        _=s.resolve(first,skip:true)
        let r2=try await ws.listeningSave(expected:r1,sessionID:s.session,courseVersion:c.version,payload:JSONEncoder().encode(s),
            facts:[.init(attemptID:aid,taskID:first.id,kind:"skipped",detail:"skipped")])
        release?.resume()
        try await until("old read arrived offscreen"){!m.loading && m.state != nil}
        XCTAssertEqual(m.returnSync.phase,.needed);XCTAssertFalse(m.ready);XCTAssertNil(m.outputToken)
        m.mounted=true;m.visible=true;m.checkReturnIfNeeded()
        try await until("visible page read the most recent persisted revision"){m.ready && m.returnSync.phase == .idle && m.revision==r2}
        XCTAssertEqual(m.node?.id,"S04b");XCTAssertEqual(m.state?.results.count,1);XCTAssertNil(m.outputToken)
        let current=try await ws.listeningLoad();XCTAssertEqual(current?.revision,r2)
    }

    @MainActor func testRecoverableWriteRetryAfterBackgroundUnblocksWithoutPlayingOrCrediting() async throws {
        let root=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at:root,withIntermediateDirectories:false)
        addTeardownBlock {try FileManager.default.removeItem(at:root)}
        let deny=root.appendingPathComponent("deny-fixture-write")
        let ws=StudioWorkspace(support:{
            if FileManager.default.fileExists(atPath:deny.path) { throw CocoaError(.fileWriteNoPermission) }
            return root
        })
        let m=P42ListeningModel(workspace:ws);m.load()
        try await until("opened without any private data"){m.ready}
        try Data([1]).write(to:deny)
        m.playPrompt()
        try await until("original save failure"){m.failure != nil && m.pending != nil && !m.busy}
        m.leavePresentation("background");m.flagReturnCheck()
        m.visible=true;m.mounted=true;m.checkReturnIfNeeded()
        try await until("recheck deliberately waits for user's retry"){m.returnSync.phase == .needed}
        try FileManager.default.removeItem(at:deny)
        m.retry()
        try await until("retry completed, stale request closed, return revalidated"){m.ready && m.queue.isEmpty && m.state?.attempt.active==nil && m.returnSync.phase == .idle}
        let checkpoint=try await ws.listeningLoad()
        XCTAssertNotNil(checkpoint);XCTAssertNil(m.pending);XCTAssertNil(m.failure);XCTAssertFalse(m.rejectedSave)
        XCTAssertEqual(m.node?.id,"S04a");XCTAssertEqual(m.state?.attempt.receiptCount,0)
        XCTAssertTrue(m.state?.results.isEmpty==true);XCTAssertNil(m.outputToken);XCTAssertNil(m.beat)
        let s=try XCTUnwrap(m.state)
        let g=try await ws.listeningGrowth(sessionID:s.session,day:ListeningFact.day(at:Date(),timeZone:.current))
        XCTAssertEqual(g.sessionXP,0)
    }

    @MainActor func testActualRouteFreezesFeedbackBeatUntilExplicitResume() async throws {
        let m=try fixture()
        var routes=P42OutputTracker(baseline:bt)
        try await until("load"){m.ready}
        m.playPrompt();try await until("heard"){m.ready && m.state?.attempt.receiptCount==1}
        m.choose("book");try await until("feedback did finish and timer is live"){m.ready && m.beat != nil}
        let original=try XCTUnwrap(m.state?.feedback)
        routes.receive(transition(bt,secondBT)){m.systemStop("outputChanged")}
        try await until("paused gap"){m.ready && m.queue.isEmpty && m.beat==nil}
        routes.receive(transition(secondBT,speaker)){m.systemStop("outputChanged")}
        try await Task.sleep(nanoseconds:950_000_000)
        XCTAssertEqual(m.state?.feedback?.completedAttempt,original.completedAttempt)
        XCTAssertEqual(m.state?.results.count,1);XCTAssertNil(m.outputToken);XCTAssertNil(m.beat)
        m.resumeFeedback();try await until("one deliberate continuation"){m.ready && m.node?.id=="S04b" && m.state?.attempt.receiptCount==1}
        let totals=try await m.workspace.listeningGrowth(sessionID:original.session,day:ListeningFact.day(at:Date(),timeZone:.current))
        XCTAssertEqual(totals.sessionXP,5);XCTAssertEqual(m.state?.results.count,1)
    }
}
