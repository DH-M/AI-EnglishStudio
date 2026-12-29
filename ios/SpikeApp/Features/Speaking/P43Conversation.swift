import Foundation
import Combine
import CourseAssistantKit

/// A conversation belongs to one admission. No transcript, question or model
/// output is a persistence effect. Only closed, lesson-validated events cross back.
@MainActor final class P43Conversation: ObservableObject {
    enum Phase { case ready, preparing, permission, listening, finishing, thinking, speaking, tail, review, paused }
    struct Turn: Identifiable {
        let id = UUID()
        let input: String, source: String, response: P43Reply, teacher: Bool
        let scope: P43Scope
    }
    @Published private(set) var active = false
    @Published private(set) var teacher = false
    @Published var folded = false
    @Published var phase: Phase = .ready
    @Published var status = "麦克风关闭"
    @Published var draft = ""
    @Published var turns = [Turn]()
    @Published var continuous = true
    @Published var manual = false
    @Published var seconds = 5
    @Published var chinese = true
    @Published var candidate: AI08ProviderBinding?
    @Published var binding: AI08ProviderBinding?
    @Published var includeObject = false
    @Published var once = false
    @Published private(set) var lastTiming = ""
    private var finishingAt: TimeInterval?
    private var submittedAt: TimeInterval?
    private var beganAt: TimeInterval?
    private var timing = [String]()
    private var now: TimeInterval { ProcessInfo.processInfo.systemUptime }
    private func measure(_ stage: String, from: TimeInterval?) {
        guard let from else { return }
        timing.append(stage + " " + String(Int(max(0, now - from) * 1000)) + " ms")
    }
    private func beganSpeaking() {
        guard beganAt == nil, submittedAt != nil else { return }
        beganAt = now
        measure("提交到首声", from: submittedAt)
    }
    @Published var referent: String?
    @Published var editing = false
    @Published var more = false
    private var teacherObject: String?
    private var currentObject: String? { teacher ? teacherObject : referent }
    private var turnID = UUID()
    private var lease: UUID?
    private var page: UUID?
    private var pending: Task<Void,Never>?
    private weak var model: P43UIModel?
    private weak var dock: StudioDock12?
    private let device: any RoomVoiceOperating
    private var issued: P43Scope?
    private var foreground = true
    private var networkBinding: AI08ProviderBinding?
    private var autoNext = false
    private var awaitingPlayback: UUID?
    var last: Turn? { turns.last(where: { $0.teacher == teacher }) }
    var name: String { teacher ? "老师提示" : "Sam" }
    var language: String { teacher && chinese ? "中文" : "英语" }
    var canStart: Bool { phase == .ready || phase == .paused || phase == .review }
    init(device: any RoomVoiceOperating) {
        self.device = device
        device.onInterruption = { [weak self] in
            guard let self, active else { return }
            pause("音频中断，请主动继续。")
        }
    }
    func open(_ m: P43UIModel, dock: StudioDock12, object: String? = nil) {
        guard let owner = dock.offlinePracticeOwner, owner == P43AudioOwnership.page,
              m.lesson.performable, !m.lesson.listenOnly else { return }
        if active { pause() }
        guard device.quiet else { return }
        page = owner
        model = m
        self.dock = dock
        m.send(.enterVoice)
        m.media.stopPlayback()
        active = true
        teacher = false
        folded = false
        manual = m.lesson.topicID == "F06"
        resetContext()
        referent = object
        issued = m.lesson.scope
        status = "麦克风关闭 · 点击开始说"
        phase = .ready
    }
    private func resetContext() {
        lastTiming = ""
        turns.removeAll()
        awaitingPlayback = nil
        referent = nil
        teacherObject = nil
        candidate = nil
        binding = nil
        includeObject = false
        draft = ""
    }
    func changed(_ scope: P43Scope) {
        guard active, scope != issued else { return }
        pause("场景或练习已变，请主动继续。")
        issued = scope
        resetContext()
        teacher = false
    }
    func scene(active: Bool, background: Bool) {
        foreground = active
        if self.active && !active && (background || phase != .permission) {
            pause("已暂停，请主动继续。")
        }
    }
    private func valid(_ id: UUID) -> Bool {
        guard active, turnID == id, foreground || phase == .permission,
              page != nil, P43AudioOwnership.page == page, dock?.offlinePracticeOwner == page,
              model?.lesson.scope == issued, model?.lesson.performable == true else { return false }
        if let networkBinding, dock?.center.runtime?.selection() != networkBinding {
            revoke()
            return false
        }
        return true
    }
    private func obtain() -> Bool {
        let owner = UUID()
        guard lease == nil, device.quiet, P43AudioOwnership.acquire(owner, stop: { [weak self] in
            self?.pause("声音中断，已暂停。")
        }) else { return false }
        lease = owner
        return true
    }
    private func release() {
        if device.quiet, let lease {
            P43AudioOwnership.release(lease)
            self.lease = nil
        }
    }
    func pause(_ message: String = "已暂停 · 未提交的听写已取消") {
        turnID = UUID()
        awaitingPlayback = nil
        autoNext = false
        pending?.cancel()
        pending = nil
        networkBinding = nil
        finishingAt = nil
        submittedAt = nil
        beganAt = nil
        timing.removeAll()
        editing = false
        draft = ""
        let quiet = device.stop()
        if !quiet, let owner = lease {
            Task { @MainActor [self] in
                while lease == owner {
                    try? await Task.sleep(for: .milliseconds(150))
                    guard lease == owner else { break }
                    if device.quiet || device.stop() { release(); break }
                }
            }
        }
        release()
        if model?.lesson.scope == issued { model?.media.stopPlayback() }
        phase = .paused
        status = quiet ? message : "还没确认停音，请重试全部停止。"
    }
    func end() {
        pause("本次对话已结束")
        resetContext()
        teacher = false
        more = false
        active = false
    }
    func switchRole() {
        let interrupted = !draft.isEmpty || phase == .listening
        pause(interrupted ? "未提交的半句已取消，请重新说。" : "麦克风关闭 · 请主动继续")
        guard device.quiet else { return }
        candidate = nil
        binding = nil
        includeObject = false
        teacher.toggle()
        folded = false
        teacherObject = nil
        turns.removeAll(where: { $0.teacher })
    }
    func start() {
        guard canStart, foreground, active, let m = model, m.media.phase == .idle, issued == m.lesson.scope else {
            if canStart { status = "请先停止播放，等待保存完成。" }
            return
        }
        pause()
        issued = m.lesson.scope
        let id = turnID
        guard valid(id), obtain() else { status = "声音通道正在使用，请稍后重试。"; return }
        autoNext = continuous
        phase = .preparing
        status = "正在准备"
        device.start(locale: teacher && chinese ? "zh-CN" : "en-US", silence: manual ? nil : seconds,
            allowed: { [weak self] in self?.valid(id) == true },
            event: { [weak self] e in self?.receive(e, id: id) })
    }
    func finish() {
        guard phase == .listening else { return }
        phase = .finishing
        status = "核对听写中"
        finishingAt = now
        device.finish()
    }
    private func receive(_ event: RoomVoiceEvent, id: UUID) {
        guard valid(id) else { return }
        switch event {
        case .authorizing: phase = .permission; status = "检查麦克风与识别权限"
        case .authorized: pause("已允许 · 请再点开始说")
        case .listening: phase = .listening; status = "正在听 · " + language
        case .finishing: finishingAt = now; phase = .finishing; status = "核对听写中"
        case .partial(let text): draft = text
        case .failed(let message): review(draft, message)
        case let .final(text, confident):
            release()
            guard confident, device.quiet else { review(text, "可能听错了，请核对或重说。"); return }
            submit(text, source: "已识别")
        }
    }
    private func review(_ text: String, _ message: String) {
        pause(message)
        draft = text
        phase = .review
        editing = !text.isEmpty
    }
    func edit(_ text: String) {
        pause("编辑后确认 · 本轮不会自动重开麦克风")
        draft = text
        editing = true
    }
    func correct(_ turn: Turn) {
        guard turn.id == last?.id, turn.scope == issued else { return }
        edit(turn.input)
        turns.removeAll { $0.id == turn.id }
        if teacher { teacherObject = nil } else { referent = nil }
    }
    func sendDraft() {
        guard editing, canStart else { return }
        editing = false
        submit(draft, source: "文字确认")
    }
    func options() {
        let held = editing ? draft : nil
        pause()
        if let held { draft = held; editing = true }
        more = true
    }
    func configure() {
        candidate = nil
        let held = editing ? draft : nil
        pause("检查已验证的配置")
        if let held { draft = held; editing = true }
        let id = turnID
        phase = .thinking
        pending = Task { [weak self] in
            guard let self, let dock else { return }
            let rt = try? await dock.center.prepareRuntime()
            _ = await rt?.waitForInitialReachability()
            guard valid(id), let page else { return }
            if let rt, rt.engine.enterOfflinePractice(page),
               let selection = rt.selection(), rt.availability == .ready {
                candidate = selection
                status = "已选择 " + selection.modelID
            } else {
                candidate = nil
                binding = nil
                status = "未配置或离线 · 可继续本机问答，在全局老师中配置后重试。"
            }
            phase = .paused
        }
    }
    func revoke() {
        let held = editing ? draft : nil
        pause("已撤回后续发送，已送达的文字无法撤回。")
        if let held { draft = held; editing = true }
        candidate = nil
        binding = nil
        includeObject = false
    }
    private func submit(_ raw: String, source: String) {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, text.count <= 1000 else { review(raw, "请核对或分段表达。"); return }
        turnID = UUID()
        let id = turnID
        guard valid(id), let m = model, device.quiet else { pause(); return }
        draft = ""
        phase = .thinking
        measure("结束收音到听写", from: finishingAt)
        submittedAt = now
        status = "正在理解"
        let reply = P43Semantics.resolve(text, lesson: m.lesson, referent: currentObject, teacher: teacher, prior: last?.scope == issued ? last?.response.text : nil)
        guard reply.needsAI, let binding else { handle(reply, text, source); return }
        guard let rt = dock?.center.runtime, rt.selection() == binding else { revoke(); return }
        networkBinding = binding
        var instruction = P43Semantics.prompt(teacher: teacher)
        if includeObject, let object = currentObject, let prior = last,
           P43Utterance(prior.input).subjects == [object], m.lesson.availableObjects.contains(object) {
            instruction += "\nPrevious explicit object: " + object
        }
        if once {
            self.binding = nil
            includeObject = false
        }
        pending = Task { [weak self] in
            guard let self, valid(id) else { return }
            do {
                let sentAt = now
                let plan = try await rt.roomPlan(binding: binding, instruction: instruction, utterance: text,
                    allowed: { [weak self] in self?.valid(id) == true })
                guard valid(id) else { if turnID == id { revoke() }; return }
                measure("网络", from: sentAt)
                let checked = P43Semantics.resolve(text, lesson: m.lesson, referent: currentObject, teacher: teacher, plan: plan, prior: last?.scope == issued ? last?.response.text : nil)
                handle(checked, text, source)
            } catch {
                guard turnID == id else { return }
                review(text, "增强服务不可用。可重试，或撤回在线发送后用本机问答。")
            }
        }
    }
    private func handle(_ reply: P43Reply, _ input: String, _ source: String) {
        guard let issued else { return }
        switch reply.command {
        case .stop: end(); return
        case .pause: pause(); return
        case .wait: pause("慢慢想 · 准备好再继续"); return
        case .review: review(input, "还没说完？可以补充或重说。"); return
        case .repeatLast: replay(); return
        case .dismiss: if teacher { switchRole() } else { pause() }; return
        case .clarifyRole: review(input, "找东西请问 Sam，问表达请切到老师后重说。"); return
        case .teacher:
            if !teacher { switchRole() }
            guard teacher, !reply.text.isEmpty else { return }
        case .reply: break
        }
        if teacher { teacherObject = reply.referent ?? teacherObject }
        else { referent = reply.referent }
        let turn = Turn(input: input, source: source, response: reply, teacher: teacher, scope: issued)
        turns = Array((turns + [turn]).suffix(20))
        awaitingPlayback = turn.id
        if teacher { folded = false }
        play(turn, lines: reply.lineIDs[...], id: turnID)
    }
    func shown(_ turn: Turn) {
        guard teacher, last?.id == turn.id, turn.id == awaitingPlayback, let event = turn.response.event else { return }
        awaitingPlayback = nil
        model?.send(.voice(event, turn.scope))
    }
    func replay() {
        pause()
        guard let last else { status = "还没有可重听的回复。"; return }
        play(last, lines: last.response.lineIDs[...], id: turnID)
    }
    private func play(_ turn: Turn, lines: ArraySlice<String>, id: UUID) {
        guard valid(id), let m = model else { return }
        phase = .preparing
        status = "准备朗读"
        if let line = lines.first, let url = m.assets.audio[line] {
            m.media.playDemo(url, rate: 1, onStart: { [weak self] in
                guard let self, valid(id) else { return }
                beganSpeaking()
                phase = .speaking
                status = name + " · 课程音频"
            }, onComplete: { [weak self] in
                guard let self, valid(id) else { return }
                if lines.count > 1 { play(turn, lines: lines.dropFirst(), id: id) }
                else { complete(turn, id: id, ok: true) }
            }, onInterrupt: { [weak self] in self?.complete(turn, id: id, ok: false) })
        } else {
            guard obtain() else { pause("声音被占用，可稍后重听。"); return }
            device.speak(turn.response.text, started: { [weak self] in
                guard let self, valid(id) else { return }
                beganSpeaking()
                phase = .speaking
                status = name + " · 系统朗读"
            }, finished: { [weak self] ok in self?.complete(turn, id: id, ok: ok) })
        }
    }
    private func complete(_ turn: Turn, id: UUID, ok: Bool) {
        guard valid(id), phase == .speaking || phase == .preparing, let m = model else { return }
        release()
        guard ok, device.quiet else { pause("声音未播完。请看字幕或重听。"); return }
        measure("首声到播毕", from: beganAt)
        if !timing.isEmpty { lastTiming = timing.joined(separator: " · ") }
        if teacher { shown(turn) }
        if awaitingPlayback == turn.id, !teacher, let event = turn.response.event {
            m.send(.voice(event, turn.scope))
            issued = m.lesson.scope
        }
        awaitingPlayback = nil
        guard autoNext, continuous, m.lesson.performable, m.lesson.scope == turn.scope else { pause("麦克风关闭 · 可以继续"); return }
        phase = .tail
        status = "即将继续听"
        pending = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(650)) } catch { return }
            guard let self, valid(id), phase == .tail else { return }
            phase = .ready
            start()
        }
    }
}
