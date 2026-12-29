import SwiftUI
import UIKit

@MainActor extension P43PracticeScreen {
    var footer:some View {
        let compactStatus = type.isAccessibilitySize && (m.media.phase == .idle || m.media.phase == .playing)
        return VStack(alignment:.leading,spacing:5) {
            Text(verbatim:compactStatus ? "麦克风关闭" : mediaStatus).font(.caption.weight(.semibold))
                .accessibilityLabel(Text(verbatim:mediaStatus))
                .foregroundStyle(recording ? .red : P43UIStyle.quiet)
                .accessibilityIdentifier("p43.mediaStatus")
            if let n=m.media.notice,!l.listenOnly,m.media.phase == .idle {
                Text(n).font(.caption).foregroundStyle(P43UIStyle.quiet)
                    .accessibilityIdentifier("p43.record.result")
            }
            switch m.media.phase {
            case .recording:
                HStack {
                    if type.isAccessibilitySize {
                        Button("停录"){m.media.stopAndSave()}.frame(maxWidth:.infinity,minHeight:44)
                            .accessibilityLabel("停止并保存").accessibilityIdentifier("p43.record.stop")
                    } else {
                        action("停止并保存","stop.fill","p43.record.stop",primary:true){m.media.stopAndSave()}
                    }
                    icon("取消本段录音","xmark","p43.record.cancel"){m.media.discard()}
                    icon("录音中求助","questionmark.circle","p43.help"){handle(.help)}
                }
            case .saveFailed:
                HStack {
                    action("重试保存本段","arrow.clockwise","p43.save.retry",primary:true){m.media.retrySave()}
                    icon("放弃本段","trash","p43.save.discard"){request=nil;promptRecordingChoice=true}
                }
            case .askingPermission,.preparing,.saving:
                Text(m.media.phase == .saving ? "正在保存本段，请稍候。" : "等待设备回执…")
                    .font(.body).frame(minHeight:44)
            default:
                HStack(spacing:6) {
                    if type.isAccessibilitySize {
                        // Two glyphs at the user's chosen font size; keep the complete
                        // spoken label and real pause/return action, with no redundant icon.
                        let playing = m.media.phase == .playing || l.active != nil
                        Button {
                            if playing {m.send(.stop);m.media.stopPlayback()}
                            else if l.listenOnly {handle(.listen)}
                            else {primaryAction()}
                        } label: {
                            Text(playing ? "暂停" : compactTitle).font(.body.bold())
                                .padding(.horizontal,8).padding(.vertical,5)
                                .frame(maxWidth:.infinity,minHeight:44)
                                .foregroundStyle(.white).background(P43UIStyle.green,in:RoundedRectangle(cornerRadius:12))
                                .contentShape(Rectangle())
                        }.buttonStyle(.plain).accessibilityLabel(playing ? "暂停" : l.listenOnly ? "回到练习" : primaryTitle)
                            .accessibilityIdentifier(playing ? "p43.pause" : "p43.primary")
                    } else if m.media.phase == .playing || l.active != nil {
                        action("暂停","pause.fill","p43.pause",primary:true){m.send(.stop);m.media.stopPlayback()}
                    } else if l.listenOnly {
                        action("回到练习","arrow.uturn.backward","p43.primary",primary:true){handle(.listen)}
                    } else {
                        action(primaryTitle,"arrow.right","p43.primary",primary:true){primaryAction()}
                    }
                    if type.isAccessibilitySize {
                        icon("帮我说","questionmark.circle","p43.help"){handle(.help)}.disabled(l.listenOnly)
                        icon("更多练习操作","ellipsis","p43.more"){layer = .more}
                    } else {
                        Button{handle(.help)} label:{Text("求助").frame(minWidth:44,minHeight:44).contentShape(Rectangle())}.disabled(l.listenOnly)
                            .accessibilityLabel("帮我说").accessibilityIdentifier("p43.help")
                        Button{layer = .more} label:{Text("更多").frame(minWidth:44,minHeight:44).contentShape(Rectangle())}
                            .accessibilityLabel("更多练习操作").accessibilityIdentifier("p43.more")
                    }
                }
                if !type.isAccessibilitySize && !l.listenOnly {
                    HStack(spacing:8) {
                        Button{handle(.listen)}label:{Label("只听",systemImage:"headphones").frame(minHeight:44)}
                            .accessibilityIdentifier("p43.listen")
                        Spacer()
                        Button{m.record()}label:{Label("录音回听",systemImage:"mic").frame(minHeight:44)}
                            .accessibilityIdentifier("p43.record")
                    }.font(.subheadline).foregroundStyle(P43UIStyle.green)
                    Text("录音只存本机，不会发给 Sam").font(.caption).foregroundStyle(P43UIStyle.quiet)
                }
            }
        }.padding(.horizontal,14).padding(.vertical,5).frame(maxWidth:580)
            .frame(maxWidth:.infinity).background(P43UIStyle.paper)
    }
    var mediaStatus:String {
        switch m.media.phase {
        case .recording:return m.media.seconds>=50 ? "正在录音 · \(m.media.seconds) 秒，最多 60 秒" : "正在录音 · \(m.media.seconds) 秒"
        case .askingPermission:return "等待麦克风许可，尚未开始录音"
        case .preparing:return "准备录音，尚未开始采集"
        case .saving:return "已停止收音 · 正在保存"
        case .saveFailed:return "麦克风关闭 · 本段还没保存"
        case .playing:return (m.media.playbackLabel ?? "正在播放")+" · 麦克风关闭"
        case .idle:return l.listenOnly ? "示范角色 · 麦克风关闭" : "轮到你了 · 麦克风关闭"
        }
    }
    var primaryTitle:String {
        switch l.node {
        case .s07a:return "选物品"
        case .s08a:return "问 Sam 书在哪儿"
        case .s08b:return "继续"
        case .s08Thanks:return "结束本次"
        case .s07c:return "继续"
        case .free:return "再说一句"
        case .exercise:return ["G17","G18","G19","G20","G21","G23","G24"].contains(l.exerciseID ?? "") ? "我说了（只作标记）" : "我说了，继续"
        case .s06a,.s06b,.s06Transfer,.s07d,.s07f:return "我说了，继续"
        default:return "继续"
        }
    }
    var compactTitle:String {
        if l.listenOnly {return "返回"}
        switch l.node {
        case .s07a:return "找物"
        case .s08a:return "问书"
        case .s08Thanks:return "结束"
        case .s08b,.s07c:return "继续"
        case .free:return "再说"
        default:return "已说"
        }
    }
    func primaryAction() {
        switch l.node {
        case .s07a:showRoom()
        case .s08a:explicit(.location("book"))
        case .s08Thanks:handle(.end)
        case .free:m.send(.nextSentence)
        case .s07c:m.send(.continueStep)
        case .s08b:m.send(.continueStep)
        default:m.send(.selfReport)
        }
    }
    func sheetTitle(_ t:P43UILayer)->String {
        switch t {case .help:return "帮我说";case .more:return "更多练习操作";case .topics:return "选话题"
        case .layouts:return "选择练习图";case .objects,.newObject,.room:return m.room?.purpose.rawValue ?? "查看房间"
        case .clips:return "我的本地片段";case .unfinished:return "尚未保存的录音";case .ways:return l.node == .free ? "怎样练":"需要多少提示";case .exercises:return "自选一段";case .phrases:return "表达和句型"}
    }
    func sheetBody(_ t:P43UILayer) -> some View {
        NavigationStack {
            ScrollView {
                VStack(alignment:.leading,spacing:12){
                    switch t {
                    case .help:helpBody
                    case .more:moreBody
                    case .topics:topicsBody
                    case .layouts:layoutBody
                    case .objects,.newObject,.room:roomBody(t)
                    case .clips:clipBody(false)
                    case .unfinished:clipBody(true)
                    case .ways:waysBody
                    case .exercises:exercisesBody
                    case .phrases:phraseBody
                    }
                }.padding(16).frame(maxWidth:580,alignment:.leading).frame(maxWidth:.infinity)
            }.p43Viewport($sheetViewport).background(P43UIStyle.paper)
                .navigationTitle(sheetTitle(t)).navigationBarTitleDisplayMode(.inline)
                .toolbar{ToolbarItem(placement:.confirmationAction){
                    Button(t == .help ? "回到刚才那句":"完成"){layer=nil}
                        .frame(minHeight:44).accessibilityIdentifier("p43.sheet.close")
                }}
        }.presentationDetents(t == .help && !type.isAccessibilitySize ? [.medium,.large] : [.large]).presentationDragIndicator(.visible)
            .confirmationDialog(deletingUnfinished ? "放弃这段尚未完成的保存？其他片段不受影响。" : "删除这段录音？这不会删除其他片段。",isPresented:$promptDeletion,titleVisibility:.visible) {
                Button(deletingUnfinished ? "只放弃这段未保存录音" : "只删除所选片段",role:.destructive){
                    if let id=deleting {if deletingUnfinished {m.media.discardUnfinished(id)} else {m.media.deleteClip(id)}}
                    deleting=nil
                }
                Button("保留",role:.cancel){deleting=nil}
            }
    }
    @ViewBuilder var helpBody:some View {
        if helpPage != .home {
            action("返回帮助分类","chevron.left","p43.help.categories"){helpPage = .home}
        }
        switch helpPage {
        case .home:
            Text("选择你需要的帮助。这里只在本机播放，不会打开麦克风。")
            action("想不起词","character.book.closed","p43.help.words"){helpPage = .word}
            action("不知道怎么说","text.bubble","p43.help.say"){helpPage = .saying}
            action(l.helpUtteranceID == nil && l.node == .free ? "想听个例子":"没听懂刚才那句","ear","p43.help.hear"){helpPage = .hearing}
        case .word:
            Text("点一样东西，只听这个词。").accessibilityIdentifier("p43.wordHelp.title")
            if let p=m.assets.pictures[l.layout.rawValue],let url=m.assets.images[p.id] {
                P43UIRoom(picture:p,artwork:url,highlighted:P43Content.words.first(where:{$0.value==l.visibleLineID})?.key,select:lookupWord,interactive:true,prefix:"p43.wordMap.")
                    .frame(maxHeight:186)
            }
            P43UIObjectList(objects:P43Content.objects(in:l.layout),prefix:"p43.word.",select:lookupWord)
        case .saying:
            Text("想听到多少，由你选。听过示范后仍然可以藏起来再试。")
            if let starter=l.starterID,m.assets.audio[starter] != nil {action("只给我一个开头","textformat","p43.help.starter"){m.send(.help(.starter,object:l.objectID))}}
            if let id=l.phraseID,m.assets.audio[id] != nil {action("给我一个短语","text.quote","p43.help.phrase"){m.send(.help(.phrase,object:l.objectID))}}
            if let id=l.exampleID,m.assets.audio[id] != nil {action("听一句完整示范","speaker.wave.2","p43.help.example"){m.send(.help(.example,object:l.objectID))}}
            if l.phraseID != nil {action("解释这个用法（可能透露位置）","lightbulb","p43.help.usage"){m.send(.help(.usage,object:l.objectID))}}
        case .hearing:
            if l.node == .free && l.helpUtteranceID == nil {
                action("听一句示范","speaker.wave.2","p43.help.freeExample"){m.send(.help(.example,object:l.objectID))}
            } else {
                action("重新听问题","speaker.wave.2","p43.help.question"){m.send(.help(.question,object:nil))}
                action("慢一点听问题（0.8×）","tortoise","p43.help.slow"){m.send(.setSlow(true));m.send(.help(.question,object:nil))}
                action("只看问题的中文意思","text.bubble","p43.help.translation"){m.send(.help(.translation,object:nil))}
            }
        }
        if helpPage != .home {line(sheetViewport)}
        if helpPage == .word,let line=l.visibleLineID,let object=P43Content.words.first(where:{$0.value==line})?.key {wordDetails(object)}
        if let n=l.notice {Text(n).font(.footnote).accessibilityIdentifier("p43.help.notice")}
        if l.active != nil {action("停止播放","stop.fill","p43.help.stop"){m.send(.stop)}}
    }
    @ViewBuilder func wordDetails(_ object:String)->some View {
        if let card=P43Content.wordCard(object) {
            if l.mayShowWordUsage(object) {
                if usageObject != object {
                    action("查看用法（显示搭配和例句）","book","p43.word.more."+object){usageObject=object}
                } else {
                    Text(card.chinese+" · 文字搭配").font(.headline)
                    ForEach(card.phrases,id:\.self){word in Text(verbatim:word)}
                    Text("生活例句 · 只读示范").font(.caption)
                    Text(verbatim:card.englishExample).accessibilityIdentifier("p43.word.example")
                        .background(GeometryReader{g in
                            let f=g.frame(in:.global)
                            Color.clear.onAppear {noteUsage(object,f)}
                                .onChange(of:f){_,v in noteUsage(object,v)}
                                .onChange(of:sheetViewport){_,_ in noteUsage(object,f)}
                        })
                    action("收起用法","chevron.up","p43.word.hide"){usageObject=nil}
                }
            } else {Text("先练自己的问法；确认问题后再听位置。").font(.footnote)}
        }
        if let old=m.assets.phonics[object] {
            DisclosureGroup("查看发音说明"){Text(verbatim:old.ipa+"  "+old.phonics).font(.body)}.font(.body)
        }
    }
    func noteUsage(_ object:String,_ frame:CGRect) {
        guard usageObject==object,(layer == .help && helpPage == .word) || m.room?.preview==object else{return}
        let visible=frame.intersection(sheetViewport)
        if !visible.isNull,visible.width>0,visible.height>=min(frame.height,12) {m.send(.presentedWordUsage(object,l.scope))}
    }
    @ViewBuilder var moreBody:some View {
        if l.listenOnly {
            action("回到我的练习","arrow.uturn.backward","p43.more.listen"){layer=nil;handle(.listen)}
        } else {
            action("录音回听","mic","p43.more.record"){layer=nil;m.record()}
            Text("只存本机，不会发给 Sam。允许麦克风后再点一次开始录音。").font(.footnote)
            action("只听示范角色","headphones","p43.more.listen"){layer=nil;handle(.listen)}
            if !m.media.clips.isEmpty {action("回听、对比、管理片段","waveform","p43.more.clips"){layer = .clips}}
            if l.node == .free {
                action("我说了（由我标记）","checkmark.bubble","p43.selfReport"){layer=nil;m.send(.selfReport)}
                if l.topicID != nil && m.storeWarning==nil {action("下次再讲这个话题","bookmark","p43.more.bookmark"){m.send(.saveBookmark);layer=nil}}
            } else {
                action("继续，不标记开口","arrow.forward","p43.continue"){layer=nil;m.send(.continueStep)}
                if l.node == .s07d {action("刚才说过了，继续","bubble.left","p43.alreadySaid"){layer=nil;m.send(.selfReport)}}
                action("跳过这句","forward.end","p43.skip.line"){layer=nil;m.send(.skippedLine)}
                if l.node != .exercise {action("跳过这一幕","forward.end.fill","p43.skip.act"){layer=nil;m.send(.skippedAct)}}
            }
            action("藏起示范，重新说一遍","arrow.counterclockwise","p43.retry"){layer=nil;m.send(.retry)}
            action("练习方式","slider.horizontal.3","p43.more.ways"){layer = .ways}
            if l.node == .free || (l.node == .exercise && ["G10","G13","G17","G18","G20","G21"].contains(l.exerciseID ?? "")) {action("换一幅图","photo","p43.more.layout"){layer = .layouts}}
            if l.node == .free || (l.node == .exercise && ["G07","G08","G10","G13","G14","G15"].contains(l.exerciseID ?? "")) {action(l.exerciseID=="G07" ? "换两件物品":"换一个物品","move.3d","p43.more.object"){replacementScope=l.scope;layer=nil}}
            if l.node == .free {action("换话题","square.grid.2x2","p43.more.topic"){chosenTopic=nil;layer = .topics}}
            Toggle("显示正在听的英文",isOn:$caption).frame(minHeight:44)
        }
        action("结束本次练习","flag.checkered","p43.more.end"){handle(.end)}
    }
    @ViewBuilder var waysBody:some View {
        if l.node == .free {
            P43UIKicker(text:"练习方式")
            ForEach(P43FreeStyle.allCases,id:\.self){v in
                if v != .rehearsal || P43Content.topic(l.topicID)?.canRehearse == true {
                    let title=v == .solo ? "自己讲":v == .inspiration ? "给我一点灵感":"和 Sam 排演（按选择回应）"
                    action(title,"bubble.left","p43.style."+v.rawValue,selected:l.style==v){m.send(.setStyle(v));layer=nil}
                }
            }
            P43UIKicker(text:"我想说多长")
            ForEach(P43Length.allCases,id:\.self){v in
                action(v == .word ? "一个词也行" : v == .sentence ? "试一句" : "连着说","text.alignleft","p43.length."+v.rawValue,selected:l.length==v){m.send(.setLength(v));layer=nil}
            }
        } else {
            Text("你来选。任一方式都可以只听、查词、跳过或结束。")
            ForEach(P43Strength.allCases,id:\.self){s in
                let hint=s == .follow ? "先听示范再模仿" : s == .trySpeaking ? "先试，卡住再看" : "只给情境"
                let symbol=s == .follow ? "headphones" : s == .trySpeaking ? "lightbulb" : "photo"
                action(strengthName(s)+" · "+hint,symbol,"p43.strength."+s.rawValue,selected:l.strength==s){m.send(.setStrength(s));layer=nil}
            }
        }
        let variants=l.modelLineIDs
        if l.node == .free,["F03","F06"].contains(l.topicID ?? ""),variants.count>=2 {
            action("听这组逐句示范（可随时停）","text.line.first.and.arrowtriangle.forward","p43.model.sequence"){layer=nil;m.send(.playModelSequence)}
        }
        if !variants.isEmpty {
            DisclosureGroup("想听不同说法？") {
                // The menu names the amount of help, not the hidden English answer.
                ForEach(Array(variants.enumerated()),id:\.element){i,id in
                    let title=id.hasPrefix("W") ? "听整词" : id.hasPrefix("P") ? "听词块或短答" : "听完整说法"
                    action(title+" \(i+1)","speaker.wave.2","p43.variant."+id){layer=nil;m.send(.playDemo(id))}
                }
            }.font(.body).padding(.vertical,6)
        }
    }
    @ViewBuilder var topicsBody:some View {
        if let t=P43Content.topic(chosenTopic) {
            Text(t.title).font(.title2.bold())
            ForEach(Array(t.starts.enumerated()),id:\.offset){index,start in
                action(start,"bubble.left","p43.start."+t.id+"."+String(index)){applyStart(.startFree(topic:t.id,start:index))}
            }
            action("看看其他话题","arrow.uturn.backward","p43.topic.all"){chosenTopic=nil}
        } else {
            action("不选话题，直接说","bubble.left","p43.topic.direct"){applyStart(.startFree(topic:nil,start:0))}
            ForEach(P43Content.topics){t in action(t.title,"text.bubble","p43.topic."+t.id){chosenTopic=t.id}}
        }
    }
    var layoutBody:some View {
        VStack(alignment:.leading,spacing:8) {
            Text("换图后，以新图为准。旧答案和待确认问题不会继续。")
            ForEach(P43LayoutID.allCases,id:\.self){v in
                let ready=allowedLayout(v) && (l.node == .free || (l.node == .landing && m.mode == .free) || [.morning,.afternoon,.underDesk].contains(v))
                action(P43UIStyle.layoutName(v)+(ready ? "" : "（资源暂不可用）"),"photo","p43.layout."+v.rawValue,selected:l.layout==v){
                    m.chooseLayout(v);layer=nil
                }.disabled(!ready)
            }
        }
    }
    var roomActionTitle:String {
        if l.listenOnly {return "放大看图 · 只读"}
        if [.s07a,.s08b].contains(l.node) || ["G09","G13"].contains(l.exerciseID ?? "") {return "放大找物"}
        if l.exerciseID=="G07" {return "选两件物品"}
        return l.node == .free ? "放大看物品" : "点物品查词"
    }
    func showRoom(_ object:String?=nil,replace:Bool=false) {
        guard !busy,l.performable else{return}
        // A lookup never starts over a prompt, comparison or recording. The
        // caller has paused any voice turn before handing the picture over.
        if !l.listenOnly && (l.active != nil || m.media.phase == .playing) {
            m.send(.stop);m.media.stopPlayback()
        }
        usageObject=nil
        m.beginRoom(replace:replace)
        layer=replace ? .newObject : .room
        if let object {pickRoom(object)}
    }
    func pickRoom(_ id:String) {
        usageObject=nil
        let message:String?
        switch m.pick(id) {
        case .committed:
            message="已选中"+P43Content.name(id)
            layer=nil
        case .preview:
            if let r=m.room,r.purpose == .pair {message=pairLabel(r)}
            else {message=P43Content.name(id)+" · "+id}
        case .missed,.rejected,.waiting:message=m.room?.notice
        }
        if let message {UIAccessibility.post(notification:.announcement,argument:message)}
    }
    func pairLabel(_ r:P43RoomSelection)->String {
        "已选 \(r.pair.count)/2  "+r.pair.map(P43Content.name).joined(separator:"、")
    }
    @ViewBuilder func roomBody(_ t:P43UILayer)->some View {
        if let r=m.room,r.scope==l.scope {
            let enabled=r.purpose != .readOnly && !busy
            if let p=m.assets.pictures[l.layout.rawValue],let u=m.assets.images[p.id] {
                P43UIRoom(picture:p,artwork:u,highlighted:nil,select:pickRoom,interactive:enabled,
                          prefix:"p43.zoom.",selected:r.selected)
            }
            if let n=r.notice {Text(n).font(.headline).accessibilityIdentifier("p43.room.notice")}
            if r.purpose == .readOnly {Text("只听演出时可以看图。回到练习后再选物或查词。")}
            else {
                if r.purpose == .pair {
                    Text(pairLabel(r)).font(.headline).accessibilityIdentifier("p43.pair.count")
                    Text("再点已选物品可以取消。").font(.caption)
                    action("确认这两件","checkmark","p43.pair.confirm",primary:true){
                        if m.confirmRoomSelection() {layer=nil}
                    }.disabled(r.pair.count != 2)
                } else if r.purpose == .replace {
                    Text("选择要练习的物品，题目会随之更新。")
                } else if r.purpose == .find {
                    Text("在图上或列表里指一指。").font(.subheadline)
                } else if let id=r.preview {
                    previewCard(id,free:r.purpose == .free)
                } else {
                    Text("点图或下方列表查看单词，可以随时换一件。")
                }
                P43UIObjectList(objects:l.availableObjects,prefix:t == .newObject ? "p43.replaceObject.":"p43.pick.",
                                selected:r.selected,select:pickRoom).disabled(!enabled)
            }
        } else {Text("本次选物已结束，请返回后重新打开。")}
    }
    @ViewBuilder func previewCard(_ id:String,free:Bool)->some View {
        let layout=type.isAccessibilitySize ? AnyLayout(VStackLayout(alignment:.leading)) : AnyLayout(HStackLayout())
        layout {
            Text(P43Content.name(id)).font(.headline).accessibilityIdentifier("p43.preview."+id)
            line(sheetViewport)
            if !type.isAccessibilitySize {Spacer()}
            if l.active != nil {
                icon("停止听词","stop.fill","p43.preview.stop"){m.send(.stop)}
            } else {
                Button {lookupWord(id)} label:{
                    Label("听词",systemImage:"speaker.wave.2").frame(minWidth:44,minHeight:44)
                }.accessibilityIdentifier("p43.preview.play")
            }
        }
        if let n=l.notice {Text(n).font(.footnote)}
        if free {
            action("用它说一句","bubble.left","p43.preview.use"){
                if m.confirmRoomSelection() {layer=nil;if voiceActive {askSam(id)}}
            }
            action("问 Sam","mic","p43.preview.ask"){
                if m.confirmRoomSelection() {layer=nil;askSam(id)}
            }
        }
        wordDetails(id)
    }
    var exercisesBody:some View {
        VStack(alignment:.leading,spacing:8){
            Text("任选一段，每段都可以独立结束。")
            ForEach(P43Content.exercises){g in
                let ready=allowedLayout(g.initialLayout) && canStartExercise(g)
                action(g.title+(ready ? "" : "（示范暂不可用）"),"bookmark","p43.exercise."+g.id){applyStart(.startExercise(g.id))}
                    .disabled(!ready)
            }
        }
    }
    @ViewBuilder var phraseBody:some View {
        Text("在句中可听的词块不从句子里截取。播放只使用已核准本机素材。")
        ForEach(["表达","句型"],id:\.self){section in
            P43UIKicker(text:section)
            let rows=section=="表达" ? P43Content.expressions : P43Content.patterns
            ForEach(Array(rows.enumerated()),id:\.offset){_,v in
                VStack(alignment:.leading){
                    Text(verbatim:v.english).font(.headline);Text(verbatim:v.chinese+" · "+v.listen).font(.subheadline)
                    if let id=v.lineID,let url=m.assets.audio[id] {
                        Button("听"+(v.listen=="独立可听" ? "这条示范":"完整例句")){
                            m.media.playDemo(url,rate:1,onStart:{},onComplete:{},onInterrupt:{})
                        }.frame(minHeight:44)
                    }
                }
            }
        }
    }
    @ViewBuilder func clipBody(_ unfinishedOnly:Bool)->some View {
        if !unfinishedOnly && l.performable && !l.listenOnly {
            action("录音 · 只存本机，不会发送","mic","p43.clips.new"){layer=nil;m.record()}.disabled(busy)
        }
        let rows=unfinishedOnly ? m.media.clips.filter{["recoverable","unfinished"].contains($0.state)} : m.media.clips
        if rows.isEmpty {Text(unfinishedOnly ? "没有待处理的录音。" : "本次还没有可回听的片段。")}
        if let what=m.media.playbackLabel {Text(verbatim:what).font(.headline).accessibilityIdentifier("p43.clip.playing")}
        if let n=m.media.notice {Text(n).font(.footnote)}
        ForEach(Array(rows.enumerated()),id:\.element.id){index,c in
            VStack(alignment:.leading,spacing:6) {
                Text("第 \(index+1) 段").font(.headline)
                Text(clipStateName(c.state)).font(.caption)
                if c.canPlay {
                    action("听自己","play.circle","p43.clip.play."+c.id.uuidString){m.media.playClip(c.id)}
                    if m.canOfferExample(c) {
                        Text("以下两项会播放这一段对应的示范。").font(.caption)
                        action("听这道题的参考说法","speaker.wave.2","p43.clip.example."+c.id.uuidString){m.reference(c,compare:false)}
                        action("对比听：示范、本人、示范","arrow.left.and.right","p43.clip.compare."+c.id.uuidString){m.reference(c,compare:true)}
                    }
                }
                if c.state == "recoverable" {
                    action("尝试完成这段保存","arrow.clockwise","p43.clip.recover."+c.id.uuidString){m.media.recoverClip(c.id)}
                }
                if ["recoverable","unfinished"].contains(c.state) {
                    action("放弃这段未保存录音","trash","p43.clip.abandon."+c.id.uuidString){deleting=c.id;deletingUnfinished=true;promptDeletion=true}
                }
                if c.state == "available" || c.state == "pending" {
                    action(c.state == "pending" ? "重试删除本段" : "删除本段","trash","p43.clip.delete."+c.id.uuidString){
                        deleting=c.id;deletingUnfinished=false;promptDeletion=true
                    }
                }
            }.padding(.vertical,6);Divider()
        }
        if !unfinishedOnly && l.performable && !l.listenOnly && m.media.phase == .idle {action("再录一段，保留原片段","mic","p43.clip.rerecord"){layer=nil;m.record()}}
        if m.media.phase == .playing {action("停止播放","stop.fill","p43.clip.stop"){m.media.stopPlayback()}}
    }
    func clipStateName(_ s:String)->String {
        switch s {case "available":return "已保存，可回听";case "pending":return "待删除，不可播放"
        case "deleted":return "已删除";case "missing":return "文件缺失，不可播放"
        case "recoverable":return "尚未保存，可尝试恢复保存或放弃";case "unfinished":return "尚未保存且没有完整文件，可明确放弃";default:return "片段不可用"}
    }
}
