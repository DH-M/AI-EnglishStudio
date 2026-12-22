import SwiftUI

@MainActor
struct P42FormalCards: View {
    let course:P42FormalCourse
    @ObservedObject var model:P42ListeningModel
    @State private var opened:String?
    @State private var chinese = false
    var body: some View {
        Text("词与实物").font(.title2.weight(.semibold))
        Text("选择想探索的物品。").font(.subheadline)
        ForEach(course.cards) { card in
            Button(course.item(card.objectID)?.label ?? card.objectID) {
                guard model.ready else { return }
                model.stop("cardSwitch")
                // A card about an unrelated object is still a real exposure, not
                // assistance on the current answer; never infer mastery either way.
                model.disclose("card",applies:card.objectID == model.node?.target) {
                    opened = card.id; chinese = false
                }
            }.frame(minHeight:44).accessibilityIdentifier("p42f.card."+card.objectID)
            if opened == card.id {
                VStack(alignment:.leading,spacing:9) {
                    Text(card.word).font(.system(.title2,design:.serif))
                    Button("听整词 · Kristin") { play(card.wordAudioID) }
                    Button("慢听整词 · 0.8 倍") { if let t = model.node { model.play(card.wordAudioID,task:t.id,entry:"card",slow:true) } }
                    ForEach(card.chunkIDs,id:\.self) { id in
                        if let chunk = course.chunk(id) { Button(chunk.text) { play(chunk.audioID) } }
                    }
                    Button(card.example) { play(card.exampleAudioID) }
                    DisclosureGroup("拼读与美式音标") {
                        Text(card.ipa).font(.headline)
                        Text(card.phonics).font(.subheadline)
                        Text("音标只作参考；整词按钮播放完整示范音。").font(.footnote)
                    }
                    Button(chinese ? "收起中文" : "查看中文") { chinese.toggle() }
                    if chinese { Text(card.chinese) }
                    if let src = model.voiceSource { Text(src).font(.caption) }
                }.id(card.id).onAppear{ model.reportPresented("card",applies:card.objectID == model.node?.target) }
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
        Toggle("慢速 · 0.8 倍",isOn:$slow).onChange(of:slow) { _,_ in model.stop("rateChanged") }
        Toggle("循环播放",isOn:$loop).onChange(of:loop) { _,_ in model.stop("loopChanged") }
        listen(node.instruction,node.audioID)
        ForEach(node.chunkIDs,id:\.self) { id in
            if let chunk = course.chunk(id) {
                Text("独立词块示范").font(.caption)
                listen(chunk.text,chunk.audioID)
            }
        }
        Button("回到整句") { play(node.audioID) }.frame(minHeight:44)
        Button("停止播放与循环") { model.stop("loopStopped"); loop = false }
            .frame(minHeight:44).accessibilityIdentifier("p42f.stopLoop")
        if let src = model.voiceSource { Text(src).font(.caption) }
    }
    private func listen(_ text:String,_ id:String)->some View {
        Button(text) { play(id) }.frame(minHeight:44).accessibilityIdentifier("p42f.segment."+id)
    }
    private func play(_ id:String) { model.play(id,task:node.id,entry:"intensive",slow:slow,repeatClip:loop) }
}
