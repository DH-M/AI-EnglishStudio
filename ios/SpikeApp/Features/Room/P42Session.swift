import Combine
import Foundation

/// Native lesson sandbox. Only a full completion callback for this exact task's playback
/// earns a listening receipt. A click, failed playback, word card, or animation never does.
@MainActor
final class P42Session: ObservableObject {
    @Published private(set) var snapshot: P42Snapshot
    @Published private(set) var message = ""
    @Published private(set) var failure: String?
    private let store: P42Sandbox
    private let now: () -> Date
    private let zone: () -> TimeZone
    private var liveAudio: UUID?
    private var pending: (P42Snapshot, P42Snapshot, P42Receipt, String)?
    private var readBlocked = false

    init(store: P42Sandbox? = nil, now: @escaping () -> Date = Date.init,
         zone: @escaping () -> TimeZone = { .current }) {
        let sandbox = store ?? P42Sandbox()
        self.store = sandbox
        self.now = now
        self.zone = zone
        do {
            snapshot = try sandbox.load() ?? P42Snapshot()
        } catch {
            snapshot = P42Snapshot()
            readBlocked = true
            failure = "无法读取原型记录；未覆盖原文件。可重新读取。"
        }
        // A cold process cannot finish its predecessor's playback.
        if let interrupted = snapshot.pendingAudio { submit(.interrupted(interrupted)) }
    }

    func playbackBegan(slow: Bool = false, replay: Bool = false) -> UUID? {
        guard !snapshot.exploring, snapshot.node != .finished, failure == nil else { return nil }
        interrupt()
        let token = UUID()
        let previouslyHeard = snapshot.events.contains {
            $0.session == snapshot.session && $0.node == snapshot.node && $0.outcome == "heard"
        }
        guard submit(.play(token, slow: slow, replay: replay || previouslyHeard)) else { return nil }
        liveAudio = token
        return token
    }
    func playbackFinished(_ token: UUID, source: String = "bundled") {
        guard token == liveAudio, snapshot.pendingAudio == token else { return }
        liveAudio = nil
        submit(.finishedAudio(token, source: source))
    }
    func playbackFailed(_ token: UUID) {
        guard token == liveAudio, snapshot.pendingAudio == token else { return }
        liveAudio = nil
        submit(.failedAudio(token))
    }
    func interrupt() {
        guard let token = liveAudio else { return }
        liveAudio = nil
        submit(.interrupted(token))
    }

    func tap(_ object: RoomObject) { submit(.tapped(object)) }
    func drop(_ object: RoomObject, on target: RoomObject?) { submit(.dropped(object, target)) }
    func backgroundTap() { submit(.blank) }
    func setHint(_ level: Int) { if (3...7).contains(level) { submit(.hint(level)) } }
    func demonstrate() { setHint(7) }
    func hideHint() { submit(.hideHint) }
    func setExploring(_ value: Bool) {
        guard snapshot.node != .finished, snapshot.exploring != value else { return }
        interrupt()
        submit(.explore(value))
    }
    func inspect(_ object: RoomObject) { submit(.inspect(object)) }
    func skip() { interrupt(); submit(.skip) }
    func restartPractice() { guard snapshot.node == .finished else { return }; submit(.restart) }
    func correctMistap() {
        let relevant = snapshot.events.filter { $0.session == snapshot.session && $0.node == snapshot.node }
        guard let event = relevant.last(where: { ["wrongObject", "wrongPosition"].contains($0.outcome) }),
              !relevant.contains(where: { $0.operation == .correction(event.id) }) else { return }
        submit(.correction(event.id))
    }
    func retrySave() {
        guard let (old, next, event, feedback) = pending else { reloadSaved(); return }
        save(old: old, next: next, event: event, feedback: feedback)
        // Retrying a failed "start" must not impersonate physical playback.
        if failure == nil, snapshot.pendingAudio != nil, liveAudio == nil,
           let orphan = snapshot.pendingAudio { submit(.interrupted(orphan)) }
    }

