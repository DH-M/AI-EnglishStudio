import SwiftUI

@MainActor
struct P42FormalCards: View {
    let course:P42FormalCourse
    @ObservedObject var model:P42ListeningModel
    @State private var opened:String?
    var body: some View {
        Text("词与实物").font(.title2.weight(.semibold))
        Text("选择想探索的物品。").font(.subheadline)
        ForEach(course.cards) { card in
            StudioGatedButton(course.item(card.objectID)?.label ?? card.objectID) {
                guard model.ready else { return }
                model.stop("cardSwitch")
                // A card about an unrelated object is still a real exposure, not
                // assistance on the current answer; never infer mastery either way.
                model.disclose("card",applies:course.cardApplies(card.objectID,to:model.node)) {
                    opened = card.id
                }
            }.frame(minHeight:44).accessibilityIdentifier("p42f.card."+card.objectID)
                .accessibilityAddTraits(opened == card.id ? .isSelected : [])
            if opened == card.id {
                VStack(alignment:.leading,spacing:9) {
                    if let task = model.node {
                        P42CardDetail(course:course,card:card,model:model,taskID:task.id)
                        if model.state?.group != "card" {
                            Text("用这个物品练一项").font(.subheadline.bold())
                            let related = course.allNodes.filter {
                                $0.target == card.objectID && ($0.group == "word" ||
                                   ($0.action == "find" && $0.group != "word") ||
                                   (course.item(card.objectID)?.movable == true && ["pickup","place"].contains($0.action)))
                            }
                            ForEach(related) { target in
                                StudioGatedButton(target.group == "word" ? "听单词，点物品" : target.instruction) {
                                    model.changeDeck("card",ids:[target.id],restart:true)
                                }.frame(minHeight:44).accessibilityIdentifier("p42f.card.practice."+target.id)
                            }
                        }
                    }
                    if let src = model.voiceSource { Text(src).font(.caption) }
                }.id(card.id).onAppear{ model.reportPresented("card",applies:course.cardApplies(card.objectID,to:model.node)) }
            }
        }
    }
    private func play(_ id:String) {
        if let task = model.node { model.play(id,task:task.id,entry:"card") }
    }
}
@MainActor
struct P42FormalListeningPanel: View {
    let course:P42FormalCourse,node:P42FormalCourse.Node
    @ObservedObject var model:P42ListeningModel
    @State private var slow = false
    @State private var loop = false
    var body: some View {
        Text("整句 → 固定词块 → 回到整句").font(.headline)
        Text("词块是单独录制的示范，不是从原句任意裁出的切片。").font(.footnote)
        StudioGatedToggle("慢速 · 0.8 倍",isOn:$slow).onChange(of:slow) { _,_ in model.stop("rateChanged") }
        StudioGatedToggle("循环播放",isOn:$loop).onChange(of:loop) { _,_ in model.stop("loopChanged") }
        listen(node.instruction,node.audioID)
        P42LineTranslation(course:course,audioID:node.audioID,onReveal:{model.translationShown(node.audioID)})
        ForEach(node.chunkIDs,id:\.self) { id in
            if let chunk = course.chunk(id) {
                Text("独立词块示范").font(.caption)
                listen(chunk.text,chunk.audioID)
                P42LineTranslation(course:course,audioID:chunk.audioID,onReveal:{model.translationShown(chunk.audioID)})
            }
        }
        StudioGatedButton("回到整句") { play(node.audioID) }.frame(minHeight:44)
        StudioGatedButton("停止播放与循环") { model.stop("loopStopped"); loop = false }
            .frame(minHeight:44).accessibilityIdentifier("p42f.stopLoop")
        if let src = model.voiceSource { Text(src).font(.caption) }
    }
    private func listen(_ text:String,_ id:String)->some View {
        StudioGatedButton(text) { play(id) }.frame(minHeight:44).accessibilityIdentifier("p42f.segment."+id)
    }
    private func play(_ id:String) { model.play(id,task:node.id,entry:"intensive",slow:slow,repeatClip:loop) }
}

struct P42LineTranslation: View {
    let course:P42FormalCourse, audioID:String
    var onReveal:()->Void = {}
    @State private var visible=false
    var body:some View {
        if let cn = course.translations[audioID] {
            VStack(alignment:.leading) {
                StudioGatedButton(visible ? "收起译文" : "译") { visible.toggle() }.frame(minHeight:44)
                if visible { Text(cn).font(.footnote).onAppear(perform:onReveal) }
            }.onChange(of:audioID) { _,_ in visible=false }
        }
    }
}

@MainActor extension P42ListeningModel {
    func translationShown(_ id:String) {
        guard failure == nil, let c=course, let current=state, current.feedback == nil, let t=node,
              let line=c.clip(id), c.translations[id] != nil else { return }
        // The fact records what was actually on screen. Only potentially target-bearing
        // translations affect this attempt; unrelated exploration remains a separate fact.
        let relevant = id == t.audioID || c.textApplies(line.text,to:t)
        submit { s,f in
            guard s.attempt.id == current.attempt.id, s.feedback == nil else { return }
            if relevant { s.attempt.help.insert("chinese") }
            f.append(.init(attemptID:s.attempt.id,taskID:t.id,kind:relevant ? "translationRevealed":"otherTranslationShown",detail:id))
        }
    }
}
