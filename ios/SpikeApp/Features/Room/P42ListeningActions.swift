import Foundation

@MainActor
extension P42ListeningModel {
    func requestHelp(_ kind:String) {
        guard ready, let t = node, let aid = state?.attempt.id else { return }
        stop("helpOpened")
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
        guard let t = node, state?.attempt.id == h.attempt else { return }
        submit({ s,f in
            guard s.attempt.id == h.attempt else { return }
            s.attempt.help.insert(h.kind)
            f.append(.init(attemptID:h.attempt,taskID:t.id,kind:"helpPresented",detail:h.kind))
        },after:{
            if h.kind == "demo", self.displayedHelp == h {
                self.demo = t.target
                self.demoTask?.cancel()
                self.demoTask = Task { @MainActor [weak self] in
                    try? await Task.sleep(nanoseconds:1_100_000_000)
                    guard !Task.isCancelled, let self,self.displayedHelp == h,self.node?.id == t.id else { return }
                    self.demo = nil
                    self.submit { s,f in
                        guard s.attempt.id == h.attempt else { return }
                        s.attempt.demoFinished = true
                        f.append(.init(attemptID:h.attempt,taskID:t.id,kind:"demoCompleted"))
                    }
                }
            }
        })
    }
    func disclose(_ kind:String,applies:Bool,after:@escaping ()->Void) {
        guard let aid = state?.attempt.id,let t = node else { return }
        submit({ s,f in
            guard s.attempt.id == aid else { return }
            if applies { s.attempt.permits.insert(kind) }
            f.append(.init(attemptID:aid,taskID:t.id,kind:"helpRequested",detail:kind))
        },after:after)
    }
    func reportPresented(_ kind:String,applies:Bool) {
        if applies { markAid(kind) } else { fact("unrelatedCardPresented",kind) }
    }
    func closeHelp() {
        stop("helpClosed"); help = nil; demo = nil
    }
    func choose(_ object:String) {
        guard ready, let c = course, let s = state, let t = node, let item = c.item(object) else { return }
        if exploring {
            if object == t.target { markAid("explore") }
            if let card = c.cards.first(where:{$0.objectID == object}) {
                play(card.wordAudioID,task:t.id,entry:"explore")
            } else { play(item.feedbackAudioID,task:t.id,entry:"explore") }
            return
        }
        guard s.eligible else { notice = "先听完 Sam 的话，或主动打开文字帮助。"; return }
        if t.action == "place" {
            if let moving = selected {
                if moving == object { blank(); return }
                let choices = c.zones.filter { $0.destination == object && ($0.relation == "on" || t.group != "core") }
                if choices.count == 1 { land(moving,zone:choices[0]) }
                else if choices.isEmpty { wrong(actual:object,kind:"wrongDestination") }
                else { destinationChoices = choices }
            } else if item.movable { selected = object; notice = "已选好物品。点一个位置，或取消。"; fact("objectSelected",object) }
            else { wrong(actual:object,kind:"wrongObject") }
        } else if t.target == object { finish(t,zone:t.action == "pickup" ? "held" : nil) }
        else { wrong(actual:object,kind:"wrongObject") }
    }
    func drag(_ object:String,to zone:P42FormalCourse.Zone?,other:String?=nil) {
        guard ready,let s = state,s.eligible, node?.action == "place", !exploring else { return }
        if let zone { land(object,zone:zone) }
        else if let other { wrong(actual:other,kind:"wrongDestination") }
        else { blank() }
    }
    func land(_ object:String,zone:P42FormalCourse.Zone) {
        guard ready,let t = node,let s = state,s.eligible else { return }
        destinationChoices = []; selected = nil
        if object != t.target { wrong(actual:object,kind:"wrongObject"); return }
        guard zone.destination == t.destination, zone.relation == t.relation else {
            wrong(actual:zone.destination,kind:"wrongDestination"); return
        }
        finish(t,zone:zone.id)
    }
    func blank() {
        selected = nil; destinationChoices = []; notice = "没有移动物品，可以再试一次。"; fact("cancelledGesture")
    }
    func wrong(actual:String,kind:String) {
        guard let t = node, let aid = state?.attempt.id else { return }
        stop("choice"); selected = nil; destinationChoices = []
        submit({ s,f in
            guard s.attempt.id == aid else { return }
            if let previous = s.attempt.pendingWrong {
                f.append(.init(attemptID:aid,taskID:t.id,kind:"wrongConfirmed",detail:previous)); s.confirmWrong()
            }
            s.attempt.pendingWrong = actual
            f.append(.init(attemptID:aid,taskID:t.id,kind:kind,detail:actual))
        },after:{
            self.notice = "你点到的是" + (self.course?.item(actual)?.label ?? "另一个位置") + "。可以再听一次。"
            let heard = (self.state?.attempt.receiptCount ?? 0) > 0
            let positionFeedback = kind == "wrongDestination" && actual == "desk" ? self.course?.chunk("on-desk")?.audioID : nil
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
        guard let t = node,let aid = state?.attempt.id else { return }
        submit { s,f in
            guard s.attempt.id == aid else { return }
            s.attempt.help.insert(kind)
            f.append(.init(attemptID:aid,taskID:t.id,kind:"helpPresented",detail:kind))
        }
    }
    func finish(_ t:Node,skip:Bool=false,zone:String?=nil) {
        guard ready,let aid = state?.attempt.id else { return }
        stop("leavingTask")
        submit({ s,f in
            guard s.attempt.id == aid, skip || s.eligible else { return }
            if let w = s.attempt.pendingWrong { f.append(.init(attemptID:aid,taskID:t.id,kind:"wrongConfirmed",detail:w)) }
            let unchanged = !skip && t.group == "extension" && zone != nil && s.positions[t.target] == zone
            let outcome = s.resolve(t,skip:skip,zone:zone,unchanged:unchanged)
            let event = skip ? "skipped" : (unchanged ? "alreadyThere" : (t.group == "core" ? "completed" : "extensionCompleted"))
            f.append(.init(attemptID:aid,taskID:t.id,kind:event,detail:outcome))
        },after:{
            if !skip && self.state?.results.last?.outcome != "alreadyThere" { self.play(t.correctFeedbackAudioID,task:t.id,entry:"feedback",trigger:"systemCorrect") }
        })
    }
    func startRound(group:String) {
        guard ready, let c = course, node == nil else { return }
        stop("newRound")
        submit { s,_ in
            s = P42FormalState(version:c.version); s.group = group
            if group == "extension", let preset = c.layoutPresets.randomElement() { s.positions = preset.placements }
        }
    }
}
