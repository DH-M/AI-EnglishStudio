#if canImport(Combine)
import Foundation
import XCTest
@testable import CourseAssistantKit

// A deliberately uncooperative local I/O adapter and transport: tests may deliver old
// callbacks AFTER cancellation. No production microphone, credentials, HTTP or device route.
@MainActor private final class VoiceIOFixture12: CourseVoiceIO12 {
    typealias Read = @MainActor (VoiceInput12) -> Void
    var reads:[Read]=[], authCount=0, finishes=0, stops=0, authError:VoiceProblem12?
    var pendingAuthorization:(() -> Void)?, delayAuthorization=false
    var speech:[String]=[], starts:[@MainActor ()->Void]=[], dones:[@MainActor (Bool)->Void]=[]
    func authorize(locale:String,stillAllowed:@escaping @MainActor ()->Bool) async throws {
        authCount += 1
        if delayAuthorization {
            await withCheckedContinuation { (c:CheckedContinuation<Void,Never>) in pendingAuthorization={ c.resume() } }
        }
        guard stillAllowed() else { throw VoiceProblem12.cancelled }
        if let authError { throw authError }
    }
    func listen(locale:String,receive:@escaping Read) throws { reads.append(receive) }
    func finishInput() { finishes += 1 }
    func speak(_ text:String,locale:String,started:@escaping @MainActor ()->Void,
               finished:@escaping @MainActor (Bool)->Void) throws {
        speech.append(text); starts.append(started); dones.append(finished)
    }
    var offlinePracticeQuiescent = true
    func stop() { stops += 1 }
}
@MainActor private final class VoiceWire12: AI08TextProvider {
    struct Call {
        let binding:AI08ProviderBinding, messages:[AI08ProviderMessage]
        let text:@MainActor (String)->Void
        let done:CheckedContinuation<Void,Error>
    }
    var calls:[Call]=[]
    func stream(binding:AI08ProviderBinding,messages:[AI08ProviderMessage],
                onText:@escaping @MainActor (String)->Void) async throws {
        try await withCheckedThrowingContinuation { continuation in
            calls.append(Call(binding:binding,messages:messages,text:onText,done:continuation))
        }
    }
    func complete(_ index:Int,_ reply:String) { calls[index].text(reply); calls[index].done.resume() }
}
@MainActor private final class VoiceFixture12 {
    final class Timer {
        var delay:Double?, fires:[@MainActor ()->Void]=[]
    }
    final class Bind {
        var picked=AI08ProviderBinding(configID:UUID(),providerID:"test",modelID:"locked",credentialRef:UUID(),revision:1)
    }
    let io=VoiceIOFixture12(), wire=VoiceWire12(), timer=Timer(), binding=Bind()
    let host:AI08HostFixture, engine:AI08SessionEngine, voice:CourseVoice12
    init(_ exercise:AI08HostFixture.Exercise = .explore, consent:Bool = true) {
        let h=AI08HostFixture(exercise)
        host=h; h.enabled=true; h.hasConfiguration=true
        let b=binding
        let e=AI08SessionEngine(provider:wire,availability:{ h.availability },valid:{ $0==b.picked })
        engine=e
        let t=timer
        voice=CourseVoice12(engine:e,selection:{b.picked},available:{h.availability},io:io,
            scheduleQuiet:{ seconds, fire in t.delay=seconds;t.fires.append(fire);return nil })
        XCTAssertTrue(e.openCourse(h,from:.floating,token:h.token,reference:h.reference,currentToken:{h.token}))
        e.setSendingConsent(consent)
    }
    func until(_ isReady:()->Bool,file:StaticString=#filePath,line:UInt=#line) async {
        let clock=ContinuousClock(), until=clock.now.advanced(by:.seconds(4))
        while !isReady() && clock.now<until { await Task.yield() }
        XCTAssertTrue(isReady(),file:file,line:line)
    }
    func start() async throws -> VoiceIOFixture12.Read {
        let count=io.reads.count; voice.startVoice(); await until { self.io.reads.count==count+1 }
        return try XCTUnwrap(io.reads.last)
    }
    func submit(_ text:String,using read:VoiceIOFixture12.Read) {
        read(.voiceActivity); read(.partial(text)); voice.finishTurn(); read(.final(text,confident:true))
    }
}

