import Foundation

@MainActor
extension P42ListeningModel {
    /// Called only after the native assistant panel actually rendered the original
    /// local range hint. Merely opening/chatting/asking permission earns no facts.
    func assistantRangeWasShown(session:UUID,attempt:UUID) -> Bool {
        guard mounted,visible,practiceContentAvailable,state?.session==session,state?.attempt.id==attempt,
              state?.feedback==nil, let task=node?.id else { return false }
        submit { s,f in
            guard s.session==session,s.attempt.id==attempt,s.feedback==nil else {return}
            s.attempt.permits.insert("range"); s.attempt.help.insert("range")
            f.append(.init(attemptID:attempt,taskID:task,kind:"helpRequested",detail:"range"))
            f.append(.init(attemptID:attempt,taskID:task,kind:"helpPresented",detail:"range"))
        }
        return true
    }
    func requestHelp(_ kind:String) {
        guard ready, state?.feedback == nil, let t = node, let aid = state?.attempt.id else { return }
        stop("helpOpened"); beginActivePractice()
        let text: String
        switch kind { case "english": text = t.englishHelp; case "chinese": text = t.chineseHelp
        case "range": text = t.rangeHelp; case "keyword": text = t.keyword
        case "demo": text = "留意房间里的动作。示范结束后，请你亲自试试。"
        default: return }
        // First store a request; presentation is a separate fact, scoped to this attempt.
        submit({ s,f in
            guard s.attempt.id == aid else { return }
            s.attempt.permits.insert(kind)
            f.append(.init(attemptID:aid,taskID:t.id,kind:"helpRequested",detail:kind))
        }, after:{ self.help = .init(attempt:aid,kind:kind,text:text) })
    }
    func appeared(_ h:Help) {
        guard mounted,visible,!returnSync.blocksActions,displayedHelp==h,state?.feedback == nil, let t = node, state?.attempt.id == h.attempt else { return }
        submit({ s,f in
            guard s.attempt.id == h.attempt else { return }
            s.attempt.help.insert(h.kind)
            f.append(.init(attemptID:h.attempt,taskID:t.id,kind:"helpPresented",detail:h.kind))
            let textNamesTarget = t.instruction.lowercased().split(whereSeparator:{ !$0.isLetter }).contains(Substring(t.target))
            let translatedTarget = self.course?.item(t.target).map { h.text.contains($0.label) } ?? false
            if h.kind == "keyword" || (["english","chinese"].contains(h.kind) && (textNamesTarget || translatedTarget)) {
                f.append(.init(attemptID:h.attempt,taskID:t.id,kind:"answerRevealed",detail:h.kind))
            }
        },after:{
            if h.kind == "demo", self.displayedHelp == h {
                self.play(t.audioID,task:t.id,entry:"demo",trigger:"userDemo",then:{ [weak self] in
                    guard let self, self.displayedHelp == h, self.node?.id == t.id else { return }
                    self.demo = nil
                    self.submit { s,f in
                        guard s.attempt.id == h.attempt, s.feedback == nil else { return }
                        s.attempt.demoFinished = true
                        f.append(.init(attemptID:h.attempt,taskID:t.id,kind:"demoCompleted"))
                    }
                })
                self.demo = t.target
            }
        })
    }
    func disclose(_ kind:String,applies:Bool,after:@escaping ()->Void) {
        beginActivePractice()
        if let g = state?.feedback {
            submit({ s,f in guard s.feedback?.completedAttempt == g.completedAttempt else { return }; f.append(.init(attemptID:g.completedAttempt,taskID:g.taskID,kind:"completedItemReference",detail:kind)) },after:after); return
        }
        guard let aid = state?.attempt.id,let t = node else { return }
        submit({ s,f in
            guard s.attempt.id == aid else { return }
            if applies { s.attempt.permits.insert(kind) }
            f.append(.init(attemptID:aid,taskID:t.id,kind:"helpRequested",detail:kind))
        },after:after)
    }
    func reportPresented(_ kind:String,applies:Bool) {
        if state?.feedback != nil { return }
        if applies { markAid(kind) } else { fact("unrelatedCardPresented",kind) }
    }
    func closeHelp() {
        stop("helpClosed"); help = nil; demo = nil
    }
    func choose(_ object:String) {
        guard ready, let c = course, let t = node, let item = c.item(object) else { return }
        beginActivePractice()
        if exploring {
            stop("cardSwitch")
            disclose("explore",applies:c.cardApplies(object,to:t)) { [weak self] in
                if self?.exploring == true { self?.exploredObject = object }
            }
            return
        }
        guard canAct else {
            if state?.feedback == nil { notice = "先播放这道题，或主动打开文字帮助。"; fact("beforePromptStarted",object) }
            return
        }
        if t.action == "place" {
            if let moving = selected {
                if moving == object { blank(); return }
                let choices = c.zones.filter { $0.destination == object && ($0.relation == "on" || t.group != "core") }
                if choices.count == 1 { land(moving,zone:choices[0]) }
                else if choices.isEmpty { wrong(actual:object,kind:"wrongDestination") }
                else { destinationChoices = choices }
            } else if item.movable { rememberSelection(); selected = object; notice = "已选好物品。点一个位置，或取消。"; fact("objectSelected",object) }
            else { wrong(actual:object,kind:"wrongObject") }
        } else if t.target == object {
            if t.action == "pickup" { rememberSelection(); selected = object; fact("liftPreview",object) }
            else { finish(t) }
        }
        else { wrong(actual:object,kind:"wrongObject") }
    }
    func rememberSelection() {
        if let a = state?.attempt, a.receiptCount == 0, a.active?.entry == "prompt", a.active?.source != nil { earlySelection = a.id }
    }
    func confirmPickup() {
        guard let t = node, t.action == "pickup", selected == t.target, state?.feedback == nil else { return }
        finish(t,zone:"held")
    }
    func drag(_ object:String,to zone:P42FormalCourse.Zone?,other:String?=nil) {
        guard ready,canAct, node?.action == "place", !exploring else { return }
        if let zone { land(object,zone:zone) }
        else if let other, course?.zones.contains(where:{$0.destination == other}) == false { wrong(actual:other,kind:"wrongDestination") }
        else { blank() }
    }
    func land(_ object:String,zone:P42FormalCourse.Zone) {
        guard ready,let t = node,canAct else { return }
        destinationChoices = []; selected = nil
        if object != t.target { wrong(actual:object,kind:"wrongObject"); return }
        guard zone.destination == t.destination, zone.relation == t.relation else {
            wrong(actual:zone.destination,kind:"wrongDestination",zone:zone); return
        }
        finish(t,zone:zone.id)
    }
    func blank() {
        guard state?.feedback == nil else { return }
        earlySelection = nil; selected = nil; destinationChoices = []; notice = "没有移动物品，可以再试一次。"; fact("cancelledGesture")
    }
    func wrong(actual:String,kind:String,zone:P42FormalCourse.Zone?=nil) {
        guard state?.feedback == nil, let t = node, let aid = state?.attempt.id else { return }
        earlySelection = nil; stop("choice"); let intent = paceIntent; selected = nil; destinationChoices = []
        submit({ s,f in
            guard s.attempt.id == aid else { return }
            if let previous = s.attempt.pendingWrong {
                f.append(.init(attemptID:aid,taskID:t.id,kind:"wrongConfirmed",detail:previous)); s.confirmWrong()
            }
            s.attempt.pendingWrong = actual
            f.append(.init(attemptID:aid,taskID:t.id,kind:kind,detail:actual))
            if let zone { f.append(.init(attemptID:aid,taskID:t.id,kind:"chosenDropZone",detail:zone.id)) }
        },after:{
            guard self.paceIntent == intent else { return }
            self.notice = "你点到的是" + (self.course?.item(actual)?.label ?? "另一个位置") + "。可以再听一次。"
            let heard = (self.state?.attempt.receiptCount ?? 0) > 0
            let positionFeedback = zone.flatMap { self.course?.chunk($0.id)?.audioID }
            if let cid = positionFeedback ?? self.course?.item(actual)?.feedbackAudioID {
                self.play(cid,task:t.id,entry:"feedback",trigger:"systemCorrection",then:{ [weak self] in
                    if heard, self?.state?.attempt.id == aid { self?.playPrompt(system:true) }
                })
            } else if heard { self.playPrompt(system:true) }
        })
    }
    func correctMisTap() {
        guard ready,let t = node,let aid = state?.attempt.id else { return }
        submit({ s,f in
            guard s.attempt.id == aid,let previous = s.attempt.pendingWrong else { return }
            s.attempt.pendingWrong = nil; s.attempt.corrected = true
            f.append(.init(attemptID:aid,taskID:t.id,kind:"mistapCorrected",detail:previous))
        },after:{ self.notice = "已更正误触，不计作答错。" })
    }
    func markAid(_ kind:String) {
        guard state?.feedback == nil, let t = node,let aid = state?.attempt.id else { return }
        submit { s,f in
            guard s.attempt.id == aid else { return }
            s.attempt.help.insert(kind)
            f.append(.init(attemptID:aid,taskID:t.id,kind:"helpPresented",detail:kind))
        }
    }
    func finish(_ t:Node,skip:Bool=false,zone:String?=nil) {
        guard ready, let before = state, before.feedback == nil, let c = course, skip || canAct else { return }
        beginActivePractice()
        let aid = before.attempt.id
        let early = !skip && (earlySelection == aid || (before.attempt.receiptCount == 0 && before.attempt.active?.entry == "prompt" && before.attempt.active?.source != nil))
        stop("leavingTask")
        let intent = paceIntent
        submit({ s,f in
            guard s.attempt.id == aid, s.feedback == nil, skip || early || s.eligible else { return }
            if early {
                // Early physical action alone is not a listening/reading result and earns no core credit.
                // An actually presented reading aid remains its own valid route; do not invent one.
                if s.attempt.help.isDisjoint(with:["english","chinese","keyword","demo","card","reading","chunk"]) {
                    s.attempt.earlyAction = true
                }
                f.append(.init(attemptID:aid,taskID:t.id,kind:"beforePromptFinished"))
            }
            if let w = s.attempt.pendingWrong { f.append(.init(attemptID:aid,taskID:t.id,kind:"wrongConfirmed",detail:w)) }
            let pos = s.positions[t.target] ?? (t.target == "book" ? "on-chair" : (t.target == "cup" ? "on-desk" : ""))
            let unchanged = !skip && zone != nil && pos == zone
            let outcome = s.resolve(t,skip:skip,zone:zone,unchanged:unchanged)
            let event = skip ? "skipped" : (unchanged ? "alreadyThere" : (outcome == "earlyAction" ? "practiceCompleted" : (s.group == "core" ? "completed" : (s.group == "extension" ? "extensionCompleted" : "practiceCompleted"))))
            if skip || unchanged {
                if s.prepareNext(in:c), let next = s.node(c) { f.append(.init(attemptID:s.attempt.id,taskID:next.id,kind:"practiceLayoutChanged",detail:s.layoutPresetNotice ?? "")) }
            }
            else { s.feedback = P42FeedbackCheckpoint(session:s.session,completedAttempt:aid,nextAttempt:s.attempt.id,taskID:t.id) }
            f.append(.init(attemptID:aid,taskID:t.id,kind:event,detail:outcome))
        },after:{
            if self.paceIntent == intent, self.state?.feedback?.completedAttempt == aid { self.resumeFeedback(automatic:true) }
            else if self.node == nil { self.engagedSince = nil }
        })
    }
    func startRound(group:String) {
        guard ready,mounted,visible,let c=course,let old=state,node==nil else{return}
        let lease=presentation
        stop("newRound")
        submit(entryOrigin:.picker) { s,_ in
            guard self.mounted,self.visible,self.presentation==lease,
                  s.session==old.session,s.attempt.id==old.attempt.id else{return}
            _ = s.switchMode(group,course:c,restart:group == "core")
        }
    }
}
