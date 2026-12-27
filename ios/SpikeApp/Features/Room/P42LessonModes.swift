import SwiftUI
import StudioDomain

@MainActor extension P42ListeningModel {
    func changeDeck(_ destination:String, ids:[String] = [], restart:Bool = false, stillRequested:@escaping ()->Bool = {true},entryOrigin:P42EntryOrigin = .picker,expectedLease:P42EntryLease?=nil) {
        guard stillRequested(),mounted,visible,ready,expectedLease == nil || expectedLease == entryLease,let c=course,let old=state else{return}
        let lease = presentation
        stop("modeChanged")
        submit(entryOrigin:entryOrigin,{ s, facts in
            guard stillRequested(), self.mounted, self.visible, self.presentation == lease,
                  s.session == old.session, s.attempt.id == old.attempt.id else { return }
            if s.switchMode(destination,course:c,ids:ids,restart:restart), let item=s.node(c) {
                if let context=s.attempt.previewContext { facts.append(.init(attemptID:s.attempt.id,taskID:item.id,kind:"practiceEntry",detail:context)) }
                if let changed=s.layoutPresetNotice, old.bookmarks?[destination] == nil || restart {
                    facts.append(.init(attemptID:s.attempt.id,taskID:item.id,kind:"practiceLayoutChanged",detail:changed))
                }
            }
        }, after:{
            self.notice = "已保留练习位置。准备好时再播放。"
        })
    }
    func reviewMark(_ id:String, remove:Bool = false, after:@escaping ()->Void = {}) {
        guard let current = state, course?.allNodes.contains(where:{$0.id == id}) == true else { return }
        submit({ s,f in
            guard current.session == s.session else { return }
            let aid = current.results.last(where:{ $0.taskID == id })?.attempt.id ?? current.attempt.id
            f.append(.init(attemptID:aid,taskID:id,kind:remove ? "reviewRemoved":"reviewMarked"))
        },after:after)
    }
}

@MainActor struct P42LessonModes: View {
    let course:P42FormalCourse
    @ObservedObject var model:P42ListeningModel
    @Environment(\.p42RequestPracticeHome) private var requestHome
    @State private var randomTask:Task<Void,Never>?
    @State private var expanded = false
    @State private var review = false
    @State private var error:String?
    var body: some View {
        VStack(alignment:.leading,spacing:8) {
            if model.state?.layoutPresetNotice != nil {
                Text("本题使用新的练习起点，移动之前请先看一眼房间。").font(.footnote).accessibilityIdentifier("p42f.presetNotice")
            }
            StudioGatedButton {
                invalidateRandom()
                if !expanded { model.stop(model.hasPausedLine ? "helpOpened" : "modeMenu") }
                expanded.toggle()
            } label:{ Label("本轮练习工具",systemImage:"ear").frame(minHeight:44) }
                .accessibilityIdentifier("p42f.modes")
            if model.state?.group == "card", let parent = model.state?.parentMode {
                StudioGatedButton("返回原来的练习") { choose(parent) }.accessibilityIdentifier("p42f.card.return")
            } else if expanded {
                StudioGatedButton("听单词，点物品") { choose("words") }.accessibilityIdentifier("p42f.mode.words").disabled(model.pickerEntry.isOpening)
                StudioGatedButton("听句子，做动作") { choose("core") }.accessibilityIdentifier("p42f.mode.core").disabled(model.pickerEntry.isOpening)
                StudioGatedButton("随机挑战") { beginRandom() }.accessibilityIdentifier("p42f.mode.random")
                    .disabled(model.pickerEntry.isOpening)
                StudioGatedButton("再练一练") {
                    invalidateRandom();model.stop(model.hasPausedLine ? "helpOpened" : "openReview"); review = true
                }.accessibilityIdentifier("p42f.mode.review").disabled(model.pickerEntry.isOpening)
                if let t = model.node { StudioGatedButton("把这题留到下次") { model.reviewMark(t.id) } }
                if let error { Text(error).font(.footnote) }
            }
            if model.pickerEntry.isOpening {ProgressView("正在核对已练任务…")}
            if model.pickerEntry == .interrupted {
                Text(P42EntryPhase.interruptedMessage).font(.footnote)
                StudioGatedButton("重试随机挑战"){expanded=true;beginRandom()}.accessibilityIdentifier("p42h.retryRandom")
            }
        }.buttonStyle(.bordered)
        .onDisappear {invalidateRandom()}
        .onChange(of:model.pickerEntry) { _,new in
            switch new {
            case .result(.ready):expanded=false;error=nil
            case .result(.unavailable(let message)),.result(.confirmReplace(let message)):error=message
            default:break
            }
        }
        .sheet(isPresented:$review) {
            NavigationStack {
                ScrollView { P42ReviewActions(course:course,model:model,close:{review=false;expanded=false}).padding() }
                    .protectedCourseAssistant("再练一练",pause:{model.stop("assistant")}).navigationTitle("再练一练").toolbar {
                        ToolbarItem(placement:.topBarLeading) {
                            Button("首页") {invalidateRandom();review=false;requestHome()}
                                .frame(minWidth:44,minHeight:44).accessibilityIdentifier("p42h.review.home")
                        }
                        ToolbarItem(placement:.confirmationAction) { Button("关闭") { review=false }.accessibilityIdentifier("p42h.review.close") }
                    }
            }
        }
    }
    private func invalidateRandom() {
        randomTask?.cancel();randomTask=nil
        model.cancelEntry(.picker)
    }
    private func beginRandom() {
        guard !model.pickerEntry.isOpening,model.mounted,model.visible,model.ready else{return}
        randomTask?.cancel();error=nil
        let lease=model.entryLease
        randomTask=Task { @MainActor in
            guard !Task.isCancelled,expanded,!review,model.entryLease==lease else{return}
            await model.openEntry(.random,origin:.picker,expectedLease:lease)
        }
    }
    private func choose(_ group:String,_ ids:[String] = []) {
        invalidateRandom();model.pickerEntry = .waiting;model.changeDeck(group,ids:ids); expanded=false; error=nil
    }
}