@MainActor final class CourseVoice12Tests: XCTestCase {
    func testRoomPermissionRequiresRetapAndCancellationInvalidatesAuthorization() async throws {
        let f = VoiceFixture12(), io = f.io
        var first = true, events = [RoomVoiceEvent]()
        let device = RoomVoiceDevice(io: io, needsPrompt: { first })
        func start() {
            device.start(locale: "en-US", silence: 5, allowed: { true }) { events.append($0) }
        }
        start()
        await f.until { events.last == .authorized }
        XCTAssertEqual(events, [.authorizing, .authorized])
        XCTAssertTrue(io.reads.isEmpty)
        first = false
        io.delayAuthorization = true
        start()
        await f.until { io.pendingAuthorization != nil }
        XCTAssertTrue(device.stop())
        io.pendingAuthorization?()
        io.delayAuthorization = false
        for issue in [VoiceProblem12.microphone, .speechPermission, .locale] {
            io.authError = issue
            start()
            await f.until { events.last == .failed(issue.caption) }
        }
        XCTAssertTrue(io.reads.isEmpty)
        io.authError = nil
        start()
        await f.until { io.reads.count == 1 }
        XCTAssertEqual(events.last, .listening)
        device.stop()
    }

    func testRoomEarlySegmentsManualWaitSilenceAndDuplicateFinal() async throws {
        let f = VoiceFixture12(), io = f.io
        var events = [RoomVoiceEvent](), ticks = [(Int, RoomVoiceDevice.Wake)]()
        let device = RoomVoiceDevice(io: io, needsPrompt: { false }, schedule: { delay, wake in
            ticks.append((delay, wake)); return nil
        })
        device.start(locale: "en-US", silence: nil, allowed: { true }) { events.append($0) }
        await f.until { io.reads.count == 1 }
        let a = try XCTUnwrap(io.reads.first)
        a(.voiceActivity)
        a(.final("I see", confident: true))
        XCTAssertEqual(ticks.map { $0.0 }, [55])
        XCTAssertEqual(io.reads.count, 2)
        let b = try XCTUnwrap(io.reads.last)
        a(.failure(.lost))
        for tick in ticks where tick.0 <= 8 { tick.1() }
        XCTAssertEqual(events.last, .listening)
        b(.voiceActivity)
        b(.partial("a cup"))
        XCTAssertEqual(events.last, .partial("I see a cup"))
        device.finish()
        device.finish()
        XCTAssertEqual(io.finishes, 1)
        XCTAssertEqual(events.last, .finishing)
        b(.final("a cup", confident: true))
        b(.final("wrong", confident: true))
        XCTAssertEqual(events.last, .final("I see a cup", confident: true))

        device.start(locale: "en-US", silence: 5, allowed: { true }) { events.append($0) }
        await f.until { io.reads.count == 3 }
        let c = try XCTUnwrap(io.reads.last)
        c(.voiceActivity)
        c(.partial("And"))
        let stale = try XCTUnwrap(ticks.last)
        XCTAssertEqual(stale.0, 5)
        c(.voiceActivity)
        stale.1()
        XCTAssertEqual(io.finishes, 1)
        c(.final("And my book", confident: true))
        XCTAssertEqual(io.reads.count, 4)
        try XCTUnwrap(ticks.last).1()
        XCTAssertEqual(events.last, .final("And my book", confident: true))
        XCTAssertEqual(events.filter { if case .final = $0 { return true }; return false }.count, 2)
    }

