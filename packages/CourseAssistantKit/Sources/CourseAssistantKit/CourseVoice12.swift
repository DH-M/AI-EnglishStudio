#if canImport(Combine)
import Foundation
import Combine

/// One coordinator per real course runtime. The UI's compact/expanded/orb state is NOT
/// stored here: changing layout must not stop the microphone, submit a turn or extract.
@MainActor public final class CourseVoice12: ObservableObject {
    @Published public private(set) var phase: CourseVoicePhase12 = .idle
    @Published public private(set) var mode: CourseInputMode12 = .text
    @Published public private(set) var statusText = "点一下提问"
    @Published public private(set) var transcript = ""
    @Published public var localeID = "zh-CN" {
        didSet { if localeID != oldValue && wantsVoice { pause() } }
    }
    @Published public var pauseSeconds: Double = 5 // provisional learner preference, not a device claim
    @Published public var readTextAloud = false {
        didSet {
            if !readTextAloud && mode == .text && awaitingSpeech {
                invalidate(); mark(.paused, "朗读已关闭，可继续打字。")
            }
        }
    }
    public private(set) var conversationID: UUID?
    private let engine: AI08SessionEngine
    private let selection: () -> AI08ProviderBinding?
    private let available: () -> AssistantAvailability
    private let io: CourseVoiceIO12
    typealias QuietSchedule = @MainActor (Double, @escaping @MainActor () -> Void) -> Task<Void,Never>?
    private let scheduleQuiet: QuietSchedule
    private var quietGeneration=UUID(), engineSession: UUID?
    private var observed: AnyCancellable?
    private var lease = UUID(), segment = UUID()
    private var questionID: UUID?, requestedInVoice = false
    private var selected: AI08ProviderBinding?, scope: HostContextToken?, citation: CourseReferenceV1?, included = false, contextGranted = false
    private var authorized = false, wantsVoice = false, foreground = true, courseAudio = false, recording = false, moving = false
    private var quiet: Task<Void, Never>?, watchdog: Task<Void, Never>?, permission: Task<Void, Never>?
    private var stable = "", interim = "", segmentHadActivity = false, finalRequested = false, segments = 0
    private var awaitingSpeech = false
    private var offlinePracticeOwner: UUID?
    private var blocked: Bool { offlinePracticeOwner != nil || courseAudio || recording || !foreground || moving }

    /// First clear every re-arm permission, then stop the physical adapters and
    /// revoke pending turns. Returning true requires a quiescent device receipt.
    public func pauseForOfflinePractice(_ owner:UUID) -> Bool {
        guard offlinePracticeOwner == nil || offlinePracticeOwner == owner else { return false }
        offlinePracticeOwner=owner; wantsVoice=false; authorized=false
        permissionInterrupted=false
        invalidate(clearDraft:true)
        if engine.isReceiving { engine.stop() }
        mark(.paused,"老师收音已暂停。回原页后点“继续说”才会恢复。")
        return io.offlinePracticeQuiescent && !engine.isReceiving
    }
    public func releaseOfflinePractice(_ owner:UUID) {
        guard offlinePracticeOwner == owner else { return }
        offlinePracticeOwner=nil
        // Deliberately do not restoreIfAllowed or end/extract the conversation.
    }

