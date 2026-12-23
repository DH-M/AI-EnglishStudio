import SwiftUI
import StudioDomain
import AVFoundation

struct P42RoomHomeButton:View {
    var beforeHome:()->Void = {}
    @Environment(\.p42GoHome) private var home
    var body:some View {Button { beforeHome();home() } label:{ Label("首页",systemImage:"house").frame(minWidth:44,minHeight:44) }.accessibilityIdentifier("p42h.home")}
}

@MainActor struct P42ListeningMenu:View {
    let workspace:StudioWorkspace
    var body:some View {
        List {
            Section("选择一段练习") {
                item("听单词，点物品", "六个物品 · Kristin",.roomPractice(.words),"words")
                item("听句子，做动作","四条核心指令 · Sam",.roomPractice(.core),"core")
                item("分段重练","十六项拓展练习，可中途返回",.roomPractice(.extensions),"extensions")
                item("随机挑战","只使用已练过的指令",.roomPractice(.random),"random")
            }
            Section("留到下次") {
                item("待练清单","主动标记与有依据的建议",.listeningQueue,"queue")
                item("听力记录","看上次做过什么",.listeningRecords,"records")
                item("练习偏好","每日目标与可选成长",.listeningPreferences,"preferences")
            }
        }.scrollContentBackground(.hidden).background(P41LandingColors.paper)
            .navigationTitle("听力菜单").navigationBarTitleDisplayMode(.inline)
            .toolbar{ToolbarItem(placement:.topBarTrailing){P42RoomHomeButton()}}
    }
    private func item(_ title:String,_ detail:String,_ route:StudioRoute,_ id:String)->some View {
        NavigationLink(value:route) {VStack(alignment:.leading,spacing:3) {Text(title).font(.headline);Text(detail).font(.footnote).foregroundStyle(.secondary)}
            .fixedSize(horizontal:false,vertical:true).frame(minHeight:48)}.accessibilityIdentifier("p42h.menu."+id)
    }
}

struct P42ListeningPreferences:View {
    @AppStorage("p42.formal.goal.v1") private var goal=2
    @AppStorage("p42.formal.showGrowth.v1") private var growth=true
    var body:some View {
        Form {
            Toggle("显示成长记录",isOn:$growth).accessibilityIdentifier("p42h.preferences.growth")
            Picker("每日目标",selection:$goal) {
                Text("关闭").tag(0)
                ForEach(1...4,id:\.self){n in Text("\(n) 项").tag(n)}
            }.pickerStyle(.inline)
            Text("目标只统计四条核心任务，不影响你能学什么。").font(.footnote)
        }.navigationTitle("练习偏好").navigationBarTitleDisplayMode(.inline)
            .toolbar{ToolbarItem(placement:.topBarTrailing){P42RoomHomeButton()}}
    }
}

