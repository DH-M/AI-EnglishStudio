import Foundation

/// Entry is an explicit learner choice. Resuming is always read-only and silent.
enum P42EntryResult: Equatable {
    case ready, confirmReplace(String), unavailable(String)
}

// One explicit selection has one ticket. A stale callback cannot finish a newer
// request, even when the underlying read is not cancellable.
enum P42EntryOrigin:Equatable { case landing, picker, recap }
struct P42EntryLease:Equatable {
    let presentation:UUID,revision:Int,session:UUID?,attempt:UUID?
}
enum P42EntryPhase:Equatable {
    case waiting, opening(UUID), result(P42EntryResult), interrupted
    static let interruptedMessage="打开练习时音频或页面发生变化。已保存的位置会保留；准备好后可主动重试或回首页。"
    var isOpening:Bool { if case .opening = self {return true};return false }
    var needsInvalidation:Bool {
        if case .result(.confirmReplace) = self {return true}
        return isOpening
    }
}
@MainActor extension P42ListeningModel {
    var entryLease:P42EntryLease { .init(presentation:presentation,revision:revision,session:state?.session,attempt:state?.attempt.id) }
    func retryInterruptedRead() {
        guard mounted,visible,!loading,state==nil,landingEntry == .interrupted else{return}
        landingEntry = .waiting;load()
    }
    func entryPhase(_ origin:P42EntryOrigin)->P42EntryPhase {
        switch origin {case .landing:return landingEntry;case .picker:return pickerEntry;case .recap:return recapEntry}
    }
    func setEntryPhase(_ phase:P42EntryPhase,origin:P42EntryOrigin) {
        switch origin {case .landing:landingEntry=phase;case .picker:pickerEntry=phase;case .recap:recapEntry=phase}
    }

    // Synchronous on the same actor as the presentation invalidation. Never wait
    // for invalidated I/O to respond before showing the terminal interrupted state.
    func interruptEntries(includeWaiting:Bool=true)->Bool {
        var affected=false
        for origin in [P42EntryOrigin.landing,.picker,.recap] {
            let current=entryPhase(origin)
            if current.needsInvalidation || (includeWaiting && origin == .landing && current == .waiting) {
                setEntryPhase(.interrupted,origin:origin);affected=true
            }
        }
        return affected
    }
    func cancelEntry(_ origin:P42EntryOrigin) {
        guard entryPhase(origin).needsInvalidation else{return}
        setEntryPhase(.interrupted,origin:origin)
        reconcileInterruptedEntry()
    }
    func reconcileInterruptedEntry() {
        // An accepted transaction may still be awaiting its acknowledgment.
        // The existing read-only return barrier waits for it, then checks the
        // durable snapshot. Do not replay the selection or lower a CAS barrier.
        guard mounted,visible,state != nil,!loading,
              !returnSync.blocksActions else{return}
        // Remounting a retained demo panel must not generate a new onAppear
        // presentation or automatic demo. Stored help/evidence is unchanged.
        clearPresentation()
        flagReturnCheck(retainSummary:false)
        checkReturnIfNeeded()
    }
    func openEntry(_ entry:P42PracticeEntry,origin:P42EntryOrigin,replace:Bool=false,expectedLease:P42EntryLease?=nil) async {
        if replace {
            guard case .result(.confirmReplace) = entryPhase(origin) else{return}
        }
        _=await runEntry(origin,expectedLease:expectedLease) { live in
            await self.applyEntry(entry,replace:replace,stillRequested:live)
        }
    }
    func runEntry(_ origin:P42EntryOrigin,expectedLease:P42EntryLease?=nil,operation:(_ live:@escaping ()->Bool) async->P42EntryResult) async -> P42EntryResult? {
        guard mounted,visible,ready,!Task.isCancelled,!entryPhase(origin).isOpening,
              expectedLease == nil || expectedLease == entryLease else{return nil}
        if origin == .recap,recapCommittedSession != nil {return nil}
        let ticket=UUID(),lease=presentation
        if origin == .recap {recapCommittedSession=nil}
        setEntryPhase(.opening(ticket),origin:origin)
        func live()->Bool {
            !Task.isCancelled && self.mounted && self.visible && self.presentation==lease &&
            self.entryPhase(origin) == .opening(ticket)
        }
        let outcome=await operation(live)
        guard entryPhase(origin) == .opening(ticket) else{return nil}
        guard live() else{
            setEntryPhase(.interrupted,origin:origin);reconcileInterruptedEntry();return nil
        }
        setEntryPhase(.result(outcome),origin:origin)
        return outcome
    }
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
        while (busy || !queue.isEmpty) && failure==nil && stillRequested() && mounted && visible && presentation==lease && !Task.isCancelled {
            try? await Task.sleep(nanoseconds:10_000_000)
        }
        guard stillRequested(), mounted, visible, presentation==lease, !Task.isCancelled, failure==nil, !returnSync.blocksActions, state?.group==group else { return .unavailable("这组练习暂未打开。原有进度保留。") }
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
