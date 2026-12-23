import Foundation
import XCTest
@testable import EnglishStudioSpike

/// Deterministically suspend only the read dependency. State, CAS, workspace and
/// the production random entry point remain real. No sleeps are used to decide the result.
final class P42R3RandomTests:XCTestCase {
    private enum Issue:Error {case timeout}
    @MainActor private final class ReadGate {
        var waiting:CheckedContinuation<Set<String>,Never>?
        var supplied:Set<String>=[]
        func read(_ ids:Set<String>) async throws -> Set<String> {
            supplied=ids
            return await withCheckedContinuation {waiting=$0}
        }
        func finish(){waiting?.resume(returning:["S04a"]);waiting=nil}
    }
    @MainActor private func until(_ done:()->Bool) async throws {
        let end=ProcessInfo.processInfo.systemUptime+8
        while !done() {
            guard ProcessInfo.processInfo.systemUptime<end else {throw Issue.timeout}
            try await Task.sleep(nanoseconds:4_000_000)
        }
    }
    @MainActor private func loaded() async throws -> P42ListeningModel {
        let dir=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at:dir,withIntermediateDirectories:false)
        addTeardownBlock {try FileManager.default.removeItem(at:dir)}
        let m=P42ListeningModel(workspace:StudioWorkspace(support:{dir}))
        m.load();try await until{m.ready}
        m.fact("reviewMarked");try await until{m.ready && m.revision>0}
        return m
    }
    @MainActor func testLateRandomReadAfterHomeAndReturnDoesNotChangeDeckOrDatabase() async throws {
        let m=try await loaded(), gate=ReadGate()
        let before=try await m.workspace.listeningLoad(), lease=m.presentation, rev=m.revision
        let task=Task {await m.applyEntry(.random,replace:false,queryKnown:gate.read)}
        try await until{gate.waiting != nil}
        XCTAssertTrue(gate.supplied.contains("S04a"))
        m.leavePresentation("home");m.flagReturnCheck()
        m.mounted=true;m.visible=true;m.checkReturnIfNeeded();try await until{m.ready} // even after revalidation
        XCTAssertNotEqual(m.presentation,lease);XCTAssertEqual(m.revision,rev)
        gate.finish();let result=await task.value
        guard case .unavailable = result else {return XCTFail("Stale random read committed")}
        let after=try await m.workspace.listeningLoad()
        XCTAssertNotNil(before);XCTAssertEqual(after?.revision,before?.revision)
        XCTAssertEqual(after?.payload,before?.payload);XCTAssertEqual(after?.sessionID,before?.sessionID)
        XCTAssertEqual(m.state?.group,"core");XCTAssertNil(m.outputToken)
    }
    @MainActor func testCancelledRandomTaskCannotWriteOnSameLivePresentation() async throws {
        let m=try await loaded(), gate=ReadGate(), lease=m.presentation
        let before=try await m.workspace.listeningLoad()
        let task=Task {await m.applyEntry(.random,replace:false,queryKnown:gate.read)}
        try await until{gate.waiting != nil}
        task.cancel();gate.finish();let result=await task.value
        guard case .unavailable = result else{return XCTFail("Cancelled picker changed the deck")}
        let after=try await m.workspace.listeningLoad()
        XCTAssertEqual(m.presentation,lease);XCTAssertTrue(m.visible)
        XCTAssertEqual(after?.revision,before?.revision);XCTAssertEqual(after?.payload,before?.payload)
    }
    @MainActor func testInterveningSaveInvalidatesPendingRandomEvenOnSameAttempt() async throws {
        let m=try await loaded(), gate=ReadGate(), attempt=m.state?.attempt.id, revision=m.revision
        let task=Task {await m.applyEntry(.random,replace:false,queryKnown:gate.read)}
        try await until{gate.waiting != nil}
        m.fact("reviewMarked");try await until{m.ready && m.revision>revision}
        let before=try await m.workspace.listeningLoad()
        gate.finish();let result=await task.value
        guard case .unavailable = result else{return XCTFail("Stale revision accepted")}
        let after=try await m.workspace.listeningLoad()
        XCTAssertEqual(m.state?.attempt.id,attempt);XCTAssertEqual(m.state?.group,"core")
        XCTAssertEqual(after?.revision,before?.revision);XCTAssertEqual(after?.payload,before?.payload)
    }
    @MainActor func testDeckMutationQueuedBehindAudioStopCannotRunAfterLeaving() async throws {
        let m=try await loaded()
        let initial=try XCTUnwrap(m.state), node=try XCTUnwrap(m.node), token=UUID()
        m.submit {s,_ in
            s.attempt.active = .init(token:token,taskID:node.id,attempt:s.attempt.id,clipID:node.audioID,
                                     entry:"prompt",trigger:"user",requestedRate:1,source:"bundled",actualRate:1)
        }
        try await until{m.ready && m.state?.attempt.active?.token==token}
        m.changeDeck("words") // stop queues a genuine interrupt before the proposed deck switch
        XCTAssertTrue(m.busy);XCTAssertFalse(m.queue.isEmpty)
        m.leavePresentation("leavingView")
        try await until{!m.busy && m.queue.isEmpty}
        XCTAssertNil(m.failure)
        XCTAssertEqual(m.state?.session,initial.session);XCTAssertEqual(m.state?.group,"core")
        XCTAssertNil(m.state?.attempt.active)
        let ck=try await m.workspace.listeningLoad()
        let payload=try XCTUnwrap(ck?.payload)
        let saved=try JSONDecoder().decode(P42FormalState.self,from:payload)
        XCTAssertEqual(saved.session,initial.session);XCTAssertEqual(saved.group,"core")
        XCTAssertTrue(saved.results.isEmpty)
    }
}
