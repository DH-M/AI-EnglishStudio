import Foundation
import StudioDomain

/// The main actor may cancel a link before the workspace actor accepts it.
/// Once claimed, the synchronous CAS sequence is allowed to settle; a cancel
/// cannot roll back a successful write or let a later task start it again.
final class P42LinkedLaunchPermit:@unchecked Sendable {
    private enum State:Equatable {case pending,claimed,cancelled}
    private let lock=NSLock()
    private var state=State.pending
    func claim()->Bool {
        lock.lock();defer{lock.unlock()}
        guard state == .pending else{return false}
        state = .claimed;return true
    }
    func cancelBeforeClaim()->Bool {
        lock.lock();defer{lock.unlock()}
        guard state == .pending else{return false}
        state = .cancelled;return true
    }
}

extension StudioWorkspace {
    /// Explicit learner choice only. Browsing a card calls recordRoomExploration instead.
    /// Restore/resume is a CAS operation; a concurrent formal session is never overwritten.
    func beginLinkedRoomPractice(object:String, task:String, permit:P42LinkedLaunchPermit?=nil) throws {
        guard permit?.claim() ?? true else{throw CancellationError()}
        let c = try P42FormalCourse.load()
        guard let t = c.allNodes.first(where:{$0.id == task && $0.target == object}),
              t.action == "find" || (c.item(object)?.movable == true && ["pickup","place"].contains(t.action))
        else { throw Issue.fixture }
        let prior = try listeningLoad()
        var s=P42FormalState(version:c.version)
        var rev=prior?.revision ?? 0
        if let prior {
            let saved=try JSONDecoder().decode(P42FormalState.self,from:prior.payload)
            guard saved.session==prior.sessionID,saved.courseVersion==prior.courseVersion else {throw Issue.fixture}
            s=try saved.upgraded(to:c)
            guard s.valid(for:c) else {throw Issue.fixture}
            if s.group == "card", s.order == [task], s.node(c) != nil || s.feedback != nil { return }
            if s.group == "card", s.node(c) != nil || s.feedback != nil { throw Issue.conflictingCopy }
            // Record stale output with the ORIGINAL session/attempt, not the new card's
            // session. Retry after a later failure cannot close or credit it a second time.
            if let interrupted=s.consumeInterruptedPlayback(reason:"linkedPractice") {
                rev=try listeningSave(expected:rev,sessionID:s.session,courseVersion:s.courseVersion,
                    payload:JSONEncoder().encode(s),facts:[interrupted])
            }
            if s.group == "card" {
                guard let parent=s.parentMode,s.switchMode(parent,course:c) else {throw Issue.conflictingCopy}
            }
            if let n=s.node(c), s.feedback == nil, c.cardApplies(object,to:n), !s.attempt.help.contains("card") {
                s.attempt.help.insert("card");s.attempt.permits.insert("card")
                rev=try listeningSave(expected:rev,sessionID:s.session,courseVersion:c.version,
                                      payload:JSONEncoder().encode(s),facts:[.init(attemptID:s.attempt.id,
                                        taskID:n.id,kind:"helpPresented",detail:"card")])
            }
        }
        guard s.switchMode("card",course:c,ids:[task],restart:true),s.valid(for:c) else {throw Issue.fixture}
        var facts=[ListeningFact(attemptID:s.attempt.id,taskID:task,kind:"practiceEntry",detail:"card")]
        if let preset=s.layoutPresetNotice {
            facts.append(.init(attemptID:s.attempt.id,taskID:task,kind:"practiceLayoutChanged",detail:preset))
        }
        _=try listeningSave(expected:rev,sessionID:s.session,courseVersion:c.version,
                            payload:JSONEncoder().encode(s),facts:facts)
    }
}
