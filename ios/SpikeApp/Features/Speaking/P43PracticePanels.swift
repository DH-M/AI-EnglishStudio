import SwiftUI

@MainActor extension P43PracticeScreen {
    var landing:some View {
        VStack(alignment:.leading,spacing:12) {
            P43UIKicker(text:"MY ROOM   /   口语练习")
            Text(verbatim:sourceContext).font(.caption).foregroundStyle(P43UIStyle.quiet).accessibilityIdentifier("p43.source")
            Text(m.mode == .guided ? "和 Sam 找杯子":"聊聊这间书房").font(.largeTitle.weight(.semibold))
                .accessibilityAddTraits(.isHeader).accessibilityIdentifier("p43.landing")
            action(m.mode == .guided ? "和 Sam 说话":"直接和 Sam 聊","mic","p43.voice.start",primary:true){startVoice()}
            Text("开始说后，手机在本机识别你的话，Sam 会回应。可以不开麦，改用打字。")
                .font(.subheadline)
            if let p=m.assets.pictures[l.layout.rawValue],let url=m.assets.images[p.id] {
                P43UIRoom(picture:p,artwork:url,highlighted:nil,select:{_ in},interactive:false)
                    .frame(maxHeight:176,alignment:.leading).accessibilityHidden(true)
            }
            if m.mode == .guided {
                if let s=m.resume,m.storeWarning==nil {
                    if allowedLayout(s.layout),P43Content.canRestore(s) {
                        action("继续上次的故事","arrow.uturn.forward","p43.resumeStory",primary:true){m.send(.restoreStory(s))}
                    } else {Text("上次练习图或内容版本已变化，请重新选择。").font(.footnote)}
                }
                action(m.resume == nil ? "离线跟练":"离线跟练 · 从头练","play.fill","p43.startStory"){applyStart(.startStory(.s06a))}
                Text("自己练，不自动收音。可以只听，或按选择排演。").font(.footnote)
                P43UIKicker(text:"只练一段")
                action("第一幕 · 看见杯子","eye","p43.act.1"){applyStart(.startStory(.s06a))}
                action("第二幕 · 帮 Sam 找杯子","magnifyingglass","p43.act.2"){applyStart(.startStory(.s07a))}
                action("杯子在哪儿？先练说位置","bubble.left","p43.startPosition"){applyStart(.startStory(.s07d))}
                action("第三幕 · 换你问书的位置","arrow.left.arrow.right","p43.act.3"){applyStart(.startStory(.s08a))}
                action("自选练习","square.grid.2x2","p43.exercises"){layer = .exercises}
            } else {
                action("自己讲","bubble.left","p43.direct"){applyStart(.startFree(topic:nil,start:0))}
                Text("离线自练，不自动收音。可随时转为和 Sam 说话。").font(.footnote)
                if let b=m.bookmark,m.storeWarning==nil {
                    if P43Content.canRestore(b),allowedLayout(b.layout) {
                        action("继续收藏的话题","bookmark.fill","p43.savedTopic"){m.send(.restoreBookmark(b))}
                    } else {Text("收藏的图或版本不可用，请重选话题。").font(.footnote)}
                    action("移除话题书签","bookmark.slash","p43.clearBookmark"){m.send(.clearBookmark)}
                }
                P43UIKicker(text:"或选一个话题")
                ForEach(P43Content.topics){t in
                    action(t.title,"text.bubble","p43.topic."+t.id){chosenTopic=t.id;layer = .topics}
                }
            }
            action("练习图与房间","photo","p43.layouts"){layer = .layouts}
            action("表达和句型小册","text.book.closed","p43.phrases"){layer = .phrases}
        }
    }

