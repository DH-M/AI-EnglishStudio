import SwiftUI

@MainActor struct P42ReturnSurface:View {
    @ObservedObject var model:P42ListeningModel
    @Environment(\.p42Navigate) private var push
    @State private var message:String?
    @State private var consent:Consent?
    private struct Consent:Identifiable { let id=UUID();let revision:Int,session:UUID,why:String }
    var body:some View {
        VStack(alignment:.leading,spacing:12) {
            switch model.returnSync.phase {
            case .needed,.checking:
                ProgressView("正在核对已保存的练习…")
            case .blocked:
                Text(model.returnSync.note ?? "练习已有变化。").font(.headline)
                Button("重新核对已保存的位置"){ model.checkReturnIfNeeded(retry:true) }
                    .accessibilityIdentifier("p42r3.recheck")
            case .changed:
                Text("另一处练习已更新。当前显示的是最新保存的位置，尚未播放或切换。")
                Button("查看当前保存的练习"){model.showRevalidatedCurrent()}
                    .accessibilityIdentifier("p42r3.showCurrent")
            case .recap:
                if let old=model.returnSync.anchor, let c=model.course {
                    Text("原来的"+P42RoomRead.group(old.group)+"小结").font(.title2.bold())
                        .accessibilityIdentifier("p42r3.originSummary")
                    Text("小结只读。现在保存的是另一组练习，不会因此重新计分。").font(.footnote)
                    P42SummaryFacts(state:old)
                    Text("亲自完成的操作、跳过或提前操作按原来这轮列出。").font(.caption)
                    ForEach(old.results,id:\.attempt.id){ result in
                        if let t=c.allNodes.first(where:{$0.id==result.taskID}) {
                            Text(t.instruction)
                            Text(["skipped":"已跳过","alreadyThere":"位置未变","earlyAction":"提前操作，不能判断听懂",
                                  "independentFirst":"首次无提示完成","visualOnly":"参考文字或画面完成",
                                  "afterDemo":"示范后完成","assisted":"借助提示完成","afterReplay":"重听后完成",
                                  "slow":"慢听后完成","afterRetry":"重试后完成","corrected":"更正后完成"][result.outcome] ?? "原操作已记录")
                                .font(.caption)
                        }
                    }
                    if model.returnSync.archived {
                        Button("查看完整小结与重听"){push(.archivedRecap(old.group,old.session))}
                            .accessibilityIdentifier("p42r3.fullSummary")
                    } else {Text("以上为离开时保存的小结。当前书签已指向其他练习。").font(.footnote)}
                    if model.recapCommittedSession != nil {
                        Text("这次切换已经保存，请查看当前保存的练习，不需要再执行一次。").font(.footnote)
                    } else if model.recapEntry == .interrupted {
                        Text(P42EntryPhase.interruptedMessage).font(.footnote)
                    }
                    if model.recapCommittedSession == nil {
                        Button("再练原来这组"){run(revision:model.revision,id:old.session,replace:false)}
                            .accessibilityIdentifier("p42r3.repeatOrigin")
                    }
                    Button("查看当前保存的练习"){model.showRevalidatedCurrent()}
                        .accessibilityIdentifier("p42r3.showCurrent")
                }
            case .idle: EmptyView()
            }
            if let message {Text(message).font(.footnote)}
        }.frame(maxWidth:.infinity,alignment:.leading)
        .buttonStyle(.bordered).disabled(model.recapEntry.isOpening || model.busy)
        .onChange(of:model.recapEntry) { _,new in
            if new == .interrupted {consent=nil;message=nil}
        }
        .alert(item:$consent){ value in
            Alert(title:Text("要替换未结束的位置吗？"),message:Text(value.why),
                  primaryButton:.default(Text("确认重新练习")){run(revision:value.revision,id:value.session,replace:true)},
                  secondaryButton:.cancel(Text("保留当前练习")){model.recapEntry = .waiting})
        }
    }
    private func run(revision:Int,id:UUID,replace:Bool){
        guard !model.recapEntry.isOpening else{return}
        if replace {
            guard case .result(.confirmReplace) = model.recapEntry else{return}
        }
        if model.recapCommittedSession != nil {return}
        message=nil
        let lease=model.entryLease
        Task { @MainActor in
            guard model.entryLease==lease,!Task.isCancelled else{return}
            let outcome=await model.runEntry(.recap,expectedLease:lease) { live in
                await model.restartReturnedSummary(expected:revision,anchorID:id,replace:replace,stillRequested:live)
            }
            guard let outcome,model.mounted,model.visible,model.recapEntry == .result(outcome) else{return}
            switch outcome {
            case .ready: break
            case .confirmReplace(let why):consent=Consent(revision:revision,session:id,why:why)
            case .unavailable(let why):message=why
            }
        }
    }
}
