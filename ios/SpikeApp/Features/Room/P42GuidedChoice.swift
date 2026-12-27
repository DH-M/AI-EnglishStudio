import SwiftUI

/// Optional scaffold. The miniature room owns its own copy of the layout. No guide button
/// calls choose/finish on the live attempt. Help remains attributed when the user returns.
@MainActor struct P42GuidedChoice: View {
    let course:P42FormalCourse
    @ObservedObject var model:P42ListeningModel
    let node:P42FormalCourse.Node
    @State private var presented = false
    @State private var declined = false
    var body:some View {
        if node.id == "S05", !declined, model.state?.feedback == nil {
            HStack {
                StudioGatedButton("先看一遍") {
                    model.stop("guidedPreview")
                    model.disclose("demo",applies:true) { presented = true }
                }.accessibilityIdentifier("p42f.guide.watch")
                StudioGatedButton("自己试试") { declined = true }.accessibilityIdentifier("p42f.guide.try")
            }.buttonStyle(.bordered)
            .sheet(isPresented:$presented,onDismiss:{ model.stop("guideClosed") }) {
                if let s = model.state {
                    Guide(course:course,model:model,node:node,initial:s) { presented=false;declined=true }
                }
            }
        }
    }
    static func guideClipIDs(for node:P42FormalCourse.Node)->[String] { ["word-book","lift-book","on-desk",node.audioID] }
    @MainActor private struct Guide:View {
        @Environment(\.p42RequestPracticeHome) private var requestHome
        let course:P42FormalCourse
        @ObservedObject var model:P42ListeningModel
        let node:P42FormalCourse.Node,initial:P42FormalState
        let close:()->Void
        @State private var stage = 0
        @State private var shown = false
        @State private var lifted = false
        @State private var message:String?

        private var clips:[String] { P42GuidedChoice.guideClipIDs(for:node) }
        private var preview:P42FormalState {
            var s = initial
            if stage == 1 && (shown || lifted) { s.positions["book"]="held" }
            if stage == 3 && shown { s.positions["book"]="on-desk" }
            return s
        }
        var body:some View {
            NavigationStack {
                ScrollView {
                    VStack(alignment:.leading,spacing:12) {
                        Text("分步示范 · \(stage+1)/4").font(.headline)
                        let text = course.clip(clips[stage])?.text ?? node.instruction
                        Text(text).font(.title3)
                        P42FormalScene(course:course,state:preview,node:node,selected:stage == 0 ? "book" : (stage == 2 ? "desk" : nil),
                            demo:nil,exploring:true,broad:false,choose:{ obj in
                                if stage == 1 && obj == "book" { lifted=true;message="你在示范房间里拿起了书。" }
                                else if stage == 1 { message="在这个示范里，请试试书。" }
                            },drop:{_,_,_ in},blank:{})
                        Text(["先看看书，听这个词。","先听示范，再点书试着拿起。","看看书桌的位置。","看完整动作。返回后书会回到原位，由你完成。"][stage])
                        if let message {Text(message).font(.footnote)}
                        StudioGatedButton(shown ? "再看示范" : "听并看示范") {
                            shown=true
                            model.play(clips[stage],task:node.id,entry:"guide",then:{
                                if stage == 1 { shown=false }
                                if stage == 3 {
                                    let aid = initial.attempt.id
                                    model.submit { s,f in
                                        guard s.attempt.id == aid, !s.attempt.demoFinished else { return }
                                        s.attempt.demoFinished=true
                                        f.append(.init(attemptID:aid,taskID:node.id,kind:"demoCompleted",detail:"guided"))
                                    }
                                }
                            })
                        }.frame(minHeight:44)
                        if stage < 3 {
                            StudioGatedButton("下一步") {
                                model.stop("guideStep");stage+=1;shown=false;lifted=false;message=nil
                            }.frame(minHeight:44)
                        } else { StudioGatedButton("回原位，亲自试试") { model.stop("guideClosed"); close() }.frame(minHeight:44) }
                    }.padding()
                }.protectedCourseAssistant("分步示范",pause:{model.stop("assistant")}).navigationTitle("先看一遍").toolbar {
                    ToolbarItem(placement:.cancellationAction) { Button("首页") { close(); requestHome() }.frame(minWidth:44,minHeight:44).accessibilityIdentifier("p42h.guide.home") }
                    ToolbarItem(placement:.confirmationAction) { Button("返回原题") { model.stop("guideClosed"); close() } }
                }
            }.onAppear { model.reportPresented("demo",applies:true) }
                .onDisappear { model.stop("guideClosed") }
        }
    }
}