    func testRoomNoSpeechTimeoutLowConfidenceAndStalePlayback() async throws {
        let f = VoiceFixture12(), io = f.io
        var events = [RoomVoiceEvent](), ticks = [(Int, RoomVoiceDevice.Wake)]()
        let device = RoomVoiceDevice(io: io, needsPrompt: { false }, schedule: { delay, wake in
            ticks.append((delay, wake)); return nil
        })
        device.start(locale: "en-US", silence: 5, allowed: { true }) { events.append($0) }
        await f.until { io.reads.count == 1 }
        let a = try XCTUnwrap(io.reads.first)
        for tick in ticks where tick.0 <= 20 { tick.1() }
        XCTAssertEqual(events.last, .listening)
        a(.voiceActivity)
        a(.partial("I see"))
        try XCTUnwrap(ticks.first).1()
        a(.final("I see", confident: true))
        XCTAssertFalse(events.contains(.final("I see", confident: true)))
        device.start(locale: "zh-CN", silence: nil, allowed: { true }) { events.append($0) }
        await f.until { io.reads.count == 2 }
        let b = try XCTUnwrap(io.reads.last)
        b(.voiceActivity)
        device.finish()
        b(.final("书桌", confident: false))
        XCTAssertEqual(events.last, .final("书桌", confident: false))

        var starts = 0, receipts = [Bool]()
        device.speak("用 desk 表示书桌", started: { starts += 1 }, finished: { receipts.append($0) })
        try XCTUnwrap(io.starts.last)()
        try XCTUnwrap(io.dones.last)(true)
        XCTAssertEqual(io.speech.last, "desk ")
        let cancelled = try XCTUnwrap(io.dones.last)
        device.stop()
        cancelled(true)
        XCTAssertEqual(starts, 1)
        XCTAssertTrue(receipts.isEmpty)
        device.speak("A cup.", started: { starts += 1 }, finished: { receipts.append($0) })
        try XCTUnwrap(io.dones.last)(true)
        XCTAssertEqual(receipts, [false], "Completion without a corresponding start must not reopen input")
    }

    func testOfflinePracticePendingPermissionCannotStartOrAutoRebind() async throws {
        let f=VoiceFixture12(),v=f.voice,owner=UUID()
        f.io.delayAuthorization=true;v.startVoice()
        await f.until { f.io.pendingAuthorization != nil }
        let session=try XCTUnwrap(v.conversationID)
        XCTAssertTrue(v.pauseForOfflinePractice(owner))
        f.io.pendingAuthorization?();f.io.pendingAuthorization=nil
        v.setCourseAudio(true);v.setCourseAudio(false)
        v.setRecordingBusy(true);v.setRecordingBusy(false)
        v.setForeground(false);v.setForeground(true)
        v.contextWillChange();v.contextDidChange();v.startVoice()
        for _ in 0..<8 {await Task.yield()}
        XCTAssertEqual(f.io.authCount,1)
        XCTAssertEqual(f.io.reads.count,0);XCTAssertTrue(f.wire.calls.isEmpty)
        XCTAssertEqual(v.conversationID,session)
        v.releaseOfflinePractice(owner);v.contextDidChange()
        for _ in 0..<8 {await Task.yield()}
        XCTAssertEqual(f.io.reads.count,0)
        f.io.delayAuthorization=false
        v.resumeVoice();await f.until { f.io.reads.count==1 }
    }

