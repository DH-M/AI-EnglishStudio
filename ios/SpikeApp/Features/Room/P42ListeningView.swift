import SwiftUI
import AVFoundation
import StudioDomain

private struct P42PracticeHomeRequestKey:EnvironmentKey {
    static let defaultValue:()->Void = {}
}
extension EnvironmentValues {
    /// Nested learning panels use the owner's silence → durable settlement → home path.
    var p42RequestPracticeHome:()->Void {
        get {self[P42PracticeHomeRequestKey.self]}
        set {self[P42PracticeHomeRequestKey.self]=newValue}
    }
}

@MainActor
struct P42ListeningView: View {
    @Environment(\.scenePhase) private var phase
    @Environment(\.dismiss) private var dismiss
    @Environment(\.p42GoHome) private var goHome
    let entry:P42PracticeEntry
    @State private var leaving=false
    @State private var abandon=false
    @State private var homeTicket:UUID?
    @StateObject private var model: P42ListeningModel
    @State private var panel: Panel?
    @State private var panelDetent:PresentationDetent = .medium
    @State private var skipConfirm = false
    @AppStorage("p42.formal.goal.v1") private var goal = 2
    @AppStorage("p42.formal.showGrowth.v1") private var showGrowth = true
    private enum Panel: String, Identifiable { case help, listen, cards; var id:Self { self } }
    init(workspace:StudioWorkspace,entry:P42PracticeEntry = .resume) { self.entry=entry; _model = StateObject(wrappedValue:P42ListeningModel(workspace:workspace,tracksLanding:true)) }