@MainActor struct P42CaptionLinks: View {
    @Environment(\.p42RequestPracticeHome) private var requestHome
    let course:P42FormalCourse
    @ObservedObject var model:P42ListeningModel
    let node:P42FormalCourse.Node
    @State private var selected:P42FormalCourse.Card?
    var body:some View {
        let words = Set(node.instruction.lowercased().split(whereSeparator:{!$0.isLetter}).map(String.init))
        ForEach(course.cards.filter { words.contains($0.word.lowercased()) }) { card in
            StudioGatedButton("查词 · "+card.word) {
                model.stop("captionLookup")
                model.disclose("card",applies:course.cardApplies(card.objectID,to:node)) { selected=card }
            }.frame(minHeight:44).accessibilityIdentifier("p42r3.lookup."+card.objectID)
        }.sheet(item:$selected,onDismiss:{ model.stop("captionCardClosed") }) { card in
            NavigationStack {
                ScrollView { P42CardDetail(course:course,card:card,model:model,taskID:node.id).padding() }
                    .background(P41Ink.paper).foregroundStyle(P41Ink.ink).tint(P41Ink.green)
                    .protectedCourseAssistant("当前练习词卡",pause:{model.stop("assistant")}).navigationTitle(card.word).toolbar {
                        ToolbarItem(placement:.cancellationAction) { Button("首页") { selected=nil; requestHome() }.frame(minWidth:44,minHeight:44).accessibilityIdentifier("p42h.caption.home") }
                        ToolbarItem(placement:.confirmationAction) { Button("关闭") { selected=nil }.accessibilityIdentifier("p42r3.caption.close") }
                    }
            }.onAppear { model.reportPresented("card",applies:course.cardApplies(card.objectID,to:node)) }
        }
    }
}

@MainActor struct P42CardDetail: View {
    let course:P42FormalCourse,card:P42FormalCourse.Card
    @ObservedObject var model:P42ListeningModel
    let taskID:String
    var body:some View {
        P42WordMaterial(course:course,card:card,play:{id,slow in model.play(id,task:taskID,entry:"card",slow:slow)},
            stop:{model.stop("rateChanged")},reveal:{model.translationShown($0)})
    }
}

@MainActor struct P42WordMaterial: View {
    let course:P42FormalCourse,card:P42FormalCourse.Card
    let play:(String,Bool)->Void,stop:()->Void,reveal:(String)->Void
    @State private var slow=false
    var body:some View {
        VStack(alignment:.leading,spacing:8) {
            Text(card.word).font(.title2); Text(card.ipa); Text(card.phonics)
            StudioGatedToggle("慢听 0.8 倍",isOn:$slow).frame(minHeight:44)
                .onChange(of:slow) { _,_ in stop() }
                .accessibilityIdentifier("p42f.word.slow")
            ForEach([card.wordAudioID]+card.chunkIDs.compactMap{course.chunk($0)?.audioID}+[card.exampleAudioID],id:\.self) { id in
                if let clip = course.clip(id) {
                    P42EnglishPlaybackRow(
                        english: id == card.wordAudioID ? card.word : clip.text,
                        chinese: course.translations[id],
                        identifier: "p42f.word." + id,
                        play: { play(id, slow) },
                        onReveal: { reveal(id) }
                    )
                }
            }
        }
    }
}