    func testOfflinePracticeRequiresRealStopReceiptAndIgnoresLateVoice() async throws {
        let f=VoiceFixture12(),v=f.voice,owner=UUID()
        let read=try await f.start(),session=try XCTUnwrap(v.conversationID)
        f.io.offlinePracticeQuiescent=false
        XCTAssertFalse(v.pauseForOfflinePractice(owner))
        XCTAssertFalse(v.pauseForOfflinePractice(UUID()))
        read(.partial("old"));read(.final("old",confident:true));v.finishTurn()
        XCTAssertTrue(f.wire.calls.isEmpty)
        f.io.offlinePracticeQuiescent=true
        XCTAssertTrue(v.pauseForOfflinePractice(owner))
        v.releaseOfflinePractice(UUID());v.startVoice()
        XCTAssertEqual(f.io.reads.count,1)
        v.releaseOfflinePractice(owner)
        v.setRecordingBusy(true);v.setRecordingBusy(false)
        for _ in 0..<8 {await Task.yield()}
        XCTAssertEqual(v.conversationID,session);XCTAssertEqual(f.io.reads.count,1)
        v.resumeVoice();await f.until { f.io.reads.count==2 }
        // Enter again when the learner had already paused the original teacher.
        v.pause();let before=f.io.authCount
        XCTAssertTrue(v.pauseForOfflinePractice(owner));v.releaseOfflinePractice(owner)
        v.setForeground(false);v.setForeground(true);v.contextWillChange();v.contextDidChange()
        for _ in 0..<8 {await Task.yield()}
        XCTAssertEqual(f.io.authCount,before);XCTAssertEqual(f.io.reads.count,2)
        XCTAssertEqual(v.conversationID,session);XCTAssertTrue(f.wire.calls.isEmpty)
    }

    func testOfflinePracticeCancelsReplyAndSpeechWithoutEndingConversation() async throws {
        let f=VoiceFixture12(),v=f.voice,owner=UUID()
        let read=try await f.start(); f.submit("What is this?",using:read)
        await f.until {f.wire.calls.count==1}
        let session=try XCTUnwrap(v.conversationID)
        XCTAssertTrue(v.pauseForOfflinePractice(owner))
        f.wire.complete(0,"late")
        for _ in 0..<12 {await Task.yield()}
        XCTAssertTrue(f.io.speech.isEmpty);XCTAssertEqual(f.io.reads.count,1)
        XCTAssertEqual(v.conversationID,session)
        v.releaseOfflinePractice(owner)
        for _ in 0..<8 {await Task.yield()}
        XCTAssertEqual(f.io.reads.count,1)
        v.resumeVoice();await f.until {f.io.reads.count==2}
        f.submit("Next?",using:try XCTUnwrap(f.io.reads.last));await f.until {f.wire.calls.count==2}
        f.wire.complete(1,"answer");await f.until {!f.io.dones.isEmpty}
        try XCTUnwrap(f.io.starts.last)()
        XCTAssertTrue(v.pauseForOfflinePractice(owner))
        try XCTUnwrap(f.io.dones.last)(true);v.setCourseAudio(true);v.setCourseAudio(false)
        try? await Task.sleep(nanoseconds:350_000_000)
        XCTAssertEqual(f.io.reads.count,2);XCTAssertEqual(v.conversationID,session)
        v.releaseOfflinePractice(owner)
    }