enum P42ReviewReason {
    // “assisted” groups confirmed help and slow-only attempts; it does not
    // establish that this learner saw a hint.
    static func label(_ reason: String) -> String {
        switch reason {
        case "marked": return "主动标记"
        case "afterDemo": return "示范后操作"
        case "correctedError": return "更正后完成"
        case "assisted": return "建议再独立试一次"
        case "repeatedReplay": return "多次主动重听"
        default: return "依据以前的练习"
        }
    }
}

@MainActor struct P42ReviewActions: View {
    let course:P42FormalCourse
    @ObservedObject var model:P42ListeningModel
    var close:()->Void = {}
    @State private var items:[ListeningReviewItem] = []
    @State private var refresh = 0
    @Environment(\.p42Navigate) private var push
    private struct ReviewConsent {let ids:[String];let lease:P42EntryLease}
    @State private var pendingReview:ReviewConsent?
    @State private var status:String?
    var body: some View {
        VStack(alignment:.leading,spacing:9) {
            if model.node == nil, model.state?.group == "core",
               model.state?.results.contains(where:{ $0.taskID == "S05" && $0.outcome != "skipped" }) == true,
               let next = course.practice.first(where:{ $0.id == "X-cup-desk" }) {
                StudioGatedButton("换个物品：试着把杯子放上书桌") { model.changeDeck("card",ids:[next.id],restart:true);close() }
                    .accessibilityIdentifier("p42f.transfer.cup")
            }
            Text("待练项目").font(.headline)
            if let status { Text(status).font(.footnote) }
            else if items.isEmpty { Text("还没有待练项目。你可以主动把一题留到下次。").font(.footnote) }
            ForEach(items,id:\.taskID) { item in
                if let t = course.allNodes.first(where:{$0.id == item.taskID}) {
                    VStack(alignment:.leading) {
                        // During a live attempt the queue must not disclose a target.
                        Text(model.node == nil ? t.instruction : "待练项目 \((items.firstIndex(where:{$0.taskID == item.taskID}) ?? 0) + 1)")
                        Text(P42ReviewReason.label(item.reason)).font(.caption)
                        HStack {
                            StudioGatedButton("练这项") { openReview([t.id]) }
                            Spacer()
                            StudioGatedButton("移出待练") { model.reviewMark(t.id,remove:true) { refresh += 1 } }
                        }
                    }.accessibilityElement(children:.contain)
                }
            }
            if !items.isEmpty { StudioGatedButton("再练这几项") { openReview(items.map(\.taskID)) } }
            if model.node == nil {
                StudioGatedButton("自由探索房间") {model.stop("summaryExplore");close();push(.roomExploreSix)}
                    .accessibilityIdentifier("p42f.summary.explore")
            }
        }.alert("替换这组未完成的练习？",isPresented:Binding(get:{pendingReview != nil},set:{if !$0 {pendingReview=nil}}),presenting:pendingReview) { consent in
            Button("取消",role:.cancel){pendingReview=nil}
            Button("替换本组位置"){
                pendingReview=nil
                guard model.entryLease==consent.lease,model.ready,model.mounted,model.visible else{
                    status="练习位置或音频已变化，请重新选择待练项目。";return
                }
                model.changeDeck("review",ids:consent.ids,restart:true,expectedLease:consent.lease);close()
            }
        } message:{_ in Text("仅替换这组练习的当前位置，已完成记录保留。")}
        .onChange(of:model.entryLease){_,latest in
            if let consent=pendingReview,consent.lease != latest {
                pendingReview=nil;status="练习位置或音频已变化，请重新选择待练项目。"
            }
        }
        .task(id:"\(model.state?.session.uuidString ?? "")/\(model.state?.results.count ?? 0)/\(refresh)") {
            let session = model.state?.session
            do {
                let rows = try await model.workspace.listeningReviewQueue(validTaskIDs:Set(course.allNodes.map(\.id)))
                guard !Task.isCancelled, model.state?.session == session else { return }
                items = rows; status=nil
            } catch { if !Task.isCancelled { items=[];status="暂时无法读取待练清单，原始记录保留。" } }
        }
    }
    private func openReview(_ ids:[String]) {
        guard let s=model.state,!ids.isEmpty else{return}
        let old:P42FormalState? = s.group == "review" ? s : s.bookmarks?["review"].flatMap{try? JSONDecoder().decode(P42FormalState.self,from:$0)}
        let live=old.map{$0.node(course) != nil || $0.feedback != nil} ?? false
        if (s.group == "card" && (s.node(course) != nil || s.feedback != nil)) || (live && old?.order != ids) {pendingReview=ReviewConsent(ids:ids,lease:model.entryLease)}
        else {model.changeDeck("review",ids:ids,restart:!(live && old?.order == ids));close()}
    }

}

