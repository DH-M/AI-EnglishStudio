import AVFoundation
import Foundation
import StudioDomain
import XCTest
@testable import EnglishStudioSpike

final class P42ContinuityTests: XCTestCase {
    @MainActor private func fixture() throws -> (P42ListeningModel, StudioWorkspace) {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at:root,withIntermediateDirectories:false)
        addTeardownBlock { try FileManager.default.removeItem(at:root) }
        let ws = StudioWorkspace(support:{root})
        let model = P42ListeningModel(workspace:ws); model.load()
        return (model,ws)
    }
    private enum Timed: Error { case out }
    @MainActor private func until(_ label:String, _ predicate:()->Bool) async throws {
        let end = ProcessInfo.processInfo.systemUptime + 10
        while !predicate() {
            if ProcessInfo.processInfo.systemUptime >= end { XCTFail(label); throw Timed.out }
            try await Task.sleep(nanoseconds:8_000_000)
        }
    }

    @MainActor func testCommittedActionKeepsFeedbackVisibleThenPlaysNextPromptOnce() async throws {
        let (m,_) = try fixture()
        try await until("load"){m.ready}
        m.playPrompt()
        try await until("real prompt receipt"){m.ready && m.state?.attempt.receiptCount == 1}
        m.choose("book")
        try await until("saved result, playing actual feedback"){m.ready && m.node?.id == "S04a" && m.playingEntry == "feedback" && m.playing == "playing"}
        XCTAssertEqual(m.state?.results.count,1)
        m.pauseOrResume()
        try await until("feedback pause committed"){m.ready && m.playing == "paused"}
        try await Task.sleep(nanoseconds:900_000_000)
        XCTAssertNil(m.beat); XCTAssertEqual(m.state?.feedback?.phase,.feedback)
        m.pauseOrResume()
        try await until("feedback finished and live beat started"){m.ready && m.beat != nil}
        m.stop("pause")
        try await until("remaining delay persisted"){m.ready && m.beat == nil}
        let gate = try XCTUnwrap(m.state?.feedback)
        XCTAssertEqual(gate.phase,.waiting); XCTAssertTrue((0...0.8).contains(gate.remaining))
        try await Task.sleep(nanoseconds:920_000_000)
        XCTAssertEqual(m.node?.id,"S04a"); XCTAssertEqual(m.state?.results.count,1)
        m.resumeFeedback(); m.resumeFeedback()
        try await until("new prompt physically completed"){m.ready && m.node?.id == "S04b" && m.state?.attempt.receiptCount == 1}
        XCTAssertNil(m.state?.feedback); XCTAssertFalse(try XCTUnwrap(m.state?.attempt.voluntaryReplay))
        XCTAssertEqual(m.state?.results.count,1)
        m.advanceAfterFeedback(gate,explicit:false)
        XCTAssertEqual(m.node?.id,"S04b")
    }

    @MainActor func testInterruptedSavedFeedbackRestoresSilentWithoutSecondAward() async throws {
        let (first,ws) = try fixture()
        try await until("load"){first.ready}
        first.playPrompt()
        try await until("prompt began but did not finish"){first.ready && first.state?.attempt.active?.source != nil}
        first.choose("book")
        try await until("early action committed"){first.ready && first.state?.feedback != nil}
        XCTAssertEqual(first.state?.results.first?.outcome,"earlyAction")
        XCTAssertEqual(first.state?.results.first?.attempt.receiptCount,0)
        first.visible = false; first.stop("background")
        try await until("interruption saved"){!first.busy && first.queue.isEmpty}
        let again = P42ListeningModel(workspace:ws); again.load()
        try await until("restored checkpoint"){again.ready}
        try await Task.sleep(nanoseconds:930_000_000)
        let gate = try XCTUnwrap(again.state?.feedback)
        XCTAssertNil(again.beat); XCTAssertNil(again.outputToken)
        XCTAssertEqual(again.node?.id,"S04a"); XCTAssertEqual(again.state?.results.count,1)
        again.advanceAfterFeedback(gate,explicit:true); again.advanceAfterFeedback(gate,explicit:true)
        try await until("advanced after an explicit tap"){again.ready && again.node?.id == "S04b"}
        XCTAssertEqual(again.state?.results.count,1)
        again.visible = false; again.stop("leavingView")
        try await until("settled"){!again.busy && again.queue.isEmpty}
        let g = try await ws.listeningGrowth(sessionID:gate.session, day:ListeningFact.day(at:Date(),timeZone:.current))
        XCTAssertEqual(g.sessionXP,0); XCTAssertFalse(g.badges.contains("firstFind")); XCTAssertEqual(g.dayNodeCount,0)
    }

    @MainActor func testV1ActiveCheckpointColdOpenNeverWritesOrFinishesOldAudio() async throws {
        let (_,ws) = try fixture()
        let session = UUID(), aid = UUID(), token = UUID()
        // Independent literal v1 field set: no v2 initializer or encoder.
        let json = """
        {"schema":1,"courseVersion":1,"session":"\(session)","group":"core","index":0,"positions":{},"results":[],
        "attempt":{"id":"\(aid)","receiptCount":0,"errors":0,"slowHeard":false,"normalHeard":false,
        "voluntaryReplay":false,"correctionReplay":false,"demoFinished":false,"permits":[],"help":[],"corrected":false,
        "active":{"token":"\(token)","taskID":"S04a","attempt":"\(aid)","clipID":"find-book","entry":"prompt",
        "trigger":"user","requestedRate":1,"source":"bundled","actualRate":1}}}
        """
        let prior = Data(json.utf8)
        let revision = try await ws.listeningSave(expected:0,sessionID:session,courseVersion:1,payload:prior,facts:[])
        let m = P42ListeningModel(workspace:ws); m.load()
        try await until("loaded old writing-free checkpoint"){m.ready}
        XCTAssertEqual(m.state?.session,session); XCTAssertNil(m.state?.attempt.active); XCTAssertFalse(m.canAct)
        m.visible=false; m.stop("background")
        let found = try await ws.listeningLoad(), old = try XCTUnwrap(found)
        XCTAssertEqual(old.courseVersion,1); XCTAssertEqual(old.revision,revision); XCTAssertEqual(old.payload,prior)
        m.visible=true; m.playPrompt()
        try await until("new real hearing"){m.ready && m.state?.attempt.receiptCount == 1}
        let updated = try await ws.listeningLoad()
        XCTAssertEqual(updated?.sessionID,session); XCTAssertEqual(updated?.courseVersion,3)
        XCTAssertEqual(m.state?.results.count,0)
    }

    @MainActor func testWrongDropSpeaksActualRelationAndIgnoresAmbiguousEdge() async throws {
        let (m,_) = try fixture()
        try await until("load"){m.ready}
        let c = try XCTUnwrap(m.course)
        let under = try XCTUnwrap(c.zones.first{$0.id=="under-desk"}), on = try XCTUnwrap(c.zones.first{$0.id=="on-desk"})
        let underTask = try XCTUnwrap(c.practice.first{$0.target=="book" && $0.action=="place" && $0.relation=="under"})
        for (task,wrong) in [("S05",under),(underTask.id,on)] {
            m.changeDeck("review",ids:[task],restart:true)
            try await until("entered authored drop task"){m.ready && m.node?.id==task}
            m.playPrompt()
            try await until("heard"){m.ready && m.state?.attempt.receiptCount==1}
            let layout = m.state?.positions
            m.drag("book",to:nil,other:"desk")
            try await until("edge discarded"){m.ready}
            XCTAssertNil(m.state?.attempt.pendingWrong); XCTAssertEqual(m.state?.positions,layout)
            m.drag("book",to:wrong)
            try await until("actual landing relation spoken"){
                m.ready && m.state?.attempt.active?.entry=="feedback" && m.state?.attempt.active?.clipID==c.chunk(wrong.id)?.audioID
            }
            XCTAssertEqual(m.state?.attempt.pendingWrong,"desk"); XCTAssertEqual(m.state?.positions,layout)
            XCTAssertNil(m.state?.feedback); XCTAssertTrue(m.state?.results.isEmpty==true)
            m.stop("userStop")
            try await until("stopped"){m.ready}
        }
    }

    @MainActor func testStandaloneExplorationPlaybackNeverCreatesFormalCheckpoint() async throws {
        let (_,ws) = try fixture()
        let before = UserDefaults.standard.object(forKey:"p42.formal.hasBookmark") as? Bool
        let course = try P42FormalCourse.load()
        let card = try XCTUnwrap(course.cards.first{$0.objectID == "book"})
        let clip = try XCTUnwrap(course.clip(card.wordAudioID)), bytes = try XCTUnwrap(course.bytes(for:clip))
        // These are the exact independent exposure and audio entry points used by P42FreeExploration.
        try await ws.recordRoomExploration(objectID:card.objectID,courseVersion:course.version,at:Date(),eventID:UUID())
        let voice = CourseVoice(availableVoices:{[]})
        defer { voice.stop() }
        var finished = false
        XCTAssertEqual(voice.playLine(clip.text,accent:"en-US",clip:bytes,rate:0.8,onFinished:{finished=true},onFailure:{ XCTFail("Card playback failed") }),.bundled)
        try await until("real card playback"){finished}
        let checkpoint = try await ws.listeningLoad()
        XCTAssertNil(checkpoint)
        XCTAssertEqual(UserDefaults.standard.object(forKey:"p42.formal.hasBookmark") as? Bool,before)
    }

    func testFrozenBeatMeasuresOnlyUnpausedMonotonicTime() {
        let b = P42QuietBeat(remaining:0.8,now:100)
        let left = b.remaining(at:100.3)
        XCTAssertEqual(left,0.5,accuracy:0.00001)
        let resumed = P42QuietBeat(remaining:left,now:110)
        XCTAssertNotEqual(b.ticket,resumed.ticket)
        XCTAssertEqual(resumed.remaining(at:110.2),0.3,accuracy:0.00001)
        XCTAssertEqual(resumed.remaining(at:110.6),0)
    }

    /// Measure wall seconds per *actual decoded media second* between two playhead
    /// samples. Neither preparation nor the delegate/feedback/delay is part of this interval.
    @MainActor func testRealBundledWordAndPromptPlayheadsAtBothRates() async throws {
        let course = try P42FormalCourse.load()
        let voice = CourseVoice(availableVoices:{[]})
        defer { voice.stop() }
        let words=Set(course.wordTasks.map(\.audioID))
        XCTAssertEqual(words,Set(course.cards.map(\.wordAudioID)))
        XCTAssertEqual(words.count,6); XCTAssertTrue(words.allSatisfy { course.clip($0)?.voice == "Kristin" })
        let feedbacks=Set(course.wordTasks.map(\.correctFeedbackAudioID))
        XCTAssertEqual(feedbacks.count,6); XCTAssertTrue(feedbacks.allSatisfy { course.clip($0)?.voice == "Sam" })
        let ids=Array(words.union(feedbacks)).sorted() + [try XCTUnwrap(course.core.last).audioID]
        XCTAssertEqual(Set(ids).count,13)
        var lines = [String](), placeRatios = [Double]()
        for id in ids {
            let clip = try XCTUnwrap(course.clip(id)), bytes = try XCTUnwrap(course.bytes(for:clip))
            let duration = try AVAudioPlayer(data:bytes).duration
            var ratios = [Double]()
            for rate:Float in [1,0.8] {
                var finished = false, failed = false
                let source = voice.playLine(clip.text,accent:"en-US",clip:bytes,rate:rate,onFinished:{ finished = true },onFailure:{ failed = true })
                XCTAssertEqual(source,.bundled)
                let end = ProcessInfo.processInfo.systemUptime + 8
                var first:(Double,Double)?, last:(Double,Double)?
                while !finished && !failed && ProcessInfo.processInfo.systemUptime < end {
                    let now = ProcessInfo.processInfo.systemUptime
                    if let pos = voice.currentBundledTime, pos >= duration * 0.12, pos <= duration * 0.87 {
                        if first == nil { first = (pos,now) }; last = (pos,now)
                    }
                    try await Task.sleep(nanoseconds:6_000_000)
                }
                XCTAssertTrue(finished && !failed,id)
                let a = try XCTUnwrap(first,id), b = try XCTUnwrap(last,id)
                XCTAssertGreaterThan(b.0-a.0, duration*0.30,id)
                ratios.append((b.1-a.1)/max(0.001,b.0-a.0))
            }
            let ratio = ratios[1] / ratios[0]
            lines.append("\(id): wall/media normal=\(ratios[0]) slow=\(ratios[1]) slow/normal=\(ratio)")
            XCTAssertTrue((1.09...1.45).contains(ratio),lines.last ?? id)
            placeRatios.append(ratio)
        }
        let median = placeRatios.sorted()[placeRatios.count/2]
        XCTAssertEqual(median,1.25,accuracy:0.09)
        let log = XCTAttachment(string:lines.joined(separator:"\n")); log.name = "P42-Actual-media-rate"
        log.lifetime = .keepAlways; add(log)
    }
}
