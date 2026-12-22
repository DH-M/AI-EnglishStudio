import SwiftUI
import StudioDomain

@MainActor
final class P42ListeningModel: ObservableObject {
    typealias Node = P42FormalCourse.Node
    typealias Mutation = (inout P42FormalState, inout [ListeningFact]) -> Void
    struct Change { let mutate: Mutation; let after: () -> Void; let when:Date; let zone:TimeZone }
    struct Transaction { let next: P42FormalState, facts: [ListeningFact], bytes: Data; let expected: Int; let after: () -> Void }
    struct Help: Equatable { let attempt: UUID; let kind, text: String }
    @Published private(set) var course: P42FormalCourse?
    @Published private(set) var state: P42FormalState?
    @Published private(set) var growth: ListeningGrowth?
    @Published private(set) var failure: String?
    @Published private(set) var loading = false
    @Published private(set) var busy = false
    @Published var help: Help?
    @Published var notice: String?
    @Published var selected: String?
    @Published var destinationChoices = [P42FormalCourse.Zone]()
    @Published var exploring = false
    @Published var demo: String?
    @Published var playing = "idle"
    @Published var voiceSource: String?
    @Published var looping = false
    let workspace: StudioWorkspace
    let voice = CourseVoice()
    var revision = 0, queue = [Change]()
    var playingEntry: String?
    var visible = true
    var pending: Transaction?, epoch = UUID(), outputToken: UUID?
    var loopTask: Task<Void,Never>?, demoTask: Task<Void,Never>?
    var loadToken = UUID()
    var faultConsumed = false
    init(workspace: StudioWorkspace) { self.workspace = workspace }
    var node: Node? { guard let course else { return nil }; return state?.node(course) }
    var ready: Bool { !busy && !loading && failure == nil && state != nil }
    var displayedHelp: Help? { help?.attempt == state?.attempt.id ? help : nil }
    func load() {
        guard !busy, !loading else { return }
        cancelOutput(); clearPresentation()
        let token = UUID(); loadToken = token
        pending = nil; failure = nil; state = nil; course = nil; growth = nil; loading = true
        Task {
            do {
                let c = try P42FormalCourse.load()
                let existing = try await workspace.listeningLoad()
                let s: P42FormalState
                if let existing {
                    s = try JSONDecoder().decode(P42FormalState.self, from:existing.payload)
                    guard s.session == existing.sessionID, s.courseVersion == existing.courseVersion, s.valid(for:c) else { throw P42FormalCourse.Issue.unsupported }
                } else { s = P42FormalState(version:c.version) }
                guard loadToken == token else { return }
                revision = existing?.revision ?? 0; course = c; state = s; loading = false
                recoverInterrupted(); refreshGrowth()
            } catch {
                guard loadToken == token else { return }
                loading = false; failure = "暂时不能打开学习记录或这版课程。原数据保留，请重新读取，不必卸载。"
            }
        }
    }
    func refreshGrowth() {
        guard let s = state else { return }
        let stamp = s.session
        Task {
            let g = try? await workspace.listeningGrowth(sessionID: stamp, day: ListeningFact.day(at:Date(),timeZone:.current))
            if state?.session == stamp { growth = g }
        }
    }
    func submit(_ op: @escaping Mutation, after: @escaping () -> Void = {}) {
        guard failure == nil, state != nil else { return }
        queue.append(.init(mutate:op,after:after,when:Date(),zone:.current)); drain()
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
        do {
            let bytes = try JSONEncoder().encode(next)
            let tx = Transaction(next:next,facts:facts,bytes:bytes,expected:revision,after:change.after)
            persist(tx)
        } catch { failure = "本次记录无法编码；未覆盖原数据。" }
    }
    private func persist(_ tx: Transaction, retrying: Bool = false) {
        busy = true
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
                let r = try await workspace.listeningSave(expected:tx.expected,sessionID:tx.next.session,
                    courseVersion:tx.next.courseVersion,payload:tx.bytes,facts:tx.facts)
                let changed = state?.attempt.id != tx.next.attempt.id || state?.session != tx.next.session
                if state?.session != tx.next.session { growth = nil }
                if changed { clearPresentation(); cancelOutput() }
                state = tx.next; revision = r; pending = nil; failure = nil; busy = false
                UserDefaults.standard.set(true,forKey:"p42.formal.hasBookmark") // navigation hint only; never a completion or evidence
                if !retrying && visible { tx.after() } else { recoverInterrupted() }
                if changed { refreshGrowth() }
                drain()
            } catch {
                // Never publish the proposed next item/position or keep its English caption on failure.
                queue.removeAll(); cancelOutput(); clearPresentation(); pending = tx
                busy = false; failure = "这一步没有确认保存。重试同一步，或重新读取已保存的位置；不会重复计分。"
            }
        }
    }
    func retry() {
        guard !busy, let pending else { return }
        failure = nil; persist(pending,retrying:true)
    }
    func clearPresentation() {
        notice = nil; help = nil; selected = nil; destinationChoices = []; exploring = false; demo = nil
        demoTask?.cancel(); demoTask = nil
    }
    func recoverInterrupted() {
        guard let token = state?.attempt.active else { return }
        markInterrupt(token:token.token,reason:"restored")
    }
    func cancelOutput() {
        epoch = UUID(); outputToken = nil; voice.stop(); loopTask?.cancel(); loopTask = nil
        demoTask?.cancel(); demoTask = nil; demo = nil; looping = false
        playing = "idle"; voiceSource = nil; playingEntry = nil
    }
    func stop(_ reason: String) {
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
        let meta: [String:Any] = ["token":h.token.uuidString,"clip":h.clipID,"entry":h.entry,"trigger":h.trigger,
            "requestedRate":h.requestedRate,"source":h.source ?? "unknown","actualRate":h.actualRate ?? 0,"reason":reason]
        let d = (try? JSONSerialization.data(withJSONObject:meta, options:[.sortedKeys])) ?? Data()
        return .init(attemptID:h.originAttempt ?? h.attempt,taskID:h.taskID,kind:kind,detail:String(decoding:d,as:UTF8.self))
    }
    func fact(_ kind:String,_ value:String = "") {
        guard let a = state?.attempt.id, let task = node?.id else { return }
        submit { s,f in
            guard s.attempt.id == a else { return }
            f.append(.init(attemptID:a,taskID:task,kind:kind,detail:value))
        }
    }
    func playPrompt(slow:Bool=false, system:Bool=false) {
        guard let t = node else { return }
        play(t.audioID,task:t.id,entry:"prompt",slow:slow,trigger:system ? "systemCorrection" : "user")
    }
    func play(_ clipID:String,task taskID:String,entry:String,slow:Bool=false,trigger:String="user",repeatClip:Bool=false,then:(()->Void)?=nil) {
        guard visible, let c = course, let clip = c.clip(clipID), let initial = state, failure == nil else { return }
        stop("replaced")
        let live = epoch, token = UUID(), aid = initial.attempt.id
        outputToken = token; looping = repeatClip; playingEntry = entry; playing = "preparing"
        let origin = initial.results.last(where: { $0.taskID == taskID })?.attempt.id
        let h = P42FormalState.Hearing(token:token,taskID:taskID,attempt:aid,clipID:clipID,entry:entry,trigger:trigger,
                                       requestedRate:slow ? 0.8 : 1,originAttempt:origin)
        submit({ s,f in
            guard s.attempt.id == aid else { return }
            s.attempt.active = h; f.append(Self.playFact(h,"audioRequested"))
        },after:{ [weak self] in
            guard let self, self.visible, self.epoch == live, self.outputToken == token else { return }
            let src = self.voice.playLine(clip.text,accent:"en-US",clip:c.bytes(for:clip),rate:slow ? 0.8 : 1,
                onStarted:{ [weak self] source,rate in
                    guard let self, self.epoch == live else { return }
                    self.playing = "playing"; self.voiceSource = source == .bundled ? "随包示范" : "设备离线示范"
                    self.submit { s,f in
                        guard var record = s.attempt.active, record.token == token, s.attempt.id == aid else { return }
                        record.source = source == .bundled ? "bundled" : "installedVoice"; record.actualRate = Double(rate)
                        s.attempt.active = record; f.append(Self.playFact(record,"audioStarted"))
                    }
                },onFinished:{ [weak self] in
                    guard let self, self.epoch == live else { return }
                    self.submit({ s,f in
                        guard let active = s.attempt.active, active.token == token, active.source != nil else { return }
                        guard s.finishAudio(session:initial.session,attempt:aid,taskID:taskID,token:token,course:c) else { return }
                        f.append(Self.playFact(active,"audioFinished"))
                    }, after:{
                        guard self.epoch == live else { return }
                        self.playing = "finished"; self.outputToken = nil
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
        guard ready, let h = state?.attempt.active, h.entry == "prompt", h.source != nil else { return }
        if playing == "paused" {
            if voice.continueActiveLine() {
                playing = "playing"; submit { s,f in
                    if s.attempt.active?.token == h.token { f.append(Self.playFact(h,"audioResumed")) }
                }
            } else { stop("resumeUnavailable"); playingEntry = "prompt"; playing = "failed" }
        } else if playing == "playing" && voice.pauseActiveLine() {
            playing = "paused"; submit { s,f in
                if s.attempt.active?.token == h.token { f.append(Self.playFact(h,"audioPaused")) }
            }
        }
    }
    private func playFailed(_ h:P42FormalState.Hearing,_ live:UUID) {
        guard epoch == live else { return }
        playing = "failed"; outputToken = nil; looping = false
        notice = "没有可用的本地示范音。你可以重试、主动看文字或跳过；这不会算作听完。"
        submit { s,f in
            guard let h2 = s.attempt.active, h2.token == h.token else { return }
            s.attempt.active = nil; f.append(Self.playFact(h2,"audioFailed"))
        }
    }
}
