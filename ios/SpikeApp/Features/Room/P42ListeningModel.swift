import SwiftUI
import StudioDomain

@MainActor
final class P42ListeningModel: ObservableObject {
    typealias Node = P42FormalCourse.Node
    typealias Mutation = (inout P42FormalState, inout [ListeningFact]) -> Void
    struct Change { let mutate: Mutation; let after: () -> Void; let when:Date; let zone:TimeZone; let activeSeconds:Double; let clockSession:UUID?; let presentation:UUID; let entryOrigin:P42EntryOrigin? }
    struct Transaction { let next: P42FormalState, facts: [ListeningFact], bytes: Data; let expected: Int; let after: () -> Void; let presentation:UUID; let entryOrigin:P42EntryOrigin? }
    struct Help: Equatable { let attempt: UUID; let kind, text: String }
    @Published private(set) var course: P42FormalCourse?
    @Published var returnSync=P42ReturnSync()
    @Published var landingEntry:P42EntryPhase
    @Published var pickerEntry=P42EntryPhase.waiting
    @Published var recapEntry=P42EntryPhase.waiting
    var recapCommittedSession:UUID?
    private var committingEntryOrigin:P42EntryOrigin?
    @Published private(set) var state: P42FormalState?
    @Published private(set) var growth: ListeningGrowth?
    @Published private(set) var failure: String?
    @Published private(set) var loading = false
    @Published private(set) var busy = false
    @Published var help: Help?
    @Published var notice: String?
    @Published var exploredObject: String?
    var earlySelection: UUID?
    @Published var selected: String?
    @Published var destinationChoices = [P42FormalCourse.Zone]()
    @Published var exploring = false
    @Published var demo: String?
    @Published var playing = "idle"
    @Published var voiceSource: String?
    @Published var looping = false
    let workspace: StudioWorkspace
    private let awaitSaveAcknowledgement:@MainActor () async->Void
    private let beforeEntrySave:@MainActor () throws->Void
    let voice = CourseVoice(), referenceVoice = CourseVoice()
    var referenceGeneration=UUID(), referenceLine:P42FormalState.Hearing?, referenceTask:Task<Void,Never>?
    var referenceLoop=false
    @Published var beat: P42QuietBeat?
    var beatTask: Task<Void,Never>?, paceIntent = UUID()
    var engagedSince: TimeInterval?, mounted = true
    var presentation = UUID()
    var revision = 0, queue = [Change]()
    var lastPhysicalEnd: TimeInterval?
    var playingEntry: String?
    var visible = true
    var pending: Transaction?, epoch = UUID(), outputToken: UUID?
    var loopTask: Task<Void,Never>?, demoTask: Task<Void,Never>?
    var loadToken = UUID()
    var deferredRecovery: (fact:ListeningFact, when:Date, zone:TimeZone)?
    var faultConsumed = false
    var rejectedSave=false // An unacknowledged CAS rejection is not a successful Home settlement.
    init(workspace:StudioWorkspace, tracksLanding:Bool=false,
         awaitSaveAcknowledgement:@escaping @MainActor () async->Void = {},
         beforeEntrySave:@escaping @MainActor () throws->Void = {}) {
        self.workspace=workspace
        self.awaitSaveAcknowledgement=awaitSaveAcknowledgement
        self.beforeEntrySave=beforeEntrySave
        landingEntry=tracksLanding ? .waiting : .result(.ready)
    }
    var node: Node? { guard let course else { return nil }; return feedbackNode ?? state?.node(course) }
    var practiceContentAvailable: Bool { !returnSync.blocksActions && !loading && failure == nil && state != nil }
    var ready: Bool { !busy && practiceContentAvailable }
    var displayedHelp: Help? { help?.attempt == state?.attempt.id ? help : nil }
    func load() { load(readCurrent:{ try await self.workspace.listeningLoad() }) }
    @discardableResult func load(readCurrent:@escaping @MainActor () async throws->ListeningCheckpoint?) -> Task<Void,Never>? {
        guard !busy, !loading else { return nil }
        _=interruptEntries(includeWaiting:false)
        paceIntent = UUID(); engagedSince = nil; deferredRecovery = nil; cancelOutput(); clearPresentation()
        let token = UUID(), originalPresentation=presentation; loadToken = token
        pending = nil; failure = nil; state = nil; course = nil; growth = nil; loading = true
        return Task {
            do {
                let c = try P42FormalCourse.load()
                let existing = try await readCurrent()
                let s: P42FormalState
                if let existing {
                    let saved = try JSONDecoder().decode(P42FormalState.self, from:existing.payload)
                    guard saved.session == existing.sessionID, saved.courseVersion == existing.courseVersion else { throw P42FormalCourse.Issue.unsupported }
                    s = try saved.upgraded(to:c)
                    guard s.valid(for:c) else { throw P42FormalCourse.Issue.unsupported }
                } else { s = P42FormalState(version:c.version) }
                guard loadToken == token else { return }
                var recovered = s
                if let h = recovered.attempt.active {
                    recovered.attempt.active = nil
                    deferredRecovery = (Self.playFact(h,"audioInterrupted","restored"),Date(),.current)
                }
                // Loading an existing store is read-only. Close the stale receipt in memory;
                // the first deliberate action writes its interruption in the original session.
                revision = existing?.revision ?? 0; course = c; state = recovered; loading = false
                let crossedBoundary = !mounted || !visible || originalPresentation != presentation || returnSync.blocksActions
                rejectedSave=false;returnSync=P42ReturnSync()
                if crossedBoundary { flagReturnCheck();checkReturnIfNeeded() }
                refreshGrowth()
            } catch {
                guard loadToken == token else { return }
                loading = false; failure = "暂时不能打开学习记录或这版课程。原数据保留，请重新读取，不必卸载。"
            }
        }
    }
    /// Only the read-only return validator calls this after schema, session and revision checks.
    /// No persistence or playback on install; surviving interrupted audio is logged later.
    func installRevalidatedSnapshot(_ validated:P42FormalState, revision newRevision:Int) {
        cancelOutput();engagedSince=nil;clearPresentation();deferredRecovery=nil
        var recovered=validated
        if let fact=recovered.consumeInterruptedPlayback(reason:"restored") {
            deferredRecovery=(fact,Date(),.current)
        }
        revision=newRevision;state=recovered;growth=nil;refreshGrowth()
    }
    func refreshGrowth() {
        guard let s = state else { return }
        let stamp = s.session
        Task {
            let g = try? await workspace.listeningGrowth(sessionID: stamp, day: ListeningFact.day(at:Date(),timeZone:.current))
            if state?.session == stamp { growth = g }
        }
    }
    func submit(entryOrigin:P42EntryOrigin?=nil,_ op: @escaping Mutation, after: @escaping () -> Void = {}) {
        guard !returnSync.blocksActions else {return}
        enqueue(op,after:after,entryOrigin:entryOrigin)
    }
    private func enqueue(_ op:@escaping Mutation,after:@escaping ()->Void = {},entryOrigin:P42EntryOrigin?=nil) {
        guard failure == nil, state != nil else { return }
        if let d = deferredRecovery {
            deferredRecovery = nil
            queue.append(.init(mutate:{ _,f in f.append(d.fact) },after:{},when:d.when,zone:d.zone,activeSeconds:0,clockSession:state?.session,presentation:presentation,entryOrigin:nil))
        }
        let now = ProcessInfo.processInfo.systemUptime
        let elapsed = engagedSince.map { max(0,now - $0) } ?? 0
        if engagedSince != nil { engagedSince = now }
        queue.append(.init(mutate:op,after:after,when:Date(),zone:.current,activeSeconds:elapsed,clockSession:state?.session,presentation:presentation,entryOrigin:entryOrigin)); drain()
    }
    private func drain() {
        guard !busy, failure == nil, !queue.isEmpty, var next = state else { return }
        let change = queue.removeFirst()
        var facts: [ListeningFact] = []
        change.mutate(&next,&facts)
        // A queued callback or gesture belongs to its original device day/zone, not
        // the moment SQLite eventually becomes available (including midnight).
        facts = facts.map { f in ListeningFact(id:f.id,attemptID:f.attemptID,taskID:f.taskID,kind:f.kind,
            detail:f.detail,occurredAt:change.when,timeZone:change.zone) }
        if next == state && facts.isEmpty { drain(); return } // obsolete callback: no follow-up
        if next.session == change.clockSession, change.activeSeconds > 0 { next.engagedSeconds = (next.engagedSeconds ?? 0) + change.activeSeconds }
        do {
            let bytes = try JSONEncoder().encode(next)
            let tx = Transaction(next:next,facts:facts,bytes:bytes,expected:revision,after:change.after,presentation:change.presentation,entryOrigin:change.entryOrigin)
            persist(tx)
        } catch { failure = "本次记录无法编码；未覆盖原数据。" }
    }
    private func persist(_ tx: Transaction, retrying: Bool = false) {
        busy = true;committingEntryOrigin=tx.entryOrigin
        Task {
            do {
                #if DEBUG && targetEnvironment(simulator)
                let mode = ProcessInfo.processInfo.environment["P42F_FAULT_ONCE"]
                let injected = (mode == "S04a" && tx.next.index == 1 && state?.index == 0)
                    || (mode == "help.S04a" && tx.next.index == 0 && !(tx.next.attempt.permits.isEmpty) && state?.attempt.permits.isEmpty == true)
                if !faultConsumed, injected,
                   let i = ProcessInfo.processInfo.arguments.firstIndex(of:"--p3-course-test"),
                   ProcessInfo.processInfo.arguments.indices.contains(i+1),
                   let test = UUID(uuidString:ProcessInfo.processInfo.arguments[i+1]),
                   test.uuidString.lowercased() == ProcessInfo.processInfo.arguments[i+1] {
                    faultConsumed = true; throw CocoaError(.fileWriteOutOfSpace)
                }
                #endif
                if tx.entryOrigin != nil {try beforeEntrySave()}
                let r = try await workspace.listeningSave(expected:tx.expected,sessionID:tx.next.session,
                    courseVersion:tx.next.courseVersion,payload:tx.bytes,facts:tx.facts)
                // Test seam suspends only the acknowledgment of an actual durable commit.
                await awaitSaveAcknowledgement()
                let changed = state?.attempt.id != tx.next.attempt.id || state?.session != tx.next.session
                if state?.session != tx.next.session { growth = nil }
                if changed { clearPresentation(); cancelOutput() }
                if tx.entryOrigin == .recap {recapCommittedSession=tx.next.session}
                state = tx.next; revision = r; pending = nil; failure = nil; busy = false;committingEntryOrigin=nil
                if let c = course {
                    UserDefaults.standard.set(true,forKey:"p42.formal.hasBookmark")
                    UserDefaults.standard.set(tx.next.feedback == nil && tx.next.node(c) == nil,forKey:"p42.formal.roundFinished")
                } // Navigation hints only. Standalone exploration never publishes a course bookmark.
                if !retrying && visible && presentation == tx.presentation { tx.after() } else { recoverInterrupted() }
                if changed { refreshGrowth() }
                drain()
                if retrying { checkReturnIfNeeded() }
            } catch {
                // Never publish the proposed next item/position or keep its English caption on failure.
                queue.removeAll(); engagedSince = nil; cancelBeat(); paceIntent = UUID(); cancelOutput(); clearPresentation(); pending = tx
                busy = false;committingEntryOrigin=nil
                if let storeError=error as? StoreError, storeError == .conflict {
                    pending=nil; failure=nil; rejectedSave=true;noteReturnConflict();return
                }
                failure = "这一步没有确认保存。重试同一步，或重新读取已保存的位置；不会重复计分。"
            }
        }
    }
    func retry() {
        guard !busy, let pending else { return }
        failure = nil; persist(pending,retrying:true)
    }
    func clearPresentation() {
        notice = nil; help = nil; exploredObject = nil; earlySelection = nil; selected = nil; destinationChoices = []; exploring = false; demo = nil
        demoTask?.cancel(); demoTask = nil
    }
    func recoverInterrupted() {
        guard let old = state?.attempt.active else { return }
        // A delayed/retried write can contain an audio request that never ran.
        // Only this same-token housekeeping is allowed while the return gate is closed.
        enqueue { s,f in
            guard let record=s.attempt.active,record.token==old.token else {return}
            f.append(Self.playFact(record,"audioInterrupted","restored"));s.attempt.active=nil
        }
    }
    func cancelOutput() {
        clearReference(); cancelBeat(); lastPhysicalEnd = nil
        epoch = UUID(); outputToken = nil; voice.stop(); loopTask?.cancel(); loopTask = nil
        demoTask?.cancel(); demoTask = nil; demo = nil; looping = false
        playing = "idle"; voiceSource = nil; playingEntry = nil
    }
    func beginActivePractice() {
        guard visible, let c = course, let s = state, s.feedback != nil || s.node(c) != nil else { return }
        if engagedSince == nil { engagedSince = ProcessInfo.processInfo.systemUptime }
    }
    /// Leaving the screen invalidates all outstanding follow-ups, even if the same view
    /// becomes visible again before the SQLite commit is acknowledged. No grade is undone.
    func systemStop(_ reason:String) {
        presentation = UUID()
        let interrupted=interruptEntries()
        let switching=committingEntryOrigin != nil || pending?.entryOrigin != nil || queue.contains{$0.entryOrigin != nil}
        if loading && visible {
            // Unlike a committed save, a read can be abandoned immediately.
            loadToken=UUID();loading=false
            if returnSync.phase == .checking {returnSync.ticket=UUID();returnSync.phase = .needed}
            if landingEntry != .interrupted {failure="读取已暂停。请重新读取已保存的位置。"}
        }
        stop(reason)
        if help?.kind == "demo" {help=nil;demo=nil}
        if interrupted || switching { reconcileInterruptedEntry() }
    }
    func leavePresentation(_ reason:String) {
        presentation = UUID()
        visible = false
        if reason == "home" || reason == "leavingView" { mounted = false }
        _=interruptEntries()
        // A landing read has no accepted write to settle. Do not make an explicit
        // foreground Retry wait for a read invalidated by background or departure.
        if loading && landingEntry == .interrupted {loadToken=UUID();loading=false}
        if returnSync.phase == .checking {returnSync.ticket=UUID();returnSync.phase = .needed}
        stop(reason)
        if help?.kind == "demo" {help=nil;demo=nil}
    }
    func stop(_ reason: String) {
        endReference(reason)
        if hasPausedLine, ["helpOpened","helpClosed","sheetClosed","cardSwitch","captionLookup","captionCardClosed","guideStep","guideClosed","rateChanged","loopChanged","loopStopped","exploreClosed","feedbackTranslation","guidedPreview"].contains(reason) {
            holdPace()
            if let active=state?.attempt.active,let clip=course?.clip(active.clipID) {
                voiceSource=active.source=="bundled" ? "随包示范 · "+clip.voice : "设备离线示范（非原声）"
            }
            return
        }
        if reason != "replaced" { holdPace() }
        if ["home","leavingView","background","routeLost","outputChanged","systemInterruption","assistant","userStop","pause","modeMenu","modeChanged","newRound"].contains(reason), engagedSince != nil {
            submit { s,f in
                guard let t = s.feedback?.taskID ?? self.node?.id else { return }
                f.append(.init(attemptID:s.feedback?.completedAttempt ?? s.attempt.id,taskID:t,kind:"practicePaused",detail:reason))
            }; engagedSince = nil
        }
        let token = outputToken ?? state?.attempt.active?.token
        cancelOutput()
        if let token { markInterrupt(token:token,reason:reason); playing = "stopped" }
    }
    func markInterrupt(token:UUID,reason:String) {
        submit { s,f in
            guard let h = s.attempt.active, h.token == token else { return }
            f.append(Self.playFact(h,"audioInterrupted",reason)); s.attempt.active = nil
        }
    }
    static func playFact(_ h:P42FormalState.Hearing,_ kind:String,_ reason:String = "") -> ListeningFact {
        h.observation(kind,reason:reason)
    }
    func fact(_ kind:String,_ value:String = "") {
        guard let current = state, let task = node?.id else { return }
        let a = current.feedback?.completedAttempt ?? current.attempt.id
        submit { s,f in
            guard s.session == current.session, (s.feedback?.completedAttempt ?? s.attempt.id) == a else { return }
            f.append(.init(attemptID:a,taskID:task,kind:kind,detail:value))
        }
    }
    func playPrompt(slow:Bool=false, system:Bool=false) {
        guard state?.feedback == nil, let t = node else { return }
        play(t.audioID,task:t.id,entry:"prompt",slow:slow,trigger:system ? "systemCorrection" : "user")
    }
    func play(_ clipID:String,task taskID:String,entry:String,slow:Bool=false,trigger:String="user",repeatClip:Bool=false,then:(()->Void)?=nil) {
        guard !returnSync.blocksActions, visible, let c = course, let clip = c.clip(clipID), let initial = state, failure == nil else { return }
        if hasPausedLine, ["card","intensive","explore","guide","demo"].contains(entry) {
            playReference(clip,in:c,taskID:taskID,entry:entry,slow:slow,trigger:trigger,repeatClip:repeatClip,then:then);return
        }
        beginActivePractice()
        stop("replaced")
        let live = epoch, token = UUID(), aid = initial.attempt.id
        outputToken = token; looping = repeatClip; playingEntry = entry; playing = "preparing"
        let origin = (entry == "summary" || initial.feedback != nil || initial.node(c) == nil) ? initial.results.last(where: { $0.taskID == taskID })?.attempt.id : nil
        let h = P42FormalState.Hearing(token:token,taskID:taskID,attempt:aid,clipID:clipID,entry:entry,trigger:trigger,
                                       requestedRate:slow ? 0.8 : 1,originAttempt:origin)
        submit({ s,f in
            guard self.visible, self.epoch == live, s.attempt.id == aid else { return }
            s.attempt.active = h; f.append(Self.playFact(h,"audioRequested"))
        },after:{ [weak self] in
            guard let self, self.visible, self.epoch == live, self.outputToken == token else { return }
            let src = self.voice.playLine(clip.text,accent:"en-US",clip:c.bytes(for:clip),rate:slow ? 0.8 : 1,
                onStarted:{ [weak self] source,rate in
                    guard let self, self.epoch == live else { return }
                    self.playing = "playing"; self.voiceSource = source == .bundled ? "随包示范 · " + clip.voice : "设备离线示范（非原声）"
                    self.submit { s,f in
                        guard var record = s.attempt.active, record.token == token, s.attempt.id == aid else { return }
                        record.source = source == .bundled ? "bundled" : "installedVoice"; record.actualRate = Double(rate)
                        s.attempt.active = record; f.append(Self.playFact(record,"audioStarted"))
                    }
                },onFinished:{ [weak self] in
                    guard let self, self.epoch == live else { return }
                    let physicalEnd = ProcessInfo.processInfo.systemUptime
                    self.submit({ s,f in
                        guard let active = s.attempt.active, active.token == token, active.source != nil else { return }
                        let userReplay = active.entry == "prompt" && active.trigger == "user" && s.attempt.receiptCount > 0
                        guard s.finishAudio(session:initial.session,attempt:aid,taskID:taskID,token:token,course:c) else { return }
                        f.append(Self.playFact(active,"audioFinished"))
                        if userReplay { f.append(Self.playFact(active,"userReplay")) }
                        if ["systemCorrect","userCorrectFeedback","userSlowFeedback"].contains(active.trigger), active.entry == "feedback", s.feedback?.taskID == taskID, s.feedback?.completedAttempt == active.originAttempt {
                            s.feedback?.phase = .waiting; s.feedback?.remaining = 0.8
                        }
                    }, after:{
                        guard self.epoch == live else { return }
                        self.playing = "finished"; self.outputToken = nil; self.lastPhysicalEnd = physicalEnd
                        if !repeatClip { then?() }
                        if repeatClip {
                            self.loopTask = Task { @MainActor [weak self] in
                                try? await Task.sleep(nanoseconds:850_000_000)
                                guard !Task.isCancelled, let self,self.epoch == live else { return }
                                self.play(clipID,task:taskID,entry:entry,slow:slow,trigger:"loop",repeatClip:true)
                            }
                        }
                    })
                },onFailure:{ [weak self] in self?.playFailed(h,live) })
            if src == nil { self.playFailed(h,live) }
        })
    }
    func pauseOrResume() {
        guard ready, let h = state?.attempt.active, ["prompt","feedback"].contains(h.entry), h.source != nil else { return }
        if playing == "paused" {
            endReference("resumeOriginal")
            if voice.continueActiveLine() {
                playing = "playing"; if engagedSince == nil { engagedSince = ProcessInfo.processInfo.systemUptime }; submit { s,f in
                    if s.attempt.active?.token == h.token { f.append(Self.playFact(h,"audioResumed")) }
                }
            } else { stop("resumeUnavailable"); playingEntry = h.entry; playing = "failed" }
        } else if playing == "playing" && voice.pauseActiveLine() {
            playing = "paused"; submit { s,f in
                if s.attempt.active?.token == h.token { f.append(Self.playFact(h,"audioPaused")) }
            }; engagedSince = nil
        }
    }
    private func playFailed(_ h:P42FormalState.Hearing,_ live:UUID) {
        guard epoch == live else { return }
        if hasReferenceOutput { endReference("originalInterrupted") }
        playing = "failed"; outputToken = nil; looping = false; demo = nil
        notice = h.entry == "feedback" && state?.feedback != nil ? "反馈没有播完。可以重试，或不重播直接继续；不会补记听完。" : "本地示范未能播完。可以重试、主动看文字或跳过；这不会算作听完。"
        submit { s,f in
            guard let h2 = s.attempt.active, h2.token == h.token else { return }
            s.attempt.active = nil; f.append(Self.playFact(h2,"audioFailed"))
        }
    }
}