    /// Explicit recovery of a concurrently saved checkpoint, never an implicit reset.
    func reloadSaved() {
        do {
            guard let disk = try store.load() else {
                if readBlocked || snapshot.revision != 0 { throw P42Sandbox.Failure.stale }
                // The user chose the saved checkpoint; for an unwritten fixture that is A.
                liveAudio = nil
                pending = nil
                message = ""
                failure = nil
                return
            }
            liveAudio = nil
            pending = nil
            readBlocked = false
            snapshot = disk
            failure = nil
            message = "已恢复最后保存的位置。"
            if let orphan = disk.pendingAudio { submit(.interrupted(orphan)) }
        } catch { failure = "暂时无法读取已保存的位置；没有覆盖原型记录。" }
    }

    @discardableResult
    private func submit(_ action: P42Operation, id: UUID = UUID()) -> Bool {
        guard !readBlocked, pending == nil, failure == nil else { return false }
        let old = snapshot
        var next = old
        let date = now(), timezone = zone()
        var feedback = ""
        let context = (id, date, timezone)
        guard let outcome = reduce(action, state: &next, context: context, feedback: &feedback) else { return false }
        let event = P42Receipt(id: id, session: old.session, node: old.node,
                               operation: action, occurredAt: date, timeZoneIdentifier: timezone.identifier,
                               beforeDesk: old.bookOnDesk, afterDesk: next.bookOnDesk, outcome: outcome)
        next.revision += 1
        next.events.append(event)
        save(old: old, next: next, event: event, feedback: feedback)
        return failure == nil
    }

    private func save(old: P42Snapshot, next: P42Snapshot, event: P42Receipt, feedback: String) {
        do {
            snapshot = try store.commit(next, from: old, event: event)
            pending = nil
            failure = nil
            message = feedback
            if snapshot.pendingAudio != liveAudio { liveAudio = nil }
        } catch {
            pending = (old, next, event, feedback)
            switch error {
            case P42Sandbox.Failure.stale, P42Sandbox.Failure.conflict:
                failure = "原型记录已变更或事件冲突；本次未保存。请重新读取已保存的位置。"
            default:
                failure = "本次进度未保存。可以重试；之前的进度未被替换。"
            }
        }
    }

    private typealias EventContext = (UUID, Date, TimeZone)

    private func advance(_ s: inout P42Snapshot) {
        s.node = s.node == .findBook ? .placeBook : .finished
        s.selection = nil
        s.hint = 0
        s.mistakes = 0
        s.promptHeard = false
        s.pendingAudio = nil
        s.exploring = false
    }

    private func decide(_ correct: Bool, misplaced: Bool = false, object: RoomObject,
                        state s: inout P42Snapshot, context: EventContext, feedback: inout String) -> String {
        // Text/demo provide a deliberate non-listening route if audio is unusable.
        // Opening the help menu or peeking at an unrelated word is not one.
        guard s.promptHeard || s.hint >= 5 else {
            feedback = "先听完提示，再操作。也可以查看文字或跳过。"
            return "beforeAudio"
        }
        if !correct {
            s.mistakes += 1
            if misplaced {
                s.hint = max(s.hint, 3)
                s.selection = nil
                feedback = "On the desk."
                return "wrongPosition"
            }
            feedback = "That’s a " + object.rawValue + "."
            return "wrongObject"
        }
        let assessment: P42Assessment
        if s.hint == 7 { assessment = .afterDemo }
        else if !s.promptHeard { assessment = .visualOnly }
        else if s.hint > 0 { assessment = .assisted }
        else if s.mistakes > 0 { assessment = .afterRetry }
        else { assessment = .independentFirst }
        let (id, date, timezone) = context
        let result = P42Result(id: id, node: s.node, assessment: assessment, occurredAt: date,
                               learningDay: s.learningDay(at: date, zone: timezone), timeZoneIdentifier: timezone.identifier)
        s.results.append(result)
        if s.node == .placeBook { s.bookOnDesk = true }
        feedback = s.node == .findBook ? "Yes! That’s the book." : "The book is on the desk."
        advance(&s)
        return "completed"
    }