struct P42SummaryFacts: View {
    let state:P42FormalState
    var body: some View {
        let records = Dictionary(grouping:state.results,by:\.taskID).compactMap { $0.value.last }
        let independent = records.filter{$0.outcome == "independentFirst"}.count
        let assisted = records.filter {
            ["assisted", "visualOnly", "afterDemo"].contains($0.outcome) && !$0.attempt.help.isEmpty
        }.count
        let replayed = records.filter { $0.outcome == "afterReplay" && $0.attempt.voluntaryReplay }.count
        let slowed = records.filter { $0.outcome == "slow" && $0.attempt.receiptCount > 0 && $0.attempt.slowHeard }.count
        let supports = [(assisted, "提示后完成"), (replayed, "重听后完成"), (slowed, "慢听后完成")]
            .filter { $0.0 > 0 }.map { "\($0.1) \($0.0) 项" }
        let previewed = records.filter{$0.attempt.previewContext != nil && !["skipped","alreadyThere"].contains($0.outcome)}.count
        let early = records.filter{$0.outcome == "earlyAction"}.count
        let corrected = records.filter{["afterRetry","corrected"].contains($0.outcome)}.count
        VStack(alignment:.leading,spacing:4) {
            Text("本轮记录 \(records.count) 项，首次独立完成 \(independent) 项。")
            if !supports.isEmpty { Text(supports.joined(separator: " · ")) }
            if previewed > 0 { Text("其中 \(previewed) 项从词卡或待练清单进入。") }
            if early > 0 { Text("有 \(early) 项在听完前已操作。") }
            if corrected > 0 { Text("另有 \(corrected) 项经更正或重试后完成。") }
            if let seconds = state.engagedSeconds, seconds.isFinite, seconds >= 0, seconds <= 1_000_000 {
                Text("练习用时 \(Int(seconds)/60) 分 \(Int(seconds)%60) 秒。")
            }
        }.font(.footnote)
    }
}