    func testTwoHandsFreeTurnsWaitForCompletedReplyThenSpeechFinishBeforeMicRearms() async throws {
        let f=VoiceFixture12(), v=f.voice
        let r=try await f.start(); let id=try XCTUnwrap(v.conversationID)
        r(.voiceActivity);r(.partial("Why on?"))
        let tick=try XCTUnwrap(f.timer.fires.last);tick()
        XCTAssertEqual(f.io.finishes,1);XCTAssertTrue(f.wire.calls.isEmpty)
        r(.final("Why on?",confident:true));await f.until { f.wire.calls.count==1 }
        f.wire.calls[0].text("First")
        XCTAssertTrue(f.io.speech.isEmpty);XCTAssertEqual(f.io.reads.count,1)
        f.wire.complete(0," answer");await f.until { f.io.speech.count==1 }
        XCTAssertEqual(f.io.speech,["First answer"]);XCTAssertEqual(v.phase,.requesting)
        f.io.starts[0]();XCTAssertEqual(v.phase,.speaking);XCTAssertEqual(f.io.reads.count,1)
        f.io.dones[0](true);await f.until { f.io.reads.count==2 }
        XCTAssertEqual(v.phase,.listening);XCTAssertEqual(v.conversationID,id);XCTAssertEqual(f.io.authCount,1)
        // No per-round tap: the same virtual quiet clock drives the second turn too.
        let next=try XCTUnwrap(f.io.reads.last);next(.voiceActivity);next(.partial("another example"))
        try XCTUnwrap(f.timer.fires.last)();next(.final("another example",confident:true))
        await f.until { f.wire.calls.count==2 }
        XCTAssertEqual(f.wire.calls[1].binding,f.wire.calls[0].binding)
        f.wire.complete(1,"Example");await f.until {f.io.speech.count==2}; v.end()
        f.io.dones[1](true);XCTAssertEqual(f.io.reads.count,2)
    }
    func testEarlySystemFinalPreservesThinkingPauseAndAppendsFollowingSegment() async throws {
        let f=VoiceFixture12();f.voice.pauseSeconds=12
        let r=try await f.start();r(.voiceActivity);r(.final("why is",confident:true))
        XCTAssertEqual(f.io.reads.count,2);XCTAssertTrue(f.wire.calls.isEmpty)
        XCTAssertEqual(f.timer.delay,12);let preceding=try XCTUnwrap(f.timer.fires.last)
        let r2=try XCTUnwrap(f.io.reads.last);r2(.voiceActivity);r2(.partial("it on"))
        preceding();XCTAssertEqual(f.io.finishes,0,"old quiet deadline must not cut off a newer segment")
        try XCTUnwrap(f.timer.fires.last)();r2(.final("it on",confident:true))
        await f.until {f.wire.calls.count==1}
        XCTAssertTrue(f.wire.calls[0].messages.last?.content.hasPrefix("why is it on")==true)
        f.wire.complete(0,"ok");f.voice.end()
    }
    func testNoisePartialAndLowConfidenceNeverSendOrSilentlyEnd() async throws {
        let f=VoiceFixture12();let r=try await f.start()
        r(.partial("你先退下"));XCTAssertEqual(f.voice.phase,.listening)
        f.voice.finishTurn();r(.final("你先退下",confident:true))
        XCTAssertEqual(f.voice.phase,.failed);XCTAssertTrue(f.wire.calls.isEmpty)
        let retry=try await f.start();retry(.voiceActivity);f.voice.finishTurn();retry(.final("你先退下",confident:false))
        XCTAssertNotNil(f.voice.conversationID);XCTAssertEqual(f.voice.transcript,"你先退下")
        retry(.final("late",confident:true));XCTAssertTrue(f.wire.calls.isEmpty);f.voice.end()
    }
    func testClearExitStopsOnceAndDiscussionOfCommandIsAnOrdinaryQuestion() async throws {
        let f=VoiceFixture12();let r=try await f.start()
        f.submit("这句话里的退下怎么翻译",using:r);await f.until {f.wire.calls.count==1}
        XCTAssertTrue(f.wire.calls[0].messages.last!.content.contains("退下怎么翻译"))
        f.wire.complete(0,"An explanation");await f.until {f.io.speech.count==1}
        f.io.dones[0](true);await f.until {f.io.reads.count==2};let r2=try XCTUnwrap(f.io.reads.last)
        f.submit("好，明白了，你先退下。",using:r2);f.voice.end()
        XCTAssertEqual(f.voice.phase,.ended);XCTAssertNil(f.voice.conversationID);XCTAssertNil(f.engine.sessionID)
        r2(.voiceActivity);r2(.final("late",confident:true));XCTAssertEqual(f.io.reads.count,2);XCTAssertEqual(f.wire.calls.count,1)
    }
    func testWaitAndAmbiguousExitStayLocalUntilExplicitContinueOrEnd() async throws {
        let f=VoiceFixture12();let r=try await f.start();f.submit("等一下，让我想想",using:r)
        XCTAssertEqual(f.voice.phase,.paused);XCTAssertNotNil(f.voice.conversationID)
        let resumed=try await f.start();f.submit("先这样",using:resumed);XCTAssertEqual(f.voice.phase,.confirming)
        XCTAssertEqual(f.wire.calls.count,0);XCTAssertEqual(f.io.reads.count,2);f.voice.end()
    }
    func testCoursePlaybackAndRecordingHaveIndependentPriorityAndRejectCapturedAudio() async throws {
        let f=VoiceFixture12();let r=try await f.start();r(.voiceActivity);r(.partial("previous"))
        f.voice.setCourseAudio(true);f.voice.setRecordingBusy(true)
        r(.final("Sam demo",confident:true));f.voice.setCourseAudio(false)
        XCTAssertEqual(f.voice.phase,.paused);XCTAssertEqual(f.io.reads.count,1)
        f.voice.setRecordingBusy(false);await f.until {f.io.reads.count==2}
        XCTAssertTrue(f.wire.calls.isEmpty);XCTAssertTrue(f.voice.transcript.isEmpty)
        f.voice.setCourseAudio(true);f.voice.pause();f.voice.setCourseAudio(false)
        await Task.yield();XCTAssertEqual(f.io.reads.count,2)
        _=try await f.start();f.voice.setCourseAudio(true);f.voice.interrupt()
        f.voice.setCourseAudio(false);await Task.yield()
        XCTAssertEqual(f.io.reads.count,3,"ending a course blocker cannot restore consent after an interruption")
        f.voice.end()
    }
    func testNoGrantNoDevicePermissionAndLatePermissionCannotStartAfterBackground() async throws {
        let f=VoiceFixture12(consent:false);f.voice.startVoice()
        XCTAssertEqual(f.io.authCount,0);XCTAssertTrue(f.io.reads.isEmpty)
        f.engine.setSendingConsent(true);f.io.delayAuthorization=true;f.voice.startVoice()
        await f.until {f.io.pendingAuthorization != nil}
        f.voice.setForeground(false);let release=try XCTUnwrap(f.io.pendingAuthorization);release()
        f.voice.setForeground(true);await Task.yield();XCTAssertTrue(f.io.reads.isEmpty)
        XCTAssertEqual(f.voice.phase,.paused);XCTAssertTrue(f.wire.calls.isEmpty);f.voice.end()
    }
    func testPermissionDeniedLeavesDeviceSilentAndTextStillUsesOriginalEngine() async throws {
        let f=VoiceFixture12();f.io.authError = .speechPermission
        f.voice.startVoice();await f.until {f.voice.phase == .failed}
        XCTAssertEqual(f.voice.mode,.text);XCTAssertTrue(f.io.reads.isEmpty)
        f.voice.sendText("plain question");await f.until {f.wire.calls.count==1}
        f.wire.complete(0,"plain answer");await f.until {f.voice.phase == .paused}
        XCTAssertTrue(f.io.speech.isEmpty);XCTAssertEqual(f.engine.visibleExchanges.last?.answer,"plain answer")
        f.voice.end()
    }
    func testModeSwitchAndCancelIgnoreStaleSpeechAndLateProviderCompletion() async throws {
        let f=VoiceFixture12();let r=try await f.start();f.submit("first",using:r)
        await f.until {f.wire.calls.count==1};let id=f.voice.conversationID
        f.voice.switchToText();f.wire.complete(0,"late content");await Task.yield()
        XCTAssertEqual(f.voice.mode,.text);XCTAssertEqual(f.voice.conversationID,id)
        XCTAssertTrue(f.io.speech.isEmpty);XCTAssertTrue(f.engine.visibleExchanges.isEmpty)
        f.voice.sendText("current");await f.until {f.wire.calls.count==2};f.wire.complete(1,"current answer")
        await f.until {f.voice.phase == .paused};f.voice.resumeVoice()
        await f.until {f.io.reads.count==2};let now=try XCTUnwrap(f.io.reads.last)
        f.voice.cancelTurn();now(.voiceActivity);now(.final("previous audio",confident:true))
        XCTAssertEqual(f.wire.calls.count,2);f.voice.end()
    }
    func testRestrictedStrategyReadSwitchAndLateCancellation() async throws {
        let f=VoiceFixture12(.s08), v=f.voice
        XCTAssertFalse(f.engine.allowsFreeText)
        v.startVoice(); XCTAssertEqual(f.io.authCount,0)
        v.readTextAloud=true; v.sendStudyStrategy(); v.sendStudyStrategy()
        await f.until {f.wire.calls.count==1}
        XCTAssertEqual(f.wire.calls[0].messages,[.init(role:.user,content:CourseOutboundPolicyV1.strategyQuestion)])
        XCTAssertTrue(f.io.speech.isEmpty)
        f.wire.complete(0,"**Practice** slowly.")
        await f.until {f.io.speech.count==1}
        XCTAssertEqual(f.io.speech,["Practice slowly."])
        f.io.starts[0]();XCTAssertEqual(v.phase,.speaking);f.io.dones[0](true)
        v.readTextAloud=false; v.sendStudyStrategy()
        await f.until {f.wire.calls.count==2}
        f.wire.complete(1,"silent");await f.until {v.phase == .paused}
        XCTAssertEqual(f.io.speech.count,1)
        v.readTextAloud=true;v.sendStudyStrategy()
        await f.until {f.wire.calls.count==3}
        v.cancelTurn(); f.wire.complete(2,"late")
        await Task.yield()
        XCTAssertEqual(f.io.speech.count,1);XCTAssertEqual(f.engine.visibleExchanges.count,2)
        XCTAssertTrue(f.io.reads.isEmpty);v.end()
    }
    func testLocalLanguageFailureKeepsTextAvailable() async throws {
        let f=VoiceFixture12()
        f.io.authError = .microphone; f.voice.startVoice()
        await f.until {f.voice.phase == .failed}
        XCTAssertTrue(f.voice.statusText.contains("麦克风"))
        f.io.authError = .locale; f.voice.startVoice()
        await f.until {f.voice.phase == .failed}
        XCTAssertTrue(f.voice.statusText.contains("换语言"))
        XCTAssertTrue(f.io.reads.isEmpty);XCTAssertTrue(f.wire.calls.isEmpty)
        f.voice.sendText("中文 and English")
        await f.until {f.wire.calls.count==1}
        f.wire.complete(0,"ok");await f.until {f.voice.phase == .paused}
        f.voice.end()
        XCTAssertTrue(f.engine.endDetail.contains("未开启提炼"))
    }
    func testMissingReferenceAndRestrictedPageCannotReuseOldAnswerOrLateSpeech() async throws {
        let f=VoiceFixture12();let r=try await f.start()
        f.engine.removeReference();r(.voiceActivity);r(.final("reference changed",confident:true))
        f.voice.sendText("解释这句话");f.voice.sendText("这里呢？");XCTAssertTrue(f.wire.calls.isEmpty)
        f.voice.sendText("new question");await f.until {f.wire.calls.count==1}
        XCTAssertEqual(f.wire.calls[0].messages,[.init(role:.user,content:"new question")])
        f.wire.complete(0,"sensitive old answer");await f.until {f.voice.phase == .paused}
        f.voice.contextWillChange();f.engine.pageChanged();f.host.move(to:.s08)
        XCTAssertTrue(f.engine.openCourse(f.host,from:.floating,token:f.host.token,reference:f.host.reference,currentToken:{f.host.token}))
        f.voice.contextDidChange();f.voice.sendText("what is the answer?")
        XCTAssertEqual(f.wire.calls.count,1);XCTAssertTrue(f.engine.visibleExchanges.isEmpty);f.voice.end()
    }
    func testApprovedHumanContextMatchesPreviewAndCannotLeakIDsAfterWithdrawalOrRestriction() async throws {
        let f=VoiceFixture12(), e=f.engine
        func bind(_ r:CourseReferenceV1) {
            e.pageChanged()
            XCTAssertTrue(e.openCourse(f.host,from:.selection,token:f.host.token,reference:r,currentToken:{f.host.token}))
            e.setSendingConsent(true)
        }
        let ref=CourseReferenceV1(token:f.host.token,courseID:"my-room-listening",courseVersion:"secret-version",
            sceneID:"internal-scene",mode:.exploration,phase:.exploration,objectID:"hidden-object",
            displayTitle:"sensitive display title",visibleText:"On the desk.",helpPolicy:.visibleOnly)
        bind(ref); XCTAssertEqual(e.previewContext12,"My Room · 自由探索");XCTAssertFalse(e.contextConsent12)
        f.voice.sendText("before");await f.until { f.wire.calls.count==1 }
        XCTAssertFalse(f.wire.calls[0].messages.last!.content.contains("My Room"))
        f.wire.complete(0,"ok");await f.until {f.voice.phase == .paused}
        e.setContextConsent12(true);XCTAssertTrue(e.contextConsent12)
        f.voice.sendText("after");await f.until {f.wire.calls.count==2}
        let sent=try XCTUnwrap(f.wire.calls[1].messages.last?.content)
        XCTAssertEqual(sent,"after\n\n已同意发送的场景：My Room · 自由探索\n\n已选择的可见引用：\nOn the desk.")
        for forbidden in ["internal-scene","hidden-object","sensitive display title","secret-version","my-room-listening"] {
            XCTAssertFalse(sent.contains(forbidden))
        }
        f.wire.complete(1,"reply echoes My Room");await f.until {f.voice.phase == .paused}
        e.setContextConsent12(false);f.voice.sendText("after removal");await f.until {f.wire.calls.count==3}
        XCTAssertEqual(f.wire.calls[2].messages.count,1)
        XCTAssertFalse(f.wire.calls[2].messages.last!.content.contains("My Room"))
        f.wire.complete(2,"done");await f.until {f.voice.phase == .paused}
        e.setContextConsent12(true);e.removeReference();XCTAssertNil(e.previewContext12);XCTAssertFalse(e.contextConsent12)
        f.host.move(to:.listen);bind(f.host.reference);e.setContextConsent12(true);XCTAssertNil(e.previewContext12)
        e.send(.studyStrategy,using:f.binding.picked);await f.until {f.wire.calls.count==4}
        XCTAssertEqual(f.wire.calls[3].messages,[.init(role:.user,content:CourseOutboundPolicyV1.strategyQuestion)])
        f.wire.complete(3,"generic");f.voice.end()
    }
    func testRevokingModelOrSendingConsentNeverAllowsAutoResume() async throws {
        let f=VoiceFixture12();let r=try await f.start()
        f.engine.setSendingConsent(false);r(.voiceActivity);r(.final("late",confident:true));XCTAssertTrue(f.wire.calls.isEmpty)
        f.engine.setSendingConsent(true);_=try await f.start();f.voice.setCourseAudio(true)
        f.binding.picked = .init(configID:UUID(),providerID:"other",modelID:"other",credentialRef:UUID(),revision:1)
        f.voice.setCourseAudio(false);await Task.yield();XCTAssertEqual(f.io.reads.count,2)
        XCTAssertTrue(f.wire.calls.isEmpty);f.voice.end()
    }
    func testSynthesisCancellationAndAudioInterruptionRequireExplicitRecovery() async throws {
        let f=VoiceFixture12();let r=try await f.start();f.submit("q",using:r)
        await f.until {f.wire.calls.count==1};f.wire.complete(0,"reply");await f.until {f.io.speech.count==1}
        f.io.starts[0]();f.voice.interrupt();f.io.dones[0](true);XCTAssertEqual(f.io.reads.count,1)
        XCTAssertEqual(f.voice.phase,.paused);let again=try await f.start();f.submit("q2",using:again)
        await f.until {f.wire.calls.count==2};f.wire.complete(1,"reply2");await f.until {f.io.speech.count==2}
        f.io.dones[1](false);XCTAssertEqual(f.voice.phase,.failed);XCTAssertEqual(f.io.reads.count,2)
        f.voice.end()
    }
}
#endif