    var sourceContext:String {
        switch m.entry.source {case .today:return "从今日推荐进入 · 返回后仍可继续听力"
        case .hub:return "从 My Room 模式页进入 · 随时返回选模式"
        case .recap:return "从听力小结进入 · 回去仍是刚才的小结"
        case .card:return "从探索词卡进入 · 回去仍看这张词卡"}
    }
    @ViewBuilder var performanceControls:some View {
        // These controls belong to the actual listen-only presentation (never a placeholder).
        Text("只听演出").font(.headline).accessibilityAddTraits(.isHeader)
            .accessibilityIdentifier("p43.performance")
            .accessibilityHint("示范角色的对话，不算你已找到或说过。")
        action("播放对话","play.circle","p43.performance.play",primary:true){m.send(.playPerformance)}
        action("回到练习","arrow.uturn.backward","p43.performance.return"){handle(.listen)}
        if caption {line(mainViewport)}
    }
    @ViewBuilder var practice:some View {
        P43UIKicker(text:m.mode == .guided ? "故事练习   /   "+P43UIStyle.layoutName(l.layout) : "离线自练   /   "+P43UIStyle.layoutName(l.layout))
        Text(verbatim:nodeTitle).font(.title2.bold()).accessibilityAddTraits(.isHeader).accessibilityIdentifier("p43.task."+l.node.rawValue)
        if !l.listenOnly,l.node == .s08b,caption,layer == nil {line(mainViewport)}
        Text(verbatim:taskPrompt).fixedSize(horizontal:false,vertical:true).accessibilityIdentifier("p43.taskPrompt")
        if !l.listenOnly,let (scope,id)=m.foundFeedback,scope==l.scope {
            status("指到了"+P43Content.name(id)+"。","p43.found")
        }
        if let p=m.assets.pictures[l.layout.rawValue],let url=m.assets.images[p.id] {
            P43UIRoom(picture:p,artwork:url,highlighted:highlightedObject,select:openObject,interactive:!busy && !l.listenOnly,highlightedHint:referenceHint)
                .frame(maxHeight:type.isAccessibilitySize ? 170 : 260).frame(maxWidth:.infinity)
            VStack(spacing:6) {
                action(roomActionTitle,"viewfinder","p43.zoom"){showRoom()}
                if !l.listenOnly {
                    action("和 Sam 说话","mic","p43.voice.open"){startVoice()}
                }
                if !l.listenOnly && (l.node == .free || (l.node == .exercise && ["G10","G13","G17","G18","G20","G21"].contains(l.exerciseID ?? ""))) {action("换练习图","photo.on.rectangle","p43.changeLayout"){layer = .layouts}}
            }.disabled(busy)
            if busy {Text("录音或保存期间，先完成当前操作再选物。").font(.footnote)}
        }
        if l.listenOnly {
            action("下一幕或结束演出","forward.end","p43.performance.next"){m.send(.nextPerformance)}
        } else {
            if l.node == .free {freePanel} else {guidedPanel}
            if caption,layer == nil,l.node != .s08b {line(mainViewport)}
            if l.display != nil {
                action("藏起来，自己再说","eye.slash","p43.hide"){m.send(.hideExample)}
            }
            HStack {
                if l.canReplay {action("重新听","arrow.counterclockwise","p43.replay"){m.send(.repeatLast)}}
                action(l.slow ? "0.8× 慢速":"1× 原速","speedometer","p43.speed"){m.send(.setSlow(!l.slow))}
            }.disabled(busy)
            if l.facts.contains(where:{ $0.scope.taskID==l.scope.taskID && $0.helpKind=="word" }) {
                status("刚才查过词，可以回到原句再试。","p43.wordWasUsed")
            }
        }
    }
    var highlightedObject:String? {
        if l.listenOnly {return nil}
        if let (scope,id)=m.foundFeedback,scope==l.scope {return id}
        switch l.node {case .s06a:return l.active == nil ? nil : "cup";case .s06Transfer:return "book";case .exercise where l.exerciseID=="G02":return "book"
        case .free:return l.objectID;default:return nil}
    }
    var referenceHint:String? {l.node == .s06Transfer || (l.node == .exercise && l.exerciseID=="G02") ? "Sam 正指向这里" : nil}
    var nodeTitle:String {l.listenOnly ? "听 Sam 和学习者示范" : l.publicTitle}
    var taskPrompt:String {l.listenOnly ? "可以随时停下；角色示范不算你已找到或说过。" : l.publicPrompt}
    var guidedPanel:some View {
        VStack(alignment:.leading,spacing:8) {
            speaker("和 Sam 练习")
            if [.s08a,.s08Thanks].contains(l.node) || (l.node == .exercise && ["G17","G18","G19","G20","G21","G23","G24"].contains(l.exerciseID ?? "")) {
                status("Sam 只按你明确选择的意思回应。","p43.explicitOnly")
                guidedIntent
                if l.facts.contains(where:{$0.kind=="selfReport" && $0.scope==l.scope}) {status("已记下你的开口标记，尚未替你提问。","p43.markedSpeech")}
            }
            if l.exerciseID=="G07" {
                Text(l.pairObjects.isEmpty ? "任选两样：点图中物品，也可打开选择列表。" : "已选："+l.pairObjects.map(P43Content.name).joined(separator:"、"))
                    .accessibilityIdentifier("p43.chosenPair")
            }
            action("需要多少提示 · "+strengthName(l.strength),"slider.horizontal.3","p43.strength"){ layer = .ways }.disabled(busy)
        }
    }
    @ViewBuilder var guidedIntent:some View {
        if l.node == .s08Thanks || l.exerciseID=="G24" {
            action("向 Sam 道谢","hand.wave","p43.intent.thank"){explicit(.thank)}
        } else if l.exerciseID=="G19" {
            action("请 Sam 帮忙","person.2","p43.intent.requestHelp"){explicit(.requestHelp)}
            if l.facts.contains(where:{$0.scope.sessionID==l.scope.sessionID && $0.kind=="intentConfirmed" && $0.phase=="requestHelp"}) {
                ForEach(P43Content.objects(in:l.layout).filter{P43Content.answer($0,in:l.layout) != nil},id:\.self){o in
                    action("明确要找"+P43Content.name(o),"magnifyingglass","p43.intent.help."+o){explicit(.location(o))}
                }
            }
        } else if l.exerciseID=="G20" || l.exerciseID=="G21" {
            let object=l.exerciseID=="G20" ? "book":"cup", place=l.exerciseID=="G20" ? "on-chair":"on-desk"
            action("问 Sam："+P43Content.name(object)+"在"+P43Content.locationName(place)+"吗？","questionmark.bubble","p43.intent.verify"){explicit(.confirmLocation(object,place))}
        } else {
            let object=l.objectID ?? (l.exerciseID=="G18" ? "cup" : "book")
            action("问 Sam "+P43Content.name(object)+"在哪儿","questionmark.bubble","p43.intent."+object){explicit(.location(object))}
        }
    }
    var freePanel:some View {
        VStack(alignment:.leading,spacing:8) {
            status("自己说的话只属于你。设备不会判断你说了什么。","p43.free.local")
            if let object=l.objectID {status("这次想说："+P43Content.name(object),"p43.free.object")}
            if l.facts.contains(where:{$0.kind=="entryExposure" && $0.scope==l.scope}) {
                status("刚才的词卡已提供本题的参考说法。现在可以自己试试。","p43.entry.exampleOffered")
            }
            if l.style == .rehearsal {
                Text("和 Sam 排演 · 按选择回应").font(.headline).accessibilityIdentifier("p43.rehearsal")
                if l.topicID == "F05" {action("请 Sam 帮忙","person.2","p43.propose.help"){requestRehearsal(.requestHelp)}}
                ForEach(P43Content.objects(in:l.layout).filter{ P43Content.answer($0,in:l.layout) != nil },id:\.self){object in
                    action("想问"+P43Content.name(object)+"在哪儿","questionmark.bubble","p43.propose."+object){requestRehearsal(.location(object))}
                }
                if let object=l.objectID,P43Content.answer(object,in:l.layout) != nil,l.topicID != "F05" {
                    Menu("确认一个位置…") {
                        ForEach(["on-desk","on-chair","under-desk"],id:\.self){place in
                            Button(P43Content.name(object)+"在"+P43Content.locationName(place)+"吗？"){requestRehearsal(.confirmLocation(object,place))}
                        }
                    }.frame(minHeight:44).accessibilityIdentifier("p43.propose.position")
                }
                action("想向 Sam 道谢","hand.wave","p43.propose.thank"){requestRehearsal(.thank)}
                if let pending=l.pendingIntent {
                    action(confirmLabel(pending),"checkmark.circle","p43.confirm",primary:true){m.send(.confirm)}
                }
            } else if l.style == .inspiration {
                Text(verbatim:l.directionText ?? "先看看眼前的物品，挑一个想讲的方向。")
                    .font(.body.weight(.medium)).accessibilityIdentifier("p43.direction")
                action("给我另一个方向","sparkles","p43.inspire"){m.send(.inspire)}
            }
            if l.style == .solo,let text=l.directionText,l.direction>=0 || l.topicID==nil {Text(verbatim:text).font(.body.weight(.medium)).accessibilityIdentifier("p43.direction")}
            if l.length == .sequence {Text("先介绍 → 加位置 → 说用途或感受").accessibilityIdentifier("p43.sequence")}
            action("换练习方式或提示长度","slider.horizontal.3","p43.ways"){layer = .ways}
            action("换话题","square.grid.2x2","p43.changeTopic"){handle(.topics)}
        }.disabled(busy)
    }
    func confirmLabel(_ v:P43Intent)->String {
        switch v {case .location(let object):return "确认问 "+P43Content.name(object)+" 的位置"
        case .confirmLocation(let object,let p):return "确认问："+P43Content.name(object)+"在"+P43Content.locationName(p)+"吗？"
        case .thank:return "确认道谢";case .requestHelp:return "确认向 Sam 求助"}
    }
    func strengthName(_ s:P43Strength)->String {
        switch s {case .follow:return "跟着说";case .trySpeaking:return "试着说";case .independent:return "自己来"}
    }
    @ViewBuilder var recap:some View {
        P43UIKicker(text:"本次回顾   /   MY ROOM")
        Text("这次怎样练的").font(.largeTitle.bold()).accessibilityAddTraits(.isHeader).accessibilityIdentifier("p43.recap")
        ForEach(Array(l.recap.enumerated()),id:\.offset){_,text in Text(verbatim:text).font(.body)}
        if let advice=l.recommendation {Text(verbatim:advice).font(.subheadline)}
        if !m.media.clips.isEmpty {
            let available=m.media.clips.filter(\.canPlay).count
            Text("目前可回听 \(available) 段。").accessibilityIdentifier("p43.clipCount")
            action("查看我的片段","waveform","p43.clips"){layer = .clips}
        }
        if m.mode == .guided {
            action("去自由口语，换我来问","bubble.left.and.bubble.right","p43.toFree",primary:true){m.beginFreeAfterStory()}
        } else if m.storeWarning==nil, l.topicID != nil {
            action("下次再讲这个话题","bookmark","p43.bookmark"){m.send(.saveBookmark)}
        }
        action("另选一段练习","rectangle.grid.1x2","p43.newLanding"){m.newLanding()}
        action("返回来源页","arrow.uturn.backward","p43.recap.back"){handle(.back)}
    }
}
