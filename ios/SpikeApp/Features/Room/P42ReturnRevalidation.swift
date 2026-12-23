import Foundation
import StudioDomain

/// A retained navigation page is not the owner of the database revision. Only
/// `model.state` may be mutated; the prior summary below is display-only.
struct P42ReturnSync {
    enum Phase:Equatable { case idle, needed, checking, blocked, recap, changed }
    var phase:Phase = .idle
    var ticket=UUID()
    var anchor:P42FormalState?
    var archived=false
    var note:String?
    var blocksActions:Bool { [.needed,.checking,.blocked].contains(phase) }
    var showsSurface:Bool { phase != .idle }
}

@MainActor extension P42ListeningModel {
    private func retainReturnedSummary() {
        guard returnSync.anchor == nil, let c=course,let s=state, revision>0,
              s.feedback == nil,s.node(c)==nil,!s.results.isEmpty else{return}
        returnSync.anchor=s
        recapEntry = .waiting;recapCommittedSession=nil
    }

    // Called synchronously when covered. No DB I/O, no new progress or reward.
    func flagReturnCheck(retainSummary:Bool=true) {
        guard state != nil || loading else{return}
        if retainSummary { retainReturnedSummary() }
        if rejectedSave && returnSync.phase == .blocked { return }
        returnSync.ticket=UUID(); returnSync.phase = .needed
    }

    func noteReturnConflict() {
        retainReturnedSummary()
        returnSync.ticket=UUID();returnSync.phase = .blocked
        returnSync.note="另一处练习已更新。本次操作没有写入。请先核对已保存的位置，再决定是否重新操作。"
    }

    func checkReturnIfNeeded(retry:Bool=false) {
        guard mounted,visible,(state != nil || loading),(returnSync.phase == .needed || (retry && returnSync.phase == .blocked)) else{return}
        let ticket=UUID();returnSync.ticket=ticket;returnSync.phase = .checking
        Task { @MainActor [weak self] in
            guard let self else{return}
            // A locally accepted operation is allowed to finish; never discard or
            // retry a pending storage failure as part of navigation.
            while self.busy || self.loading || !self.queue.isEmpty {
                guard self.returnCheckIsLive(ticket) else{return}
                if self.failure != nil { self.returnSync.phase = .needed;return }
                try? await Task.sleep(nanoseconds:10_000_000)
            }
            guard self.returnCheckIsLive(ticket) else{return}
            if self.failure != nil || self.pending != nil {
                self.returnSync.phase = .needed
                return
            }
            let prior=self.revision,priorSession=self.state?.session
            do {
                let raw=try await self.workspace.listeningLoad()
                guard self.returnCheckIsLive(ticket) else{return}
                guard self.revision==prior, self.state?.session==priorSession, !self.busy,
                      self.pending==nil,let c=self.course else{throw P42FormalCourse.Issue.unsupported}
                if raw == nil {
                    guard prior==0 else{throw P42FormalCourse.Issue.unsupported}
                    if retry { self.rejectedSave=false }
                    self.returnSync=P42ReturnSync();return
                }
                guard let raw,raw.revision>=prior else{throw P42FormalCourse.Issue.unsupported}
                let latest=try P42RoomRead.snapshot(raw.payload,session:raw.sessionID,version:raw.courseVersion,course:c)
                let changed=raw.revision != prior || latest.session != priorSession
                if changed {
                    self.installRevalidatedSnapshot(latest,revision:raw.revision)
                }
                if let retained=self.returnSync.anchor,retained.session != latest.session {
                    var persisted=false
                    if let bytes=latest.bookmarks?[retained.group] {
                        let saved=try JSONDecoder().decode(P42FormalState.self,from:bytes)
                        if saved.session==retained.session && saved.group==retained.group &&
                           saved.valid(for:c) && saved.node(c)==nil && saved.feedback==nil {
                            self.returnSync.anchor=saved;persisted=true
                        }
                    }
                    self.returnSync.archived=persisted;self.returnSync.phase = .recap
                } else if changed,priorSession != nil,priorSession != latest.session {
                    self.returnSync.phase = .changed
                } else {
                    self.returnSync=P42ReturnSync()
                }
                if retry { self.rejectedSave=false }
            } catch {
                guard self.returnCheckIsLive(ticket) else{return}
                self.returnSync.phase = .blocked
                self.returnSync.note="暂时无法核对最新进度，未修改原来的小结或其他练习。"
            }
        }
    }
    private func returnCheckIsLive(_ ticket:UUID)->Bool {
        mounted && visible && !Task.isCancelled && returnSync.ticket==ticket && returnSync.phase == .checking
    }
    func showRevalidatedCurrent() {
        guard ready,mounted,visible,[.recap,.changed].contains(returnSync.phase) else{return}
        returnSync=P42ReturnSync();recapEntry = .waiting;recapCommittedSession=nil
    }