    var body: some View {
        ScrollViewReader { scroll in
            ScrollView {
                VStack(alignment:.leading,spacing:13) {
                    title.id("top")
                    if let failure = model.failure {
                        Label("学习记录需要确认",systemImage:"exclamationmark.circle").font(.headline)
                        Text(failure)
                        if model.pending != nil { button("重试保存","p42f.retrySave") { model.retry() } }
                        button("重新读取","p42f.reload") { model.load() }
                    } else if model.state == nil && model.landingEntry == .interrupted {
                        entryStatus
                    } else if model.returnSync.showsSurface {
                        P42ReturnSurface(model:model)
                    } else if model.state != nil && model.landingEntry != .result(.ready) {
                        entryStatus
                    } else if let c = model.course, let s = model.state {
                        Group {
                            scene(c,s)
                            if let gate = s.feedback, let t = model.feedbackNode { feedbackPanel(c,gate,t) }
                            else if let t = model.node {
                                P42LessonModes(course:c,model:model)
                                taskPanel(c,s,t)
                            }
                            else { P42LessonModes(course:c,model:model); summary(c,s) }
                        }.disabled(model.busy)
                    } else { ProgressView("正在打开离线课程…") }
                }.frame(maxWidth:580,alignment:.leading).padding(.horizontal,16).padding(.bottom,26)
                    .frame(maxWidth:.infinity)
            }
            .accessibilityIdentifier("p42f.practice.scroll")
            .onChange(of:model.state?.attempt.id) { _,_ in
                panel = nil; scroll.scrollTo("top",anchor:.top)
            }
            .onChange(of:model.state?.feedback?.completedAttempt) { prior,now in
                if prior != nil && now == nil { panel = nil; scroll.scrollTo("top",anchor:.top) }
            }
        }.background(P41Ink.paper.ignoresSafeArea()).foregroundStyle(P41Ink.ink).tint(P41Ink.green)
            .navigationTitle("听力互动").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement:.topBarTrailing) { homeButton } }
            .task { if model.state == nil && !model.loading && model.failure == nil && model.landingEntry == .waiting { model.load() } }
            .task(id:model.state != nil && !model.returnSync.showsSurface) {
                if model.ready && !model.returnSync.showsSurface && model.landingEntry == .waiting { await startEntry(false) }
            }
            .onChange(of:model.returnSync.phase) { _,now in
                if now == .recap || now == .changed { model.landingEntry = .result(.ready) }
            }
            .onChange(of:model.failure) { _,error in if error==nil { model.checkReturnIfNeeded() } }
            .onAppear { model.mounted = true; model.visible = phase == .active; if model.visible { model.checkReturnIfNeeded() } }
            .onDisappear { homeTicket=nil; leaving=false; model.leavePresentation("leavingView"); model.flagReturnCheck() }
            .onChange(of:phase) { _,p in if p != .active {
                    if leaving { model.mounted=true }; homeTicket=nil; leaving=false; model.leavePresentation("background"); model.flagReturnCheck()
                } else { model.visible=model.mounted; if model.visible { model.checkReturnIfNeeded() } } }
            .onReceive(NotificationCenter.default.publisher(for:AVAudioSession.interruptionNotification)) { n in
                guard let raw = n.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
                      AVAudioSession.InterruptionType(rawValue:raw) == .began else { return }
                model.systemStop("systemInterruption")
            }
            .onP42OutputChange { model.systemStop("outputChanged") }
            .sheet(item:$panel,onDismiss:{
                // Help tap dismisses the menu before showing an inline hint. Stop only sheet-owned audio.
                if ["card","intensive"].contains(model.playingEntry ?? "") || model.looping || model.hasPausedLine || model.hasReferenceOutput { model.stop("sheetClosed") }
            }) { p in
                if let c = model.course {
                    NavigationStack {
                        ScrollView {
                            VStack(alignment:.leading,spacing:14) {
                                if p == .help { helpMenu }
                                if p == .cards { P42FormalCards(course:c,model:model) }
                                if p == .listen,let t = model.node { P42FormalListeningPanel(course:c,node:t,model:model).onAppear { model.reportPresented("chunk",applies:true) } }
                            }.padding().disabled(model.busy)
                        }.accessibilityIdentifier(p == .cards ? "p42f.cards.scroll" : "p42f.reference.scroll")
                            .background(P41Ink.paper).navigationTitle(p == .help ? "学习帮助" : (p == .cards ? "词与实物" : "分段听"))
                            .navigationBarTitleDisplayMode(.inline)
                            .toolbar { ToolbarItem(placement:.cancellationAction) { homeButton }; ToolbarItem(placement:.confirmationAction) {
                                Button("关闭") { model.stop("sheetClosed"); panel = nil }.accessibilityIdentifier("p42f.closeHelp")
                            } }
                    }.presentationDetents([.medium,.large],selection:$panelDetent)
                }
            }
            .alert("这一步还不能确认",isPresented:$abandon) {
                Button("留在这里重试",role:.cancel) {}
                Button("按已保存位置回首页") { model.leavePresentation("home");goHome() }
            } message:{Text("离开只保留上一次保存成功的进度，不会把失败的操作算作完成。")}
            .alert("跳过这条指令？",isPresented:$skipConfirm) {
                Button("跳过") { if let t = model.node { model.finish(t,skip:true) } }
                Button("留在这里",role:.cancel) {}
            } message:{ Text("保留已做的事情，不计作完成，也不移动物品。") }
            .environment(\.p42RequestPracticeHome,requestHome)
    }
    @ViewBuilder private var entryStatus:some View {
        switch model.landingEntry {
        case .result(.confirmReplace(let why)):
            Text(why)
            button("保留原练习","p42h.keep") { model.landingEntry = .result(.ready) }
            button("确认切换","p42h.replace") { requestEntry(true) }
        case .result(.unavailable(let why)):
            Text(why); button("重试","p42h.retryEntry") { requestEntry(false) }
        case .interrupted:
            Text(P42EntryPhase.interruptedMessage).accessibilityIdentifier("p42h.entryInterrupted")
            button("重试打开练习","p42h.retryEntry") { requestEntry(false) }
            if model.state != nil {button("查看当前保存的练习","p42h.keep") { model.landingEntry = .result(.ready) }}
        default: ProgressView("正在打开练习…")
        }
    }
    private func requestEntry(_ replace:Bool) {
        let lease=model.entryLease
        Task { @MainActor in
            guard model.entryLease==lease,!Task.isCancelled else{return}
            if model.state==nil {model.retryInterruptedRead();return}
            await startEntry(replace,lease:lease)
        }
    }
    private func startEntry(_ replace:Bool,lease:P42EntryLease?=nil) async {
        await model.openEntry(entry,origin:.landing,replace:replace,expectedLease:lease)
    }
    private var homeButton:some View {
        Button("首页",action:requestHome).frame(minWidth:44,minHeight:44).accessibilityIdentifier("p42h.home")
    }
    private func requestHome() {
            guard !leaving else { return }
            let ticket=UUID();homeTicket=ticket;leaving=true
            // Invalidate synchronously, not when a later SwiftUI disappearance is delivered.
            model.leavePresentation("home")
            Task {
                let settled=await model.settleForHome()
                guard homeTicket==ticket else { return }
                if settled { panel=nil; goHome() }
                else { panel=nil; model.mounted=true; model.visible=phase == .active; model.checkReturnIfNeeded(); abandon=true }
                leaving=false
            }
    }
    private var title: some View {
        HStack(spacing:10) {
            P41SamPortrait().frame(width:42,height:42)
            VStack(alignment:.leading,spacing:2) {
                Text("FIELD LESSON  /  01").font(.caption2.weight(.semibold)).tracking(1.2).foregroundStyle(P41Ink.brass)
                Text(model.exploring ? "随意探索" : (model.node == nil ? "练习小结" : (isWord ? "听单词，点物品" : "听句子，做动作"))).font(.system(.title2,design:.serif).weight(.semibold))
            }
            Spacer()
        }
    }
    private func scene(_ c:P42FormalCourse,_ s:P42FormalState) -> some View {
        P42FormalScene(course:c,state:s,node:model.node,selected:model.selected ?? (s.feedback == nil || model.exploring ? nil : model.feedbackNode?.target),demo:model.demo,
            exploring:model.exploring,broad:model.displayedHelp?.kind == "range",
            choose:{model.choose($0)},drop:{model.drag($0,to:$1,other:$2)},blank:{if model.ready { model.blank() }})
            .clipShape(RoundedRectangle(cornerRadius:18)).disabled(!model.ready)
    }
    @ViewBuilder private func taskPanel(_ c:P42FormalCourse,_ s:P42FormalState,_ t:P42FormalCourse.Node) -> some View {
        let track = ["extension":"拓展练习","words":"听单词，点物品","random":"随机挑战","card":"词卡关联练习","review":"再练一练"][s.group] ?? "听力练习"
        Text(s.group == "core" ? "第 \(s.index + 1) 项，共 \(c.core.count) 项" : "\(track) · \(s.index+1) / \(s.plan(c).count)")
            .font(.callout.weight(.semibold)).foregroundStyle(P41Ink.brass).accessibilityIdentifier("p42f.step."+t.id)
        if model.exploring {
            Text("随意点选，听听身边物品的英文。不改变这一步的进度。")
            if let id = model.exploredObject, let card = c.cards.first(where:{$0.objectID == id}) { P42CardDetail(course:c,card:card,model:model,taskID:t.id).id(card.id).onAppear { model.fact("exploredObject",id); model.reportPresented("explore",applies:c.cardApplies(id,to:t)) } }
            button("回到刚才的指令","p42f.return") {
                model.stop("exploreClosed"); model.exploredObject = nil; model.exploring = false; model.notice = nil
            }
        } else {
            P42GuidedChoice(course:c,model:model,node:t)
            Text(t.action == "place" ? "听完后，拖动物品；也可以先点物品，再点位置。" :
                (t.action == "pickup" ? "听完后，点一下你想拿起的物品。" : (isWord ? "先听单词，再点房间里的物品。" : "先听指令，再点房间里的物品。")))
                .font(.subheadline).fixedSize(horizontal:false,vertical:true)
            Button {
                if model.playingEntry == "prompt" && (model.playing == "playing" || model.playing == "preparing") { model.stop("userStop") }
                else { model.playPrompt() }
            } label: {
                Label(playTitle,systemImage:model.playing == "playing" ? "stop.fill" : "speaker.wave.2.fill")
                    .frame(maxWidth:.infinity,minHeight:46).foregroundStyle(.white).background(P41Ink.green,in:RoundedRectangle(cornerRadius:12))
            }.buttonStyle(.plain).accessibilityIdentifier("p42f.play").accessibilityValue(playStatus)
            if model.playingEntry == "prompt", model.playing == "playing" || model.playing == "paused" {
                button(model.playing == "paused" ? "从暂停处继续" : "暂停","p42f.pause") { model.pauseOrResume() }
            }
            if let src = model.voiceSource { Text(src).font(.caption).foregroundStyle(P41Ink.brass) }
            if let h = model.displayedHelp {
                VStack(alignment:.leading,spacing:4) {
                    Text(h.text).font(.headline).accessibilityIdentifier("p42f.caption")
                    if h.kind == "english" {
                        P42CaptionLinks(course:c,model:model,node:t)
                        Button("译") { model.requestHelp("chinese") }.frame(minHeight:44)
                    }
                    Button("收起提示") { model.closeHelp() }
                }.id(h.attempt.uuidString+h.kind).onAppear { model.appeared(h) }
            }
            if let n = model.notice {
                Text(n).font(.footnote).accessibilityIdentifier("p42f.notice")
            }
            if s.attempt.pendingWrong != nil {
                button("刚才是误触","p42f.correctMistap") { model.correctMisTap() }
            }
            if s.attempt.errors + (s.attempt.pendingWrong == nil ? 0 : 1) >= 2 {
                Text("如果愿意，可以放慢一点，或看看范围。").font(.footnote).foregroundStyle(P41Ink.brass)
            }
            if !model.destinationChoices.isEmpty {
                Text("你想放在哪里？").font(.headline)
                ForEach(model.destinationChoices) { z in
                    Button((c.item(z.destination)?.label ?? "物品") + (z.relation == "under" ? "下方" : "上面")) {
                        if let i = model.selected { model.land(i,zone:z) }
                    }.frame(minHeight:44).accessibilityIdentifier("p42f.zone."+z.id)
                }
            }
            if t.action == "place", let moving = model.selected, model.destinationChoices.isEmpty {
                DisclosureGroup("选择具体位置（也可直接点房间）") {
                    ForEach(c.zones) { z in
                        Button((c.item(z.destination)?.label ?? "物品") + (z.relation == "under" ? "下方" : "上面")) {
                            model.land(moving,zone:z)
                        }.frame(minHeight:44).accessibilityIdentifier("p42f.specificZone."+z.id)
                    }
                }
            }
            if t.action == "pickup", model.selected == t.target { button("确认拿起","p42f.confirmPickup") { model.confirmPickup() } }
            if model.selected != nil { button(t.action == "pickup" ? "轻放回去" : "取消选择","p42f.cancel") { model.blank() } }
            adaptivePair {
                button("0.8 倍慢听","p42f.slow") { model.playPrompt(slow:true) }
                button("需要帮助","p42f.help") { open(.help) }
            }
            adaptivePair {
                button("词与实物","p42f.cards") { open(.cards) }
                button("分段听","p42f.intensive") { open(.listen) }
            }
            adaptivePair {
                button("自由探索","p42f.free") { model.closeHelp(); model.exploring = true; model.notice = nil }
                button("跳过","p42f.skip") { skipConfirm = true }
            }
            if s.group == "extension" {
                button("先休息，离开时保存位置","p42f.rest") { dismiss() }
            }
        }
    }
    @ViewBuilder private func feedbackPanel(_ c:P42FormalCourse,_ gate:P42FeedbackCheckpoint,_ t:P42FormalCourse.Node) -> some View {
        VStack(alignment:.leading,spacing:8) {
            Text("刚才的操作已保存").font(.headline).accessibilityIdentifier("p42f.feedback")
            if model.exploring {
                Text("可以点选房间物品。回到这里后不会自动播放。")
                if let id = model.exploredObject, let card = c.cards.first(where:{$0.objectID == id}) { P42CardDetail(course:c,card:card,model:model,taskID:t.id).id(card.id).onAppear { model.fact("exploredObject",id); model.reportPresented("explore",applies:c.cardApplies(id,to:t)) } }
                button("回到刚才的反馈","p42f.return") { model.stop("exploreClosed"); model.exploredObject = nil; model.exploring = false }
            } else {
                if let line = c.clip(t.correctFeedbackAudioID) {
                    Text(line.text).font(.system(.headline,design:.serif))
                    if let zh = c.translations[line.id] {
                        P42FeedbackLineTranslation(chinese:zh,onReveal:{model.stop("feedbackTranslation")},onShown:{model.recordResultTranslation(task:t.id,attempt:gate.completedAttempt,clip:line.id)})
                    }
                }
                if gate.phase == .waiting {
                    button(model.beat == nil ? "继续" : "暂停","p42f.beat") {
                        if model.beat == nil { model.resumeFeedback() } else { model.stop("pause") }
                    }
                } else if model.playingEntry == "feedback", model.playing == "playing" || model.playing == "paused" {
                    button(model.playing == "paused" ? "从暂停处继续" : "暂停反馈","p42f.feedbackPause") { model.pauseOrResume() }
                } else {
                    button("播放反馈","p42f.feedbackPlay") { model.resumeFeedback() }
                }
                if model.playing == "failed", let n = model.notice { Text(n).font(.footnote) }
                if model.beat == nil && !(model.playing == "playing" || model.playing == "preparing") {
                    button("不重播，继续","p42f.feedbackContinue") { model.advanceAfterFeedback(gate,explicit:true) }
                }
                button("慢听这句反馈 · 0.8 倍","p42f.feedbackSlow") { model.replayFeedback(slow:true) }
                adaptivePair {
                    button("词与实物","p42f.cards") { open(.cards) }
                    button("分段听","p42f.intensive") { open(.listen) }
                }
                button("自由探索","p42f.free") { model.stop("helpOpened"); model.exploring = true }
            }
        }.id(gate.completedAttempt)
    }
    private var isWord:Bool { model.node?.group == "word" }
    private var voicePrompt:String { isWord ? "听单词" : "听 Sam 说" }
    private var playTitle:String {
        if model.playingEntry != "prompt" { return (model.state?.attempt.receiptCount ?? 0) > 0 ? "再听一次" : voicePrompt }
        switch model.playing { case "preparing","playing": return "停止"
        case "failed": return "重试播放"; case "paused","stopped": return "重新播放"
        default: return model.state?.attempt.receiptCount ?? 0 > 0 ? "再听一次" : voicePrompt }
    }
    private var playStatus:String {
        if model.playingEntry != "prompt" && model.playing != "stopped" { return "待播放" }
        switch model.playing { case "preparing": return "正在准备"; case "playing": return "正在播放"
        case "paused": return "已暂停"; case "failed": return "播放不可用"; case "stopped": return "已停止"; case "finished": return "已完整播放"
        default: return "待播放" }
    }
    private func open(_ p:Panel) {
        guard model.ready else { return }
        model.closeHelp()
        panelDetent = p == .cards ? .large : .medium
        if p == .listen { model.disclose("chunk",applies:true) { panel = p } }
        else { panel = p }
        if p == .help { model.fact("helpMenuOpened") }
    }
    @ViewBuilder private var helpMenu: some View {
        Text("需要多少提示，由你决定。").font(.subheadline)
        ForEach(["range","keyword","english","chinese","demo"],id:\.self) { kind in
            Button(["range":"看看范围","keyword":"看关键词","english":"看英文","chinese":"中文帮助","demo":"看动作示范"][kind] ?? "帮助") {
                guard model.ready else { return }
                panel = nil; model.requestHelp(kind)
            }.frame(maxWidth:.infinity,minHeight:44,alignment:.leading)
                .accessibilityIdentifier("p42f.help."+kind)
        }
    }
    @ViewBuilder private func adaptivePair<Content:View>(@ViewBuilder _ controls:()->Content) -> some View {
        ViewThatFits(in:.horizontal) { HStack { controls() }; VStack { controls() } }
    }
    private func button(_ text:String,_ id:String,_ action:@escaping ()->Void) -> some View {
        Button(action:action) { Text(text).font(.subheadline.weight(.semibold)).fixedSize(horizontal:false,vertical:true)
                .frame(maxWidth:.infinity,minHeight:44).padding(.horizontal,8)
                .background(P41LandingColors.mist,in:RoundedRectangle(cornerRadius:12)) }
            .buttonStyle(.plain).accessibilityIdentifier(id)
    }
    @ViewBuilder private func summary(_ c:P42FormalCourse,_ s:P42FormalState) -> some View {
        P42SummaryFacts(state:s)
        let acted = s.results.filter { $0.outcome != "skipped" && $0.outcome != "alreadyThere" }.count
        let skipped = s.results.filter { $0.outcome == "skipped" }.count
        let unchanged = s.results.count - acted - skipped
        Text("这次在 My Room").font(.title2.bold()).accessibilityIdentifier("p42f.summary")
        Text(s.results.isEmpty ? "本轮还没有已记录的操作。" : acted == s.results.count ? "本轮全部亲自做完了。" :
                (acted == 0 ? "本轮没有完成场景操作，跳过 \(skipped) 项。" : "亲自完成 \(acted) 项，跳过 \(skipped) 项。"))
        if unchanged > 0 { Text("有 \(unchanged) 条指令的物品已在正确位置，没有把未发生的移动计作练习。").font(.footnote) }
        ForEach(s.results,id:\.taskID) { result in
            if let t = c.allNodes.first(where:{$0.id == result.taskID}) {
                VStack(alignment:.leading,spacing:3) {
                    Text(actionLine(result,t,c)).font(.headline)
                    Text(t.instruction).font(.system(.subheadline,design:.serif))
                    if let zh = c.translations[t.audioID] { P42FeedbackLineTranslation(chinese:zh,onShown:{model.recordResultTranslation(task:t.id,attempt:result.attempt.id,clip:t.audioID)}) }
                    Text(resultDescription(result)).font(.footnote).accessibilityIdentifier("p42f.result."+t.id)
                    Button("听这句英文") { model.play(t.audioID,task:t.id,entry:"summary") }
                        .frame(minHeight:44).accessibilityIdentifier("p42f.recap."+t.id)
                    Button("慢听这句 · 0.8 倍") { model.play(t.audioID,task:t.id,entry:"summary",slow:true) }.frame(minHeight:44)
                }
            }
        }
        P42ReviewActions(course:c,model:model)
        Text(suggestion(s))
            .font(.subheadline)
        Divider()
        Toggle("显示成长记录",isOn:$showGrowth).accessibilityIdentifier("p42f.growthToggle")
        if showGrowth {
            if let g = model.growth {
                VStack(alignment:.leading,spacing:5) {
                    Text("练习足迹").font(.headline)
                    Text("本轮新增 \(g.sessionXP) XP").accessibilityIdentifier("p42f.xp.round")
                    Text("今日累计 \(g.todayXP) XP").accessibilityIdentifier("p42f.xp.day")
                    Text("历史累计 \(g.totalXP) XP").accessibilityIdentifier("p42f.xp.total")
                    Text("练习等级 \(g.practiceLevel)，不代表英语等级。")
                    if s.group == "extension" { Text("本轮扩展练习 \(g.extensionCount) 次，不重复计奖。") }
                    if g.sessionXP == 0 && s.group == "core" && s.results.contains(where:{ !["earlyAction","skipped","alreadyThere"].contains($0.outcome) }) { Text("今天已计过的任务，本次重练保留记录但不再加分。") }
                    ForEach(["firstFind","deskSetup","threeDays"],id:\.self) { b in
                        if g.badges.contains(b) {
                            Text((g.newBadges.contains(b) ? "本轮新解锁 · " : "已获得 · ") +
                                (["firstFind":"初次找对","deskSetup":"整理书桌","threeDays":"坚持练习"][b] ?? "练习足迹"))
                        }
                    }
                }.font(.footnote).accessibilityElement(children:.contain).accessibilityIdentifier("p42f.growth")
            } else { Text("成长记录暂不可用，已完成的学习仍然保留。").font(.footnote) }
        }
        Text("每日练习目标").font(.headline)
        ForEach(0...min(4,c.core.count),id:\.self) { n in
            Button { goal = n } label:{
                HStack { Text(n == 0 ? "关闭" : "\(n) 项"); Spacer(); if n == goal { Image(systemName:"checkmark") } }.frame(minHeight:44)
            }.accessibilityAddTraits(goal == n ? .isSelected : []).accessibilityIdentifier("p42f.goal."+String(n))
        }
        if goal > 0,let g = model.growth {
            Text("今天完成 \(g.dayNodeCount) 项，目标 \(goal) 项" + (g.dayNodeCount >= goal ? "（已达标）" : "。")).font(.subheadline)
        }
        if !c.practice.isEmpty { button("再练一会儿","p42f.practice") { model.startRound(group:"extension") } }
        button("重练四条指令","p42f.repractice") { model.startRound(group:"core") }
        button("回到上一页","p42f.exit") { dismiss() }
    }
    private func actionLine(_ r:P42FormalState.Result,_ t:P42FormalCourse.Node,_ c:P42FormalCourse) -> String {
        if r.outcome == "skipped" { return "跳过了这条指令" }
        if r.outcome == "alreadyThere" { return "物品已经在指定位置，没有再移动" }
        let name = c.item(t.target)?.label ?? "物品"
        if t.action == "place" {
            let dest = t.destination.flatMap { c.item($0)?.label } ?? "指定位置"
            return "你把" + name + "放到了" + dest + (t.relation == "under" ? "下面" : "上")
        }
        return (t.action == "pickup" ? "你拿起了" : "你找到了") + name
    }
    private func suggestion(_ s:P42FormalState) -> String {
        let a = s.results
        if a.contains(where:{$0.outcome == "skipped"}) { return "下次可以从一条跳过的指令听起。" }
        if a.contains(where:{$0.outcome == "visualOnly"}) { return "刚才有一条借助画面或文字完成。下次试试只听英文，再动手。" }
        if a.contains(where:{!$0.attempt.help.isEmpty}) { return "选刚才用过提示的那一句，收起文字再听一遍。" }
        if a.contains(where:{$0.attempt.slowHeard}) { return "选刚才慢听的那一句，准备好时试试原速。" }
        if a.contains(where:{$0.attempt.voluntaryReplay || $0.attempt.correctionReplay}) { return "把刚才重听过的指令放回房间里，再试一次。" }
        if a.contains(where:{$0.attempt.errors > 0 || $0.attempt.corrected}) { return "再看看刚才重新点选的位置，再试听一次。" }
        return "试着换个位置，听一条新的指令。"
    }
    private func resultDescription(_ r:P42FormalState.Result)->String {
        var parts:[String] = []
        if r.attempt.normalHeard { parts.append("原速听完") }
        if r.attempt.slowHeard { parts.append("慢速听完") }
        if r.attempt.voluntaryReplay { parts.append("主动重听") }
        if r.attempt.correctionReplay { parts.append("纠错后系统重播") }
        if r.attempt.corrected { parts.append("更正过误触") }
        let terms = ["english":"英文字幕","chinese":"中文帮助","range":"范围提示","keyword":"关键词","demo":"动作示范","card":"相关词卡","chunk":"分段精听","reading":"文字","explore":"探索里的相关物品"]
        let aids = r.attempt.help.sorted().compactMap { terms[$0] }
        if !aids.isEmpty { parts.append("看过" + aids.joined(separator:"、")) }
        if !r.attempt.permits.subtracting(r.attempt.help).isEmpty { parts.append("有提示展示情况未确认，不计首次独立完成") }
        if r.outcome == "skipped", r.attempt.receiptCount == 0 && !r.attempt.help.isEmpty { parts.append("仅查看提示，未完成听辨") }
        parts.append(["earlyAction":"提示还没播完时就操作了，不作完整听后判断","alreadyThere":"已经在这个位置，未计作新的操作","skipped":"已跳过","visualOnly":"借助画面或阅读完成，不作听辨结论","assisted":"在提示后完成","afterDemo":"看完示范后亲自完成","afterRetry":"再试后完成","afterReplay":"重听后完成","corrected":"更正后完成","slow":"慢听后完成","independentFirst":"首次独立完成"][r.outcome] ?? "记录待核对")
        return parts.joined(separator:"；")+"。"
    }
}

/// A translation is scoped to one utterance; changing the row/question creates a fresh closed disclosure.
private struct P42FeedbackLineTranslation: View {
    let chinese:String
    var onReveal: () -> Void = {}
    var onShown: () -> Void = {}
    @State private var showing = false
    var body: some View {
        VStack(alignment:.leading) {
            Button(showing ? "收起译文" : "译") { if !showing { onReveal() }; showing.toggle() }.frame(minHeight:44)
            if showing { Text(chinese).font(.subheadline).onAppear(perform:onShown) }
        }
    }
}
