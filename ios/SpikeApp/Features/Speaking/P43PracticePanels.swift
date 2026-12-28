import SwiftUI

@MainActor extension P43PracticeScreen {
    var landing:some View {
        VStack(alignment:.leading,spacing:12) {
            P43UIKicker(text:"MY ROOM   /   口语练习")
            Text(verbatim:sourceContext).font(.caption).foregroundStyle(P43UIStyle.quiet).accessibilityIdentifier("p43.source")
            Text(m.mode == .guided ? "和 Sam 找杯子":"看图自己说").font(.largeTitle.weight(.semibold))
                .accessibilityAddTraits(.isHeader).accessibilityIdentifier("p43.landing")
            Text(m.mode == .guided ? "你可以直接说，也可以只听。Sam 按你选择的情节回应，不判断你说得对不对。":"离线自练 · 不自动听你说话。看图自己说，可按需听示范。")
            if let p=m.assets.pictures[l.layout.rawValue],let url=m.assets.images[p.id] {
                P43UIRoom(picture:p,imageURL:url,highlighted:nil,select:{_ in},interactive:false)
                    .frame(maxHeight:176,alignment:.leading).accessibilityHidden(true)
            }
            if m.mode == .guided {
                if let s=m.resume,m.storeWarning==nil {
                    if allowedLayout(s.layout),P43Content.canRestore(s) {
                        action("继续上次的故事","arrow.uturn.forward","p43.resumeStory",primary:true){m.send(.restoreStory(s))}
                    } else {Text("上次练习图或内容版本已变化，请重新选择。").font(.footnote)}
                }
                action(m.resume == nil ? "开始完整故事":"从头练","play.fill","p43.startStory",primary:true){applyStart(.startStory(.s06a))}
                P43UIKicker(text:"只练一段")
                action("第一幕 · 看见杯子","eye","p43.act.1"){applyStart(.startStory(.s06a))}
                action("第二幕 · 帮 Sam 找杯子","magnifyingglass","p43.act.2"){applyStart(.startStory(.s07a))}
                action("杯子在哪儿？先练说位置","bubble.left","p43.startPosition"){applyStart(.startStory(.s07d))}
                action("第三幕 · 换你问书的位置","arrow.left.arrow.right","p43.act.3"){applyStart(.startStory(.s08a))}
                action("自选练习","square.grid.2x2","p43.exercises"){layer = .exercises}
            } else {
                action("直接开口","bubble.left","p43.direct",primary:true){applyStart(.startFree(topic:nil,start:0))}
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
    @ViewBuilder var practice:some View {
        P43UIKicker(text:m.mode == .guided ? "故事练习   /   "+P43UIStyle.layoutName(l.layout) : "离线自练   /   "+P43UIStyle.layoutName(l.layout))
        Text(verbatim:nodeTitle).font(.title2.bold()).accessibilityAddTraits(.isHeader).accessibilityIdentifier("p43.task."+l.node.rawValue)
        Text(verbatim:taskPrompt).fixedSize(horizontal:false,vertical:true).accessibilityIdentifier("p43.taskPrompt")
        if let p=m.assets.pictures[l.layout.rawValue],let url=m.assets.images[p.id] {
            P43UIRoom(picture:p,imageURL:url,highlighted:highlightedObject,select:openObject,interactive:!busy && !l.listenOnly)
                .frame(maxHeight:type.isAccessibilitySize ? 170 : 260).frame(maxWidth:.infinity)
            HStack {
                action("放大或选物","viewfinder","p43.zoom"){layer = .room}
                if l.node == .free || (l.node == .exercise && ["G10","G13","G17","G18","G20","G21"].contains(l.exerciseID ?? "")) {action("换练习图","photo.on.rectangle","p43.changeLayout"){layer = .layouts}}
            }.disabled(busy || l.listenOnly)
        }
        if l.listenOnly {
            Text("只听演出 · 角色示范，不算你已找到或说过。").font(.subheadline).accessibilityIdentifier("p43.performance")
            if caption { line(mainViewport) }
            action("播放这段对话","play.circle","p43.performance.play",primary:true){m.send(.playPerformance)}
            action("下一幕或结束演出","forward.end","p43.performance.next"){m.send(.nextPerformance)}
            action("回到我刚才的练习","arrow.uturn.backward","p43.performance.return"){handle(.listen)}
        } else {
            if l.node == .free {freePanel} else {guidedPanel}
            if caption,layer == nil {line(mainViewport)}
            if l.display != nil {
                action("藏起来，自己再说","eye.slash","p43.hide"){m.send(.hideExample)}
            }
            HStack {
                if l.lastLineID != nil || l.questionID != nil {action("重新听","arrow.counterclockwise","p43.replay"){m.send(.repeatLast)}}
                action(l.slow ? "0.8× 慢速":"1× 原速","speedometer","p43.speed"){m.send(.setSlow(!l.slow))}
            }.disabled(busy)
            if l.facts.contains(where:{ $0.scope.taskID==l.scope.taskID && $0.helpKind=="word" }) {
                status("刚才查过词，可以回到原句再试。","p43.wordWasUsed")
            }
        }
    }
    var highlightedObject:String? {
        if l.listenOnly {return nil}
        switch l.node {case .s06a:return l.active == nil ? nil : "cup";case .s06Transfer:return l.active == nil ? nil : "book"
        case .free:return l.objectID;default:return nil}
    }
    var nodeTitle:String {
        if l.listenOnly{return "听 Sam 和学习者示范"}
        switch l.node {
        case .s06a,.s06b,.s06Transfer:return "第一幕 · 你看见了什么？"
        case .s07a,.s07d,.s07c,.s07f:return "第二幕 · 帮 Sam 找杯子"
        case .s08a,.s08b,.s08Thanks:return "第三幕 · 换你问 Sam"
        case .exercise:return P43Content.exercise(l.exerciseID ?? "")?.title ?? "自选练习"
        case .free:return P43Content.topic(l.topicID)?.title ?? "直接开口"
        default:return "My Room"
        }
    }
    var taskPrompt:String {
        if l.listenOnly{return "这是示范角色之间的对话，你可以在任一句停下。"}
        switch l.node {
        case .s06a:return "听 Sam 说，再跟着说。只说一个词也可以。"
        case .s06b:return "试着把看见的东西连成一句。"
        case .s06Transfer:return "看看 Sam 指的东西，先自己说一遍。"
        case .s07a:return "Sam 找不到一样东西。你可以先说，再在图上指给他看。"
        case .s07d:return "Sam 想知道杯子的位置。说说它在哪儿，一个词也可以。"
        case .s07c:return "听听 Sam 找到杯子时说了什么。"
        case .s07f:return "Sam 在谢谢你帮他找到杯子。想回应就试试。"
        case .s08a:return "你的书找不到了。先试着问 Sam，再确认你想问的事。"
        case .s08b:return "听 Sam 按这幅图回答。想指出书来，就点图中的书。"
        case .s08Thanks:return "想谢谢 Sam 吗？也可以直接结束。"
        case .exercise:return P43Content.exercise(l.exerciseID ?? "")?.prompt ?? "看看画面，自己试着说。"
        case .free:
            if let t=P43Content.topic(l.topicID),t.starts.indices.contains(l.startIndex) {return t.starts[l.startIndex]+"。用自己的话说，想停就停。"}
            return "选一样东西或直接讲。不用录音，不设倒计时。"
        default:return "看看房间。"
        }
    }
    var guidedPanel:some View {
        VStack(alignment:.leading,spacing:8) {
            speaker("和 Sam 练习")
            if [.s08a,.s08Thanks].contains(l.node) || (l.node == .exercise && ["G17","G18","G19","G20","G21","G23","G24"].contains(l.exerciseID ?? "")) {
                status("Sam 只按你明确选择的意思回应。","p43.explicitOnly")
                guidedIntent
            }
            action(strengthName(l.strength)+" · 切换方式","slider.horizontal.3","p43.strength"){ layer = .ways }.disabled(busy)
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
