import Foundation
import StudioDomain

/// The result and (for the four core items only) its unique award are already saved.
/// The next attempt stays hidden until this second, non-rewarding transition commits.
struct P42FeedbackCheckpoint: Codable, Equatable {
    enum Phase: String, Codable { case feedback, waiting }
    let session, completedAttempt, nextAttempt: UUID
    let taskID: String
    var phase: Phase = .feedback
    var remaining: Double = 0.8

    func matches(_ s: P42FormalState, course: P42FormalCourse) -> Bool {
        guard session == s.session, nextAttempt == s.attempt.id,
              let r = s.results.last, r.taskID == taskID, r.attempt.id == completedAttempt,
              r.outcome != "skipped", r.outcome != "alreadyThere",
              course.allNodes.contains(where: { $0.id == taskID }),
              remaining.isFinite, (0...0.8).contains(remaining) else { return false }
        return true
    }
}

/// Uses monotonic time; suspending a wait never consumes time in the background.
struct P42QuietBeat: Equatable {
    let ticket: UUID
    let deadline: TimeInterval
    init(remaining: TimeInterval, now: TimeInterval) {
        ticket = UUID()
        deadline = now + min(0.8, max(0, remaining))
    }
    func remaining(at now: TimeInterval) -> TimeInterval { min(0.8, max(0, deadline - now)) }
}

@MainActor
extension P42ListeningModel {
    var feedbackNode: Node? {
        guard let id = state?.feedback?.taskID else { return nil }
        return course?.allNodes.first { $0.id == id }
    }
    var canAct: Bool {
        guard let s = state, s.feedback == nil else { return false }
        return s.eligible || earlySelection == s.attempt.id || (s.attempt.active?.entry == "prompt" && s.attempt.active?.source != nil)
    }
    func cancelBeat() {
        beatTask?.cancel(); beatTask = nil; beat = nil
    }
    /// App background/route loss, opening help, or an explicit pause stop automation.
    /// An outstanding commit may finish, but its after-action cannot restart audio.
    func holdPace() {
        paceIntent = UUID()
        let old = beat
        cancelBeat()
        guard let old, let g = state?.feedback, g.phase == .waiting else { return }
        let left = old.remaining(at:ProcessInfo.processInfo.systemUptime)
        submit { s,_ in
            guard s.feedback?.completedAttempt == g.completedAttempt, s.feedback?.phase == .waiting else { return }
            s.feedback?.remaining = left
        }
    }
    func resumeFeedback(slow:Bool=false, automatic:Bool=false) {
        guard ready, visible, let g = state?.feedback, let t = feedbackNode else { return }
        if g.phase == .waiting { scheduleBeat(g); return }
        if playingEntry == "feedback" && playing == "paused" { pauseOrResume(); return }
        let intent = paceIntent
        play(t.correctFeedbackAudioID,task:t.id,entry:"feedback",slow:slow,trigger:automatic ? "systemCorrect" : (slow ? "userSlowFeedback" : "userCorrectFeedback"),then:{ [weak self] in
            guard let self, self.visible, self.paceIntent == intent, let gate = self.state?.feedback,
                  gate.completedAttempt == g.completedAttempt, gate.phase == .waiting else { return }
            self.scheduleBeat(gate,physicalEnd:self.lastPhysicalEnd)
        })
    }
    func replayFeedback(slow:Bool) {
        guard ready, let g = state?.feedback else { return }
        stop("feedbackReplay")
        let intent = paceIntent
        submit({ s,f in
            guard s.feedback?.completedAttempt == g.completedAttempt else { return }
            s.feedback?.phase = .feedback; s.feedback?.remaining = 0.8
            f.append(.init(attemptID:g.completedAttempt,taskID:g.taskID,kind:"feedbackReplayRequested",detail:slow ? "0.8" : "1.0"))
        },after:{ [weak self] in
            guard let self, self.visible, self.paceIntent == intent else { return }
            self.resumeFeedback(slow:slow)
        })
    }
    func scheduleBeat(_ g: P42FeedbackCheckpoint, physicalEnd:TimeInterval?=nil) {
        guard visible, g.phase == .waiting, state?.feedback == g, beat == nil else { return }
        let now = ProcessInfo.processInfo.systemUptime
        // Subtract time spent committing the genuine end receipt. A slow durable store
        // must never cause an early advance or add a second 0.8-second wait.
        let left = max(0,g.remaining - (physicalEnd.map { max(0,now-$0) } ?? 0))
        let b = P42QuietBeat(remaining:left, now:now)
        beat = b
        beatTask = Task { @MainActor [weak self] in
            do { try await Task.sleep(nanoseconds:UInt64(left * 1_000_000_000)) }
            catch { return }
            guard let self, self.visible, self.beat?.ticket == b.ticket,
                  self.state?.feedback?.completedAttempt == g.completedAttempt else { return }
            self.cancelBeat()
            self.advanceAfterFeedback(g, explicit:false)
        }
    }
    func recordResultTranslation(task:String,attempt:UUID,clip:String) {
        submit { s,f in
            guard s.results.contains(where: { $0.attempt.id == attempt && $0.taskID == task }) else { return }
            f.append(.init(attemptID:attempt,taskID:task,kind:"reviewTranslationShown",detail:clip))
        }
    }
    /// Explicit continue is also usable without a local voice. It is never an audio receipt.
    func advanceAfterFeedback(_ g:P42FeedbackCheckpoint, explicit:Bool) {
        guard visible, (!explicit || ready), state?.feedback?.completedAttempt == g.completedAttempt,
              let course else { return }
        if explicit { stop("explicitContinue") }
        let intent = paceIntent
        submit({ s,f in
            guard self.visible, self.paceIntent == intent, let gate = s.feedback, gate.completedAttempt == g.completedAttempt, gate.nextAttempt == s.attempt.id,
                  explicit || gate.phase == .waiting else { return }
            s.feedback = nil
            if s.prepareNext(in:course), let next = s.node(course) {
                f.append(.init(attemptID:s.attempt.id,taskID:next.id,kind:"practiceLayoutChanged",detail:s.layoutPresetNotice ?? ""))
            }
            f.append(.init(attemptID:g.completedAttempt,taskID:g.taskID,kind:explicit ? "feedbackContinued" : "feedbackAdvanced"))
        },after:{ [weak self] in
            guard let self, self.visible, self.paceIntent == intent else { return }
            self.clearPresentation()
            guard let next = self.node else { self.engagedSince = nil; return }
            self.play(next.audioID,task:next.id,entry:"prompt",trigger:"systemFirst")
        })
    }
}
