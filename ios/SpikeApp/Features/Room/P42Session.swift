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
    private var liveDemo: UUID?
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
        if let interrupted = snapshot.pendingAudio { submit(.audioInterrupted(interrupted, reason: .restoreOrphan)) }
    }

    func playbackBegan(slow: Bool = false, replay: Bool = false,
                       trigger: P42PlaybackTrigger = .primary) -> UUID? {
        guard !snapshot.exploring, snapshot.node != .finished, failure == nil else { return nil }
        interrupt(reason: .replacement)
        let token = UUID()
        // Compatibility with the old replay button's intent, not its old H1 decision.
        let origin: P42PlaybackTrigger = replay && trigger == .primary ? .userReplay : trigger
        guard submit(.playRequested(token, slow: slow, trigger: origin)) else { return nil }
        liveAudio = token
        return token
    }

    @discardableResult
    func playbackStarted(_ token: UUID, source: String, rate: Double) -> Bool {
        guard token == liveAudio, snapshot.pendingAudio == token, rate.isFinite,
              rate > 0, ["bundled", "installedVoice"].contains(source),
              snapshot.playbackState == .requested else { return false }
        return submit(.audioStarted(token, source: source, rate: rate))
    }

    func playbackFinished(_ token: UUID, source: String = "bundled") {
        guard token == liveAudio, snapshot.pendingAudio == token,
              snapshot.currentEvents.contains(where: {
                  if case let .audioStarted(started, actualSource, _) = $0.operation {
                      return started == token && actualSource == source
                  }
                  return false
              }) else { return }
        liveAudio = nil
        submit(.finishedAudio(token, source: source))
    }

    func playbackFailed(_ token: UUID) {
        guard token == liveAudio, snapshot.pendingAudio == token else { return }
        liveAudio = nil
        submit(.failedAudio(token))
    }
    func interrupt(reason: P42InterruptionReason = .userAction) {
        guard let token = liveAudio else { return }
        liveAudio = nil
        submit(.audioInterrupted(token, reason: reason))
    }

    func tap(_ object: RoomObject) {
        if (snapshot.node == .findBook && object == .book) ||
            (snapshot.node == .placeBook && snapshot.selection == .book && object == .desk) {
            closePlaybackBeforeCorrectAction()
        }
        submit(.tapped(object))
    }
    func drop(_ object: RoomObject, on target: RoomObject?) {
        if snapshot.node == .placeBook && object == .book && target == .desk {
            closePlaybackBeforeCorrectAction()
        }
        submit(.dropped(object, target))
    }

    private func closePlaybackBeforeCorrectAction() {
        // A previously eligible answer may arrive while a subsequent prompt is
        // playing; close that instance in this node before saving the result.
        guard !snapshot.exploring, snapshot.currentEvidence.permitsAnswer else { return }
        interrupt(reason: .replacement)
    }
    func backgroundTap() { submit(.blank) }
    @discardableResult
    func requestHint(_ level: Int) -> Bool { submit(.hintRequested(level)) }

    @discardableResult
    func recordHintPresented(_ level: Int) -> Bool { submit(.hintPresented(level)) }

    // Synchronous callers can save the request and its authorized inline render together.
    func setHint(_ level: Int) {
        if requestHint(level) { recordHintPresented(level) }
    }

    func requestDemonstration() -> UUID? {
        guard liveDemo == nil else { return nil }
        let token = UUID()
        guard submit(.demoRequested(token)) else { return nil }
        liveDemo = token
        return token
    }

    @discardableResult
    func demonstrationPresented(_ token: UUID) -> Bool {
        guard token == liveDemo else { return false }
        if snapshot.currentEvents.contains(where: { $0.operation == .demoPresented(token) }) {
            return true
        }
        return submit(.demoPresented(token))
    }

    func demonstrationCompleted(_ token: UUID) {
        guard token == liveDemo else { return }
        liveDemo = nil
        submit(.demoCompleted(token))
    }

    // A cancelled request never marks H7. A cancelled presentation never erases H7.
    func cancelDemonstration() { liveDemo = nil }

    func hideHint() { submit(.hideHint) }
    func setExploring(_ value: Bool) {
        guard snapshot.node != .finished, snapshot.exploring != value else { return }
        interrupt()
        cancelDemonstration()
        submit(.explore(value))
    }
    func inspect(_ object: RoomObject) { submit(.wordRequested(object)) }

    @discardableResult
    func recordWordPresented(_ object: RoomObject) -> Bool { submit(.wordPresented(object)) }

    @discardableResult
    func recordPositionFeedbackPresented() -> Bool { submit(.positionFeedbackPresented) }
    func skip() { interrupt(); cancelDemonstration(); submit(.skip) }
    func restartPractice() { guard snapshot.node == .finished else { return }; submit(.restart) }
    func correctMistap() {
        let relevant = snapshot.currentEvents
        guard let event = relevant.last(where: { ["wrongObject", "wrongPosition"].contains($0.outcome) }),
              !relevant.contains(where: { $0.operation == .correction(event.id) }) else { return }
        submit(.correction(event.id))
    }
    func retrySave() {
        guard let (old, next, event, feedback) = pending else { reloadSaved(); return }
        // A render denied by failed storage never happened. Do not manufacture an
        // exposure on a later retry: discard the rejected render and let the UI
        // reopen it explicitly. A saved presentation is never removed.
        switch event.operation {
        case .hintPresented, .wordPresented, .demoPresented, .positionFeedbackPresented:
            reloadSaved()
            return
        default: break
        }
        save(old: old, next: next, event: event, feedback: feedback)
        // Retrying a failed "start" must not impersonate physical playback.
        if failure == nil, snapshot.pendingAudio != nil, liveAudio == nil,
           let orphan = snapshot.pendingAudio { submit(.audioInterrupted(orphan, reason: .restoreOrphan)) }
    }

    /// Explicit recovery of a concurrently saved checkpoint, never an implicit reset.
    func reloadSaved() {
        cancelDemonstration()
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
            if let orphan = disk.pendingAudio { submit(.audioInterrupted(orphan, reason: .restoreOrphan)) }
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
                               beforeDesk: old.bookOnDesk, afterDesk: next.bookOnDesk, outcome: outcome, factsVersion: 2)
        next.schema = 2
        next.revision += 1
        next.events.append(event)
        save(old: old, next: next, event: event, feedback: feedback)
        return failure == nil
    }

    private func save(old: P42Snapshot, next: P42Snapshot, event: P42Receipt, feedback: String) {
        do {
            snapshot = try store.commit(next, from: old, event: event)
            if snapshot.session != old.session || snapshot.node != old.node { liveDemo = nil }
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
        let evidence = s.currentEvidence
        guard evidence.permitsAnswer else {
            feedback = "先听完提示，再操作。也可以查看文字或跳过。"
            return "beforeAudio"
        }
        if !correct {
            s.mistakes += 1
            if misplaced {
                s.selection = nil
                feedback = "没有放到目标位置。书已回原处，可以再试。"
                return "wrongPosition"
            }
            feedback = "That’s a " + object.rawValue + "."
            return "wrongObject"
        }
        let (id, date, timezone) = context
        let result = P42Result(id: id, node: s.node, assessment: evidence.assessmentForCorrectAction, occurredAt: date,
                               learningDay: s.learningDay(at: date, zone: timezone), timeZoneIdentifier: timezone.identifier,
                               evidence: evidence)
        s.results.append(result)
        if s.node == .placeBook { s.bookOnDesk = true }
        feedback = s.node == .findBook ? "Yes! That’s the book." : "The book is on the desk."
        advance(&s)
        return "completed"
    }


    private func reduce(_ action: P42Operation, state s: inout P42Snapshot, context: EventContext,
                        feedback: inout String) -> String? {
        switch action {
        case .play, .inspect, .hint, .interrupted:
            return nil // v1 decode only
        case .playRequested(let token, _, _):
            guard !s.exploring, s.node != .finished, s.pendingAudio == nil else { return nil }
            s.pendingAudio = token
            return "requested"
        case .audioStarted(let token, _, _):
            guard s.pendingAudio == token, !s.exploring, s.playbackState == .requested else { return nil }
            return "started"
        case .finishedAudio(let token, _):
            guard s.pendingAudio == token, !s.exploring, s.playbackState == .started,
                  let request = s.currentEvents.last(where: {
                      if case let .playRequested(id, _, _) = $0.operation { return id == token }
                      return false
                  }),
                  case let .playRequested(_, slow, trigger) = request.operation else { return nil }
            let earlierCompleted = s.currentEvidence.fullPromptCount > 0
            s.pendingAudio = nil
            s.promptHeard = true
            if slow { s.hint = max(s.hint, 2) }
            else if earlierCompleted && trigger != .systemFeedback { s.hint = max(s.hint, 1) }
            return "heard"
        case .failedAudio(let token), .audioInterrupted(let token, _):
            guard s.pendingAudio == token else { return nil }
            s.pendingAudio = nil
            // The latest attempt failed or ended early; earlier natural completions remain.
            s.promptHeard = s.currentEvidence.fullPromptCount > 0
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
        case .wordRequested:
            guard s.node != .finished else { return nil }
            return "wordRequested"
        case .wordPresented(let object):
            guard s.node != .finished, let last = s.currentEvents.last(where: {
                switch $0.operation {
                case .wordRequested, .wordPresented: return true
                default: return false
                }
            }), last.operation == .wordRequested(object) else { return nil }
            if object == .book || (s.node == .placeBook && object == .desk) {
                s.hint = max(s.hint, 4)
                return "relatedWord"
            }
            return "unrelatedWord"
        case .hintRequested(let level):
            guard !s.exploring, s.node != .finished, (3...6).contains(level) else { return nil }
            return "helpRequested"
        case .hintPresented(let level):
            guard !s.exploring, s.node != .finished, (3...6).contains(level),
                  let last = s.currentEvents.last(where: {
                      switch $0.operation {
                      case .hintRequested, .hintPresented: return true
                      default: return false
                      }
                  }), last.operation == .hintRequested(level) else { return nil }
            s.hint = max(s.hint, level)
            return "helpShown"
        case .demoRequested:
            guard !s.exploring, s.node != .finished else { return nil }
            return "demonstrationRequested"
        case .demoPresented(let token):
            guard !s.exploring, s.node != .finished,
                  s.currentEvents.contains(where: { $0.operation == .demoRequested(token) }) else { return nil }
            s.hint = max(s.hint, 7)
            s.selection = nil
            return "demonstrationShown"
        case .demoCompleted(let token):
            guard !s.exploring, s.node != .finished,
                  s.currentEvents.contains(where: { $0.operation == .demoPresented(token) }) else { return nil }
            return "demonstrationCompleted"
        case .positionFeedbackPresented:
            guard !s.exploring, s.node == .placeBook,
                  s.currentEvents.last(where: { $0.outcome == "wrongPosition" || $0.operation == .positionFeedbackPresented })?.outcome
                    == "wrongPosition" else { return nil }
            return "positionFeedbackShown"
        case .hideHint:
            guard !s.exploring, s.node != .finished, s.visibleHintLevel > 0 else { return nil }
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
                let evidence = s.currentEvidence
                guard evidence.permitsAnswer else {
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