/// This page reads the existing checkpoint and review projection. It never opens the
/// learner model, which has playback and interruption recovery side effects.
@MainActor struct P42ListeningHistory:View {
    let workspace:StudioWorkspace, queueOnly:Bool
    @Environment(\.p42Navigate) private var push
    @State private var course:P42FormalCourse?
    @State private var current:P42FormalState?
    @State private var revision=0
    @State private var review:[ListeningReviewItem]=[]
    @State private var loaded=false
    @State private var error:String?
    @State private var busy=false
    private var unfinished:Bool {
        guard let c=course,let s=current else{return false}
        return s.feedback != nil || s.node(c) != nil
    }
    var body:some View {
        List {
            if let error {
                Text(error)
                Button("重新读取"){Task{await refresh()}}
            } else if !loaded { ProgressView("正在读取本地记录…") }
            else if let c=course {
                if !queueOnly {
                    Section("上次的练习") {
                        if let s=current {
                            if unfinished {
                                NavigationLink(P42RoomRead.resume(s,c) ?? "继续上次练习",value:StudioRoute.roomListening)
                            } else {
                                NavigationLink("打开完整小结",value:StudioRoute.roomListening).accessibilityIdentifier("p42h.records.summary")
                            }
                            Text("已记录 \(s.results.count) 项操作或跳过；听过不等于掌握。").font(.footnote)
                            if !unfinished {
                                ForEach(s.results,id:\.attempt.id){r in
                                    if let t=c.allNodes.first(where:{$0.id==r.taskID}) {
                                        VStack(alignment:.leading) {Text(t.instruction);Text(r.outcome=="skipped" ? "跳过" : (r.outcome=="alreadyThere" ? "没有发生移动" : "已记录亲自操作")).font(.caption)}
                                    }
                                }
                            }
                        } else {
                            Text("还没有听力记录。").accessibilityIdentifier("p42h.records.empty")
                            NavigationLink("开始听句练习",value:StudioRoute.roomPractice(.core))
                        }
                    }
                    if let s=current,let parked=s.bookmarks,!parked.isEmpty {
                        Section("已保留的位置") {
                            ForEach(parked.keys.sorted(),id:\.self){group in
                                if let data=parked[group],let old=try? JSONDecoder().decode(P42FormalState.self,from:data),
                                   let other=try? old.upgraded(to:c),other.valid(for:c) {
                                    if other.node(c) == nil,other.feedback == nil {
                                        NavigationLink(P42RoomRead.group(group)+" · 查看已保存小结",value:StudioRoute.archivedRecap(group,other.session))
                                            .accessibilityIdentifier("p42h.records.parked."+group)
                                    } else if let recovery=P42RoomRead.parkedRecovery(group,in:s,course:c) {
                                        NavigationLink(recovery.title,value:recovery.route).accessibilityIdentifier("p42h.records.resume."+group)
                                    } else {
                                        Text(P42RoomRead.group(group)+" · 已记录 \(other.results.count) 项")
                                    }
                                }
                            }
                        }
                    }
                }
                Section("待练清单") {
                    if review.isEmpty {
                        Text("目前没有待练项目。你可以在听力练习里把一题留到下次。").font(.footnote)
                        if queueOnly {NavigationLink("开始听句练习",value:StudioRoute.roomPractice(.core))}
                    }
                    ForEach(Array(review.enumerated()),id:\.element.taskID){ index,row in
                        let t=c.allNodes.first(where:{$0.id==row.taskID})
                        VStack(alignment:.leading,spacing:3) {
                            Text((current.flatMap {P42RoomRead.recovery($0,c)} != nil) ? "待练第 \(index+1) 项" : (t?.instruction ?? "待练项目"))
                            Text(["marked":"主动标记","afterDemo":"示范后操作","correctedError":"更正后完成","assisted":"用过提示","repeatedReplay":"多次主动重听"][row.reason] ?? "依据以前的练习").font(.caption)
                            HStack {
                                Button("练这项"){start([row.taskID])}.frame(minWidth:44,minHeight:44)
                                Spacer()
                                Button("移出清单"){Task{await remove(row.taskID)}}.frame(minWidth:44,minHeight:44)
                            }.buttonStyle(.borderless)
                        }
                    }
                    if !review.isEmpty {Button("再练这几项"){start(review.map(\.taskID))}}
                }
            }
        }.disabled(busy)
            .navigationTitle(queueOnly ? "待练清单" : "听力记录").navigationBarTitleDisplayMode(.inline)
            .toolbar{ToolbarItem(placement:.topBarTrailing){P42RoomHomeButton()}}
            .task{await refresh()}
    }
    private func start(_ ids:[String]) {guard !ids.isEmpty else{return};push(.roomPractice(.review(ids)))}
    private func refresh() async {
        error=nil; loaded=false
        do {
            let c=try P42FormalCourse.load()
            let ck=try await workspace.listeningLoad()
            let s=try ck.map{try P42RoomRead.snapshot($0.payload,session:$0.sessionID,version:$0.courseVersion,course:c)}
            let rows=try await workspace.listeningReviewQueue(validTaskIDs:Set(c.allNodes.map(\.id)))
            guard !Task.isCancelled else{return}
            course=c;current=s;revision=ck?.revision ?? 0;review=rows;loaded=true
        } catch {if !Task.isCancelled {self.error="读取失败，原有学习记录未修改。"}}
    }
    private func remove(_ taskID:String) async {
        guard !busy,var s=current else{return};busy=true
        do {
            let fact=ListeningFact(attemptID:UUID(),taskID:taskID,kind:"reviewRemoved")
            let events=[s.consumeInterruptedPlayback(reason:"historyRemove"),fact].compactMap{$0}
            _=try await workspace.listeningSave(expected:revision,sessionID:s.session,courseVersion:s.courseVersion,
                                                payload:try JSONEncoder().encode(s),facts:events)
            await refresh()
        } catch {self.error="未确认移除。请重新读取现有清单再试，历史记录不会删除。"}
        busy=false
    }
}
/// Read a retained, finished session without replacing the current task or cashing its rewards again.
@MainActor struct P42ArchivedRecap:View {
    let workspace:StudioWorkspace,group:String,session:UUID
    @State private var state:P42FormalState?
    @State private var course:P42FormalCourse?
    @State private var message:String?
    @StateObject private var voice=CourseVoice()
    @State private var slow=false
    @Environment(\.scenePhase) private var phase
    var body:some View {
        ScrollView {
            VStack(alignment:.leading,spacing:12) {
                if let s=state,let c=course {
                    Text("上次的"+P42RoomRead.group(group)).font(.title3.bold())
                    P42SummaryFacts(state:s)
                    Text("独立重听，不改变原小结或正在进行的练习。").font(.footnote)
                    Toggle("慢听 · 0.8 倍",isOn:$slow).onChange(of:slow){_,_ in voice.stop()}
                    ForEach(s.results,id:\.attempt.id) { r in
                        if let t=c.allNodes.first(where:{$0.id==r.taskID}) {
                            VStack(alignment:.leading,spacing:3) {
                                Text(t.instruction)
                                Text(["skipped":"跳过","alreadyThere":"位置未变","earlyAction":"听完前操作","independentFirst":"首次无提示完成","corrected":"更正后完成","afterDemo":"示范后完成","assisted":"借助提示完成","visualOnly":"参考文字或画面","afterRetry":"重试后完成","slow":"慢听后完成","afterReplay":"重听后完成"][r.outcome] ?? "保留原记录").font(.caption)
                                if let clip=c.clip(t.audioID) { Button("重听这句") {
                                    _=voice.playLine(clip.text,accent:"en-US",clip:c.bytes(for:clip),rate:slow ? 0.8 : 1,onFinished:nil,onFailure:nil)
                                }.frame(minWidth:44,minHeight:44) }
                                P42LineTranslation(course:c,audioID:t.audioID)
                            }
                        }
                    }
                } else if let message { Text(message) } else { ProgressView() }
            }.padding().frame(maxWidth:540,alignment:.leading)
        }.navigationTitle("已保存的小结").navigationBarTitleDisplayMode(.inline)
        .toolbar{ToolbarItem(placement:.topBarTrailing){P42RoomHomeButton(beforeHome:{voice.stop()})}}
        .task {
            do {
                let c=try P42FormalCourse.load()
                guard let raw=try await workspace.listeningLoad() else {throw P42FormalCourse.Issue.unsupported}
                let now=try P42RoomRead.snapshot(raw.payload,session:raw.sessionID,version:raw.courseVersion,course:c)
                let saved:P42FormalState
                if now.session==session {saved=now} else {
                    guard let d=now.bookmarks?[group] else {throw P42FormalCourse.Issue.unsupported}
                    saved=try JSONDecoder().decode(P42FormalState.self,from:d).upgraded(to:c)
                }
                guard saved.session==session,saved.group==group,saved.valid(for:c),saved.node(c)==nil,saved.feedback==nil else {throw P42FormalCourse.Issue.unsupported}
                course=c;state=saved
            } catch {message="这份小结暂时不可用，未修改正在进行的练习。"}
        }
        .onDisappear{voice.stop()}.onChange(of:phase){_,p in if p != .active {voice.stop()}}
        .onReceive(NotificationCenter.default.publisher(for:AVAudioSession.interruptionNotification)){_ in voice.stop()}
        .onReceive(NotificationCenter.default.publisher(for:AVAudioSession.routeChangeNotification)){ n in
            if let raw=n.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt,
               AVAudioSession.RouteChangeReason(rawValue:raw) == .oldDeviceUnavailable {voice.stop()}
        }
    }
}
