import Foundation

/// Entry is an explicit learner choice. Resuming is always read-only and silent.
enum P42EntryResult: Equatable {
    case ready, confirmReplace(String), unavailable(String)
}
@MainActor extension P42ListeningModel {
    func applyEntry(_ entry:P42PracticeEntry, replace:Bool=false, stillRequested:@escaping ()->Bool = {true}) async -> P42EntryResult {
        return await applyEntry(entry, replace:replace, stillRequested:stillRequested, queryKnown:{ ids in
            try await self.workspace.listeningPracticedTaskIDs(validTaskIDs:ids)
        })
    }

    /// Only the read dependency is injectable. Both the landing menu and in-lesson
    /// picker execute this identical authorization-to-mutate check after suspension.
    func applyEntry(_ entry:P42PracticeEntry, replace:Bool, stillRequested:@escaping ()->Bool = {true},
                    queryKnown:(Set<String>) async throws -> Set<String>) async -> P42EntryResult {
        guard !Task.isCancelled, stillRequested(), mounted, visible, ready, let c=course, let current=state else { return .unavailable("暂时无法读取已保存的位置。") }
        let group:String, supplied:[String]
        switch entry {
        case .resume: return .ready
        case .core: group="core"; supplied=[]
        case .words: group="words"; supplied=[]
        case .extensions: group="extension"; supplied=[]
        case .random: group="random"; supplied=[]
        case .review(let ids): group="review"; supplied=ids
        }
        let rev=revision, lease=presentation, intent=paceIntent
        func mayCommit() -> Bool {
            !Task.isCancelled && stillRequested() && mounted && visible && ready && presentation==lease && revision==rev && paceIntent==intent &&
                state?.session==current.session && state?.attempt.id==current.attempt.id
        }
        var target:P42FormalState?
        if current.group == group { target=current }
        else if let raw=current.bookmarks?[group] {
            guard let stored=try? JSONDecoder().decode(P42FormalState.self,from:raw),
                  stored.group==group, stored.valid(for:c) else { return .unavailable("这组练习的位置无法核验，未覆盖旧记录。") }
            target=stored
        }
        let inFlight = target.map { $0.feedback != nil || $0.node(c) != nil } ?? false
        let differentReview = group=="review" && target?.order != supplied && !supplied.isEmpty
        // An unfinished card deck is deliberately bounded to one level by switchMode.
        // Surface that consequence; never replace another deck's position on a mere tap.
        if !replace && ((current.group=="card" && current.group != group && (current.node(c) != nil || current.feedback != nil)) || (inFlight && differentReview)) {
            return .confirmReplace("切换后将离开原来未结束的关联或待练任务，已经完成的操作和记录会保留。")
        }
        if current.group == group && inFlight && !differentReview { return .ready }
        var ids=supplied
        let restart = !inFlight || differentReview
        if group=="random" && restart {
            do {
                let known=try await queryKnown(Set(c.allNodes.map(\.id)))
                guard mayCommit() else { return .unavailable("练习位置已变化，请重新进入。") }
                var rng=SystemRandomNumberGenerator()
                ids=current.challenge(known:c.availableChallengeIDs(known),course:c,using:&rng)
                if ids.isEmpty { return .unavailable("先亲自完成一条听力练习，再来试试随机挑战。") }
            } catch { return .unavailable("暂时无法核对已练任务。原有记录保留。") }
        }
        guard mayCommit() else { return .unavailable("练习位置已变化，请重新进入。") }
        if group=="review" && restart && ids.isEmpty { return .unavailable("还没有待练任务。可以先练听单词或听句子。") }
        changeDeck(group,ids:ids,restart:restart,stillRequested:stillRequested)
        while busy && failure==nil && visible && presentation==lease && !Task.isCancelled {
            try? await Task.sleep(nanoseconds:10_000_000)
        }
        guard visible, presentation==lease, !Task.isCancelled, failure==nil, state?.group==group else { return .unavailable("这组练习暂未打开。原有进度保留。") }
        return .ready
    }

    func settleForHome() async -> Bool {
        if mounted || visible { leavePresentation("home") }
        while (busy || !queue.isEmpty) && failure==nil && !Task.isCancelled {
            try? await Task.sleep(nanoseconds:10_000_000)
        }
        // A read-only validation error alone has nothing to discard. An actual rejected
        // write must never be reported as safely settled just because its CAS batch is nil.
        return pending==nil && !rejectedSave && (failure==nil || state==nil) && !Task.isCancelled
    }
}