    private func reduce(_ action: P42Operation, state s: inout P42Snapshot, context: EventContext,
                        feedback: inout String) -> String? {
        switch action {
        case .play(let token, _, _):
            guard !s.exploring, s.node != .finished else { return nil }
            s.pendingAudio = token
            s.promptHeard = false
            return "requested"
        case .finishedAudio(let token, _):
            guard s.pendingAudio == token, !s.exploring,
                  let request = s.events.last(where: {
                      if case .play(let id, _, _) = $0.operation { return id == token }
                      return false
                  }),
                  case let .play(_, slow, replay) = request.operation else { return nil }
            s.pendingAudio = nil
            s.promptHeard = true
            if slow || replay { s.hint = max(s.hint, slow ? 2 : 1) }
            return "heard"
        case .failedAudio(let token), .interrupted(let token):
            guard s.pendingAudio == token else { return nil }
            s.pendingAudio = nil
            s.promptHeard = false
            if case .failedAudio = action {
                feedback = "声音暂不可用。可以重听、查看文字或跳过。"
                return "audioFailed"
            }
            return "interrupted"
        case .explore(let flag):
            guard s.node != .finished, s.exploring != flag else { return nil }
            s.exploring = flag
            s.selection = nil
            return "modeChanged"
        case .inspect(let object):
            guard s.node != .finished else { return nil }
            if object == .book || (s.node == .placeBook && object == .desk) {
                s.hint = max(s.hint, 4)
                return "relatedWord"
            }
            return "unrelatedWord"
        case .hint(let level):
            guard !s.exploring, s.node != .finished, (3...7).contains(level) else { return nil }
            s.hint = max(s.hint, level)
            if level == 7 { s.selection = nil }
            return level == 7 ? "demonstration" : "helpShown"
        case .hideHint:
            guard !s.exploring, s.node != .finished,
                  let visibility = s.events.last(where: { event in
                      guard event.session == s.session, event.node == s.node else { return false }
                      switch event.operation {
                      case .hint, .hideHint: return true
                      default: return false
                      }
                  }), case .hint(let level) = visibility.operation, level < 7 else { return nil }
            // Visibility is reversible; what the learner already saw is not.
            return "helpHidden"
        case .correction(let corrected):
            guard !s.exploring, s.events.contains(where: { $0.id == corrected && $0.session == s.session && $0.node == s.node }),
                  !s.events.contains(where: { $0.operation == .correction(corrected) }) else { return nil }
            feedback = "已标记为误触，原操作记录保留。"
            return "correctedMistap"
        case .restart:
            guard s.node == .finished else { return nil }
            let results = s.results, events = s.events, revision = s.revision
            s = P42Snapshot()
            s.results = results
            s.events = events
            s.revision = revision
            return "newPractice"
        case .skip:
            guard !s.exploring, s.node != .finished else { return nil }
            advance(&s)
            feedback = "已跳过，不计为完成。"
            return "skipped"
        case .blank:
            guard !s.exploring, s.node != .finished else { return nil }
            feedback = "请轻点或拖动可操作的物品。"
            return "outside"
        case .tapped(let object):
            guard !s.exploring, s.node != .finished else { return nil }
            if s.node == .findBook {
                return decide(object == .book, object: object, state: &s, context: context, feedback: &feedback)
            }
            if s.selection == .book {
                if object == .book {
                    s.selection = nil
                    feedback = "已取消选择。"
                    return "deselected"
                }
                return decide(object == .desk, misplaced: object != .desk, object: object,
                              state: &s, context: context, feedback: &feedback)
            }
            if object == .book {
                guard s.promptHeard || s.hint >= 5 else {
                    feedback = "先听完提示，再操作。也可以查看文字或跳过。"
                    return "beforeAudio"
                }
                s.selection = .book
                feedback = "已选中物品。请轻点要放置的位置。"
                return "selected"
            }
            return decide(false, object: object, state: &s, context: context, feedback: &feedback)
        case let .dropped(object, target):
            guard !s.exploring, s.node == .placeBook else { return nil }
            s.selection = nil
            guard let target else {
                feedback = "已回到原位。也可以先点物品，再点位置。"
                return "cancelledDrop"
            }
            return decide(object == .book && target == .desk, misplaced: object == .book && target != .desk,
                          object: object, state: &s, context: context, feedback: &feedback)
        }
    }
}