    /// Explicit restart, never an automatic restoration write. The confirmation
    /// applies ONLY to the precise database revision and retained session it showed.
    func restartReturnedSummary(expected:Int, anchorID:UUID, replace:Bool=false, stillRequested:@escaping ()->Bool = {true}) async -> P42EntryResult {
        guard stillRequested(),mounted,visible,ready,returnSync.phase == .recap,let retained=returnSync.anchor,
              retained.session==anchorID,let state,let course else{return .unavailable("请先核对已保存的位置。")}
        let lease=presentation,ticket=returnSync.ticket,sid=state.session
        func live()->Bool {
            stillRequested() && mounted && visible && presentation==lease && returnSync.ticket==ticket &&
            !Task.isCancelled && returnSync.phase == .recap && self.state?.session==sid && revision==expected && ready
        }
        do {
            let raw=try await workspace.listeningLoad()
            guard live() else{return .unavailable("页面或练习已变化，请重新选择。")}
            guard raw?.revision == expected,raw?.sessionID == sid else{
                noteReturnConflict();return .unavailable("练习已有变化，请重新核对。")
            }
            let group=retained.group
            var ids=["review","card"].contains(group) ? retained.results.map(\.taskID) : []
            let destination:P42FormalState?
            if state.group==group {destination=state}
            else if let bytes=state.bookmarks?[group] { destination=try JSONDecoder().decode(P42FormalState.self,from:bytes) }
            else {destination=nil}
            func unfinished(_ s:P42FormalState)->Bool { s.feedback != nil || s.node(course) != nil }
            if !replace && ((state.group=="card" && unfinished(state)) || destination.map(unfinished)==true) {
                return .confirmReplace("重新练习会替换未结束的这组练习位置，已经完成的记录保留。也可以继续当前练习。")
            }
            if group=="random" {
                let known=try await workspace.listeningPracticedTaskIDs(validTaskIDs:Set(course.allNodes.map(\.id)))
                guard live() else{return .unavailable("页面或练习已变化，请重新选择。")}
                var rng=SystemRandomNumberGenerator()
                ids=state.challenge(known:course.availableChallengeIDs(known),course:course,using:&rng)
            }
            guard live(), !(["review","card","random"].contains(group) && ids.isEmpty) else{return .unavailable("本组暂时没有可练的题目。")}
            if group=="card" && state.group=="card" {
                // Replace a linked card only after the explicit confirmation above.
                // Unpark/park its real parent WITHIN ONE candidate transaction. Do
                // not publish an intermediate parent or relabel a card as a review.
                guard let parent=state.parentMode,state.bookmarks?[parent] != nil,ids.count==1 else{
                    return .unavailable("原词卡的返回位置暂时不能核验，当前练习保持不变。")
                }
                stop("modeChanged")
                let taskID=ids[0]
                submit(entryOrigin:.recap) { current,facts in
                    guard stillRequested(),self.mounted,self.visible,self.presentation==lease,
                          self.returnSync.ticket==ticket,current.session==sid,current.group=="card" else{return}
                    var proposed=current
                    guard proposed.switchMode(parent,course:course),
                          proposed.switchMode("card",course:course,ids:[taskID],restart:true),
                          proposed.valid(for:course) else{return}
                    current=proposed
                    facts.append(.init(attemptID:current.attempt.id,taskID:taskID,kind:"practiceEntry",detail:"card"))
                    if let preset=current.layoutPresetNotice {
                        facts.append(.init(attemptID:current.attempt.id,taskID:taskID,kind:"practiceLayoutChanged",detail:preset))
                    }
                }
            } else { changeDeck(group,ids:ids,restart:true,stillRequested:stillRequested,entryOrigin:.recap) }
            while busy || !queue.isEmpty {
                guard stillRequested(),visible,mounted,presentation==lease,!Task.isCancelled,failure==nil else{return .unavailable("未确认切换，请重新读取。")}
                try? await Task.sleep(nanoseconds:10_000_000)
            }
            guard stillRequested(),visible,mounted,presentation==lease,returnSync.ticket==ticket,!Task.isCancelled,
                  failure==nil,self.state?.group==group,self.state?.session != sid else{return .unavailable("本次切换未确认。")}
            returnSync=P42ReturnSync();recapCommittedSession=nil;return .ready
        } catch {
            guard live() else{return .unavailable("页面或练习已变化。")}
            noteReturnConflict();return .unavailable("无法核对已保存的位置，本次未切换。")
        }
    }
}