    #if os(iOS)
    public convenience init(runtime: AI08CourseRuntime) {
        self.init(engine: runtime.engine, selection: { runtime.selection() },
                  available: { runtime.availability }, io: DeviceCourseVoiceIO12())
        (io as? DeviceCourseVoiceIO12)?.authorizationStage = { [weak self] stage in
            guard self?.phase == .authorizing else {return}
            self?.mark(.authorizing,stage)
        }
        (io as? DeviceCourseVoiceIO12)?.onInterruption = { [weak self] in self?.interrupt() }
    }
    #endif
    init(engine: AI08SessionEngine, selection: @escaping () -> AI08ProviderBinding?,
         available: @escaping () -> AssistantAvailability, io: CourseVoiceIO12,
         scheduleQuiet: @escaping QuietSchedule = { seconds, fire in
             Task { @MainActor in
                 do { try await Task.sleep(nanoseconds:UInt64(seconds * 1_000_000_000)) } catch { return }
                 fire()
             }
         }) {
        self.scheduleQuiet=scheduleQuiet; self.engine = engine; self.selection = selection; self.available = available; self.io = io
        observed = engine.objectWillChange.sink { [weak self] _ in
            Task { @MainActor in self?.engineChanged() } // objectWillChange precedes the mutation
        }
    }
    private func mark(_ value: CourseVoicePhase12, _ caption: String) {
        #if DEBUG
        lastStartupEvent = value.rawValue
        #endif
        if phase != value { phase = value }
        if statusText != caption { statusText = caption }
    }
    private func invalidate(stopRequest: Bool = true, clearDraft: Bool = false) {
        lease = UUID(); segment = UUID(); quiet?.cancel(); watchdog?.cancel(); permission?.cancel()
        quiet=nil; watchdog=nil; permission=nil
        let ours=questionID; questionID=nil; awaitingSpeech=false; io.stop()
        if stopRequest, let ours, engine.currentRequestID12 == ours { engine.stop() }
        interim=""; stable=""; finalRequested=false; segments=0; segmentHadActivity=false
        if clearDraft { transcript="" }
    }
    private func pin() -> Bool {
        guard !blocked, engine.hasLivePresentation, engine.sendingConsent, available() == .ready,
              !engine.isEnding, let b=selection(), engine.binding == nil || engine.binding == b else { return false }
        selected=b; scope=engine.leaseToken12; citation=engine.reference; included=engine.includesReference; contextGranted=engine.contextConsent12
        return true
    }
    private var stillAllowed: Bool {
        !blocked && engine.hasLivePresentation && engine.sendingConsent && !engine.isEnding &&
        available() == .ready && selected != nil && selection() == selected && engine.leaseToken12 == scope &&
        engine.reference == citation && engine.includesReference == included && engine.contextConsent12 == contextGranted &&
        (engine.binding == nil || engine.binding == selected)
    }
    private func suspend(_ caption:String, failed:Bool = false, preserveIntent:Bool = false) {
        invalidate(); if !preserveIntent { wantsVoice=false }
        mark(failed ? .failed : .paused, caption)
    }
    #if DEBUG
    // In-memory test diagnostics only. No transcripts, requests or identifiers.
    private(set) var lastStartupEvent = "idle"
    #endif
    private var permissionInterrupted = false
    public func permissionSheetInactive() {
        if phase == .authorizing { permissionInterrupted = true }
    }
    public func startVoice() {
        guard offlinePracticeOwner == nil else { return }
        guard engine.allowsFreeText else {
            mark(.paused,"当前未答题，只能使用本题提示或通用方法。"); return
        }
        if phase == .authorizing || (wantsVoice && [.listening,.requesting,.speaking].contains(phase)) { return }
        guard !engine.isReceiving else { mark(.requesting,"请先停止当前回复。"); return }
        invalidate(clearDraft:true); wantsVoice=false
        guard pin() else {
            if recording { mark(.paused,"课程录音优先，结束后可继续。") }
            else if courseAudio { mark(.paused,"听课程中，暂停课程后可提问。") }
            else if !foreground { mark(.paused,"请回到前台再开启语音。") }
            else if !engine.sendingConsent { mark(.paused,"请先允许按当前范围发送识别文字。") }
            else if available() == .offline { mark(.paused,"当前离线，请联网后再试。") }
            else { mark(.paused,"请重新核对当前页面和已验证的默认模型。") }
            return
        }
        authorized=false; permissionInterrupted=false
        mode = .voice; wantsVoice=true; conversationID=conversationID ?? UUID()
        mark(.authorizing,"正在检查本机麦克风与端侧听写权限…")
        let id=lease, language=localeID
        permission=Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                try await io.authorize(locale:language,stillAllowed:{ [weak self] in
                    guard let self else { return false }
                    return self.lease == id && self.wantsVoice && self.stillAllowed
                })
                guard lease==id else { return }
                guard wantsVoice, stillAllowed, engine.allowsFreeText else {
                    suspend("页面或发送范围已变，请重新确认。"); return
                }
                if permissionInterrupted {
                    suspend("权限已允许，点“继续说”开始收音。"); return
                }
                authorized=true; beginTurn()
            } catch {
                guard lease==id else { return }
                authorized=false; mode = .text
                let problem=error as? VoiceProblem12 ?? .input
                suspend(problem.caption,failed:true)
                #if DEBUG
                lastStartupEvent = String(describing:problem)
                #endif
            }
        }
    }
    public func resumeVoice() { startVoice() }
    public func pause() { suspend("收音已暂停，点继续说恢复。") }
    public func cancelTurn() { suspend("本轮已取消，没有自动重试。"); transcript="" }
    public func switchToText() {
        suspend("文字模式，收音已暂停。"); mode = .text
    }
    public func end() {
        guard offlinePracticeOwner == nil, phase != .ended || engine.isPresented else { return }
        invalidate(clearDraft:true); authorized=false; wantsVoice=false; conversationID=nil; selected=nil
        scope=nil; citation=nil; included=false; contextGranted=false; engineSession=nil; engine.end(); mode = .text; mark(.ended,"好的，已结束对话，收音已停止。")
    }
    public func setCourseAudio(_ busy:Bool) {
        guard courseAudio != busy else { return }; courseAudio=busy; audioChanged()
    }
    public func setRecordingBusy(_ busy:Bool) {
        guard recording != busy else { return }; recording=busy; audioChanged()
    }
    private func audioChanged() {
        guard conversationID != nil else { return }
        if recording || courseAudio {
            suspend(recording ? "课程录音优先，助手收音已暂停。" : "听课程中，助手收音已暂停。",
                    preserveIntent:wantsVoice && authorized)
        } else { restoreIfAllowed() }
    }
    private func restoreIfAllowed() {
        guard wantsVoice, authorized, !blocked, mode == .voice else { return }
        guard selected != nil, selection() == selected, pin() else { suspend("当前模型、范围或许可已变，请重新确认后继续。"); return }
        // Let multiple host changes in the same main-actor turn settle before claiming audio.
        let id=lease
        Task { @MainActor [weak self] in
            guard let self, self.lease==id, self.stillAllowed, self.wantsVoice,
                  self.phase != .listening && !self.engine.isReceiving else { return }
            self.beginTurn()
        }
    }
    private func armAfterPlayback() {
        let id=lease
        mark(.paused,"朗读已结束，即将继续收音。")
        watchdog=Task { @MainActor [weak self] in
            // Conservative hardware-tail drain, not echo cancellation or barge-in.
            do { try await Task.sleep(nanoseconds:250_000_000) } catch { return }
            guard let self, self.lease==id, self.wantsVoice, self.stillAllowed else { return }
            self.beginTurn()
        }
    }
    public func setForeground(_ active:Bool) {
        guard foreground != active else { return }; foreground=active
        if !active && (conversationID != nil || phase == .authorizing) {
            suspend("已离开前台，收音已停止。返回后点继续说。"); authorized=false
        }
    }
    public func interrupt() {
        // Losing a real device or receiving a call also revokes a pending auto-resume
        // while a course/recording blocker happens to be active.
        guard conversationID != nil, phase != .ended else { return }
        suspend(VoiceProblem12.lost.caption); authorized=false
    }
    public func contextWillChange() {
        moving=true; invalidate(clearDraft:true)
        if conversationID != nil { mark(.paused,"学习位置已改变，正在核对当前范围。") }
    }
    public func contextDidChange() {
        moving=false
        if phase == .ended && engine.hasLivePresentation {
            invalidate(clearDraft:true); wantsVoice=false; authorized=false
            conversationID=nil; engineSession=nil; selected=nil; scope=nil; citation=nil
            requestedInVoice=false; mode = .text; mark(.idle,"尚未收音，点开启语音或打字。")
        }
        if !engine.allowsFreeText {
            wantsVoice=false; authorized=false; mode = .text
            mark(.idle,"本题仅提供通用方法和原有提示。")
            return
        }
        if !wantsVoice && phase == .paused { mark(.paused,"收音已暂停，确认发送范围后可继续。") }
        restoreIfAllowed()
    }
    private func beginTurn() {
        guard wantsVoice, authorized, stillAllowed, engine.allowsFreeText, !engine.isReceiving else {
            suspend("当前状态不可收音，请确认后继续。"); return
        }
        invalidate(clearDraft:true); openSegment()
    }
    private func openSegment() {
        let id=lease; segment=UUID(); let part=segment
        segments += 1; interim=""; segmentHadActivity=false
        guard segments <= 8 else { suspend("本轮较长，请核对文字或分段重说。"); return }
        do {
            try io.listen(locale:localeID) { [weak self] event in
                guard let self, self.lease==id, self.segment==part, self.wantsVoice else { return }
                guard self.stillAllowed else { self.suspend("当前发送范围、模型或许可已改变。"); return }
                self.receive(event)
            }
            guard lease==id, segment==part, wantsVoice, stillAllowed else { return }
            mark(.listening,"正在听，可慢慢说。")
            watchdog?.cancel()
            watchdog=Task { @MainActor [weak self] in
                do { try await Task.sleep(nanoseconds:55_000_000_000) } catch { return }
                guard let self, self.lease==id, self.segment==part else { return }
                // Never submit an abrupt audio/time-limit truncation.
                self.suspend("本轮听写时间较长，已暂停。可核对文字或重新说。")
            }
        } catch { suspend((error as? VoiceProblem12 ?? .input).caption,failed:true) }
    }
    private func armQuiet() {
        quiet?.cancel(); let id=lease
        let seconds = pauseSeconds.isFinite ? min(20, max(2, pauseSeconds)) : 5
        quietGeneration=UUID(); let tick=quietGeneration
        quiet=scheduleQuiet(seconds) { [weak self] in
            guard let self, self.lease==id, self.quietGeneration==tick else { return }
            self.finishTurn()
        }
    }
    public func finishTurn() {
        guard wantsVoice, phase == .listening, !finalRequested else { return }
        guard stillAllowed else { suspend("当前范围已变；未发送。"); return }
        quiet?.cancel(); watchdog?.cancel(); finalRequested=true
        // If Apple's recognizer already finalized the preceding segment early, and no
        // new voice has arrived during learner patience time, its final text is sufficient.
        if !stable.isEmpty && !segmentHadActivity && interim.isEmpty { processFinal(stable); return }
        let id=lease, part=segment
        mark(.confirming,"正在确认本轮听写…"); io.finishInput()
        guard lease==id && segment==part && finalRequested else { return }
        watchdog=Task { @MainActor [weak self] in
            do { try await Task.sleep(nanoseconds:3_000_000_000) } catch { return }
            guard let self, self.lease==id, self.segment==part else { return }
            self.suspend("未收到最终识别，没有发送。请核对文字或重说。",failed:true)
        }
    }
    private func receive(_ event:VoiceInput12) {
        switch event {
        case .voiceActivity:
            segmentHadActivity=true; if !finalRequested { armQuiet() }
        case .partial(let text):
            interim=text; transcript=joined(stable,text)
            if !text.isEmpty && !finalRequested { armQuiet() }
        case .failure(let problem): suspend(problem.caption,failed:true)
        case let .final(text,confident):
            let trimmed=text.trimmingCharacters(in:.whitespacesAndNewlines)
            transcript=joined(stable,trimmed)
            guard !trimmed.isEmpty, segmentHadActivity, confident, transcript.utf8.count<=4096 else {
                suspend("听写不确定，没有发送。可切到文字核对，或点继续说重试。",failed:true); return
            }
            stable=transcript; interim=""
            if finalRequested { processFinal(stable) }
            else {
                // A system-final fragment is NOT the learner's end-of-turn decision.
                segment=UUID(); io.stop(); openSegment(); if phase == .listening { armQuiet() }
            }
        }
    }
    private func joined(_ left:String,_ right:String)->String {
        [left,right].filter { !$0.isEmpty }.joined(separator:" ")
    }
    private func processFinal(_ text:String) {
        guard stillAllowed else { suspend("许可已改变，没有发送。"); return }
        invalidate(); transcript=text
        switch CourseVoiceIntents12.classify(text) {
        case .end: end()
        case .wait: suspend("没问题，慢慢想。收音已暂停，想好后点继续说。")
        case .confirmEnd:
            wantsVoice=false; mark(.confirming,"要结束请点结束；否则点继续说。本轮没有发送。")
        case .question: submit(text,voice:true)
        }
    }
    public func sendText(_ text:String) {
        guard !engine.isReceiving, !engine.isEnding else { return }
        switchToText(); guard pin() else { mark(.paused,"请先确认当前范围和默认模型。"); return }
        conversationID=conversationID ?? UUID(); transcript=text; submit(text,voice:false)
    }
    private func submit(_ text:String,voice:Bool) {
        let q=text.trimmingCharacters(in:.whitespacesAndNewlines)
        guard !q.isEmpty, q.utf8.count<=4096, stillAllowed, let b=selected else { suspend("未发送，请核对问题和许可。"); return }
        if CourseVoiceIntents12.needsSelection(q) && engine.previewReference == nil {
            suspend("请先选中已展示的词句，或说出完整问题。"); return
        }
        guard engine.allowsFreeText else {
            suspend("本题不能发送自由提问。可使用课程原有提示或完成后再问。"); return
        }
        engine.send(.freeText(q),using:b)
        trackRequest(voice:voice)
    }
    public func sendStudyStrategy() {
        guard !engine.isReceiving, !engine.isEnding, !engine.allowsFreeText else { return }
        switchToText(); transcript=""
        guard pin(), let b=selected else { mark(.paused,"请确认发送范围和模型。"); return }
        conversationID=conversationID ?? UUID()
        engine.send(.studyStrategy,using:b)
        trackRequest(voice:false)
    }
    private func trackRequest(voice:Bool) {
        guard let request=engine.currentRequestID12 else {
            suspend("本轮未发送，请查看会话提示。",failed:true); return
        }
        engineSession=engine.sessionID; requestedInVoice=voice; questionID=request; mark(.requesting,"正在等待模型回答。")
    }
    public static func displayText(_ text:String) -> String {
        text.replacingOccurrences(of:#"\*\*([^*\n]+)\*\*"#,with:"$1",options:.regularExpression)
    }
    private func engineChanged() {
        guard offlinePracticeOwner == nil, conversationID != nil else { return }
        let revoked = engine.notice == .configChanged && (!engine.hasLivePresentation || !engine.sendingConsent || selection() != selected)
        if engine.isEnding || revoked || (engineSession != nil && engine.sessionID != engineSession) {
            invalidate(clearDraft:true); wantsVoice=false; authorized=false; conversationID=nil
            selected=nil; scope=nil; citation=nil; included=false; contextGranted=false; engineSession=nil
            mode = .text; mark(.ended,"旧会话已结束，收音已停止。"); return
        }
        if (wantsVoice || questionID != nil || awaitingSpeech) && !stillAllowed {
            // A scope switch is managed explicitly by contextWillChange/contextDidChange.
            if blocked { return }
            suspend("会话、网络、配置或许可已改变。请确认后继续。"); return
        }
        guard let q=questionID, !engine.isReceiving else { return }
        questionID=nil
        guard stillAllowed, let completed=engine.visibleExchanges.last, completed.id==q else {
            suspend("本轮请求未完成，已停止；不会自动重试。",failed:true); return
        }
        if requestedInVoice || readTextAloud {
            let id=lease; awaitingSpeech=true; mark(.requesting,"已收到回复，正在准备朗读。")
            do {
                try io.speak(Self.displayText(completed.answer),locale:localeID,started:{ [weak self] in
                    guard let self, self.lease==id, self.awaitingSpeech, self.stillAllowed else { return }
                    self.mark(.speaking,"正在回答。")
                },finished:{ [weak self] ok in
                    guard let self, self.lease==id, self.awaitingSpeech else { return }
                    self.awaitingSpeech=false; self.watchdog?.cancel()
                    guard ok && self.stillAllowed else { self.suspend(VoiceProblem12.output.caption,failed:true); return }
                    if self.wantsVoice && self.mode == .voice { self.armAfterPlayback() }
                    else { self.mark(.paused,"文字模式，收音已暂停。") }
                })
                watchdog=Task { @MainActor [weak self] in
                    do { try await Task.sleep(nanoseconds:180_000_000_000) } catch { return }
                    guard let self, self.lease==id, self.awaitingSpeech else { return }
                    self.suspend(VoiceProblem12.output.caption,failed:true)
                }
            } catch { suspend(VoiceProblem12.output.caption,failed:true) }
        } else { mark(.paused,"文字模式，收音已暂停。") }
    }
}
#endif
