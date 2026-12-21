import SwiftUI

extension P42LabView {
    @ViewBuilder func sheetContents(_ item: P42Sheet) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text("FIELD NOTES     /     MY ROOM").font(.caption.bold()).tracking(1.2).foregroundStyle(P41Ink.brass)
                switch item {
                case .help:
                    Text("你想怎样再试一次？").font(.title2.bold())
                    Text("打开这里不会揭示答案。只记录你实际使用的帮助。").font(.callout)
                    ForEach(3...7, id: \.self) { level in
                        button(helpTitle(level), "chevron.right", "p42.hint.\(level)") { showHint(level) }
                    }
                case .panel: closeListening
                case .words:
                    Text("挑一个想听的词").font(.title2.bold())
                    Text("这些词来自整个房间，不代表题目答案。").font(.callout)
                    ForEach(RoomObject.allCases) { object in
                        button(wordName(object), "text.bubble", "p42.choose." + object.rawValue) { showWord(object) }
                    }
                case .card:
                    Group {
                        if cardPresented && cardScope == scope {
                            wordCard
                        } else {
                            Text(session.failure ?? "正在打开单词学习卡。").font(.callout)
                        }
                    }.onAppear {
                        guard cardScope == scope, !cardPresented else { return }
                        cardPresented = session.recordWordPresented(chosen)
                    }
                case .ledger: ledger
                }
            }.frame(maxWidth: .infinity, alignment: .leading).padding(22)
        }
        .foregroundStyle(P41Ink.ink).background(P41LandingColors.paper)
        .navigationTitle(item == .panel ? "精听面板" : item == .card ? "单词学习卡" : item == .ledger ? "原型记录" : "学习工具")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .confirmationAction) {
            Button("关闭") { sheet = nil }.accessibilityIdentifier("p42.closeSheet")
        } }
    }
    func helpTitle(_ level: Int) -> String {
        switch level {
        case 3: "缩小观察范围"
        case 4: "看一个关键词"
        case 5: "显示本题英文字幕"
        case 6: "查看中文意思"
        default: "看 Sam 示范，然后自己试"
        }
    }
    func wordName(_ o: RoomObject) -> String { switch o { case .cup: "杯子"; case .book: "书"; case .desk: "书桌" } }
    var closeListening: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("一句一句，慢慢听。").font(.title2.bold())
            Text("默认不显示题干。精听不替代本题的完整播放，也不会自动提交答案。").font(.callout)
            if part == 0 {
                button("打开本题精听内容", "text.quote", "p42.panel.reveal") {
                    session.requestHint(5)
                    if session.failure == nil, session.recordHintPresented(5) { part = 1 }
                }
            } else {
                let split = model.node == .placeBook
                let pieces = split ? [model.node.request, "Put the book", "On the desk."] : [model.node.request]
                Text(pieces[min(part - 1, pieces.count - 1)]).font(.title3.weight(.medium))
                ForEach(Array(pieces.enumerated()), id: \.offset) { i, line in
                    button(i == 0 ? "听整句" : (i == 1 ? "分段示范 · Put the book（设备语音）" : "分段示范 · On the desk"),
                           "speaker.wave.2", "p42.part.\(i)") {
                        part = i + 1; sound.preview(line, in: session)
                    }
                }
                button(sound.looping ? "停止循环" : "间隔循环当前内容",
                       sound.looping ? "stop.fill" : "repeat", "p42.panel.loop") {
                    if sound.looping { sound.silence(session) }
                    else { sound.preview(pieces[min(part - 1, pieces.count - 1)], in: session, repeating: true) }
                }
                Text("分段示范不是原句切片。关闭面板、切换内容或断开耳机，会停止播放。").font(.footnote)
                if sound.status == "failed" { Text("当前音频不可用；可以阅读或切回整句。").font(.callout) }
            }
        }
    }
    var wordCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(chosen.rawValue).font(.custom("Georgia", size: 38, relativeTo: .largeTitle)).accessibilityIdentifier("p42.card.word")
            Text(chosen == .book ? "a blue book" : chosen == .desk ? "at the desk" : "a cup of water")
                .font(.title3)
            button("听整词", "speaker.wave.2", "p42.card.play") { sound.preview(chosen.rawValue, in: session) }
            DisclosureGroup("中文帮助") { Text(wordName(chosen)).frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 8) }
            DisclosureGroup("拼读与国际音标") {
                Text(chosen == .cup ? "/kʌp/   c /k/ · u /ʌ/ · p /p/" :
                     chosen == .book ? "/bʊk/   在 book 这个词中，oo 读 /ʊ/。" : "/dɛsk/   d /d/ · e /ɛ/ · sk /sk/")
                    .padding(.vertical, 8)
            }
            if sound.status == "failed" { Text("设备音频不可用，可以继续阅读。").font(.callout) }
            Text("不打开麦克风，不做发音诊断。").font(.footnote).foregroundStyle(P41LandingColors.quiet)
        }
    }
    var resultsView: some View {
        let currentEvents = model.events.filter { $0.session == model.session }
        let ids = Set(currentEvents.map(\.id))
        let results = model.results.filter { ids.contains($0.id) }
        let summary = P42Rewards.summary(results: model.results, day: P42Rewards.localDay(at: Date(), timeZone: .current), goal: goal)
        return VStack(alignment: .leading, spacing: 14) {
            sam("Sam · 本轮小结", results.isEmpty ? "这次没有完成任务。下次可以从听第一句开始。" : "看看刚刚是怎样完成这两步的。这里记录本次练习，不评定英语水平。")
            ForEach([P42Node.findBook, .placeBook], id: \.self) { node in
                let result = results.first(where: { $0.node == node })
                Text((node == .findBook ? "听音找物" : "移动物品") + " · " + resultName(result?.assessment))
                    .accessibilityValue(result?.assessment.rawValue ?? "skipped")
                    .accessibilityIdentifier("p42.result." + node.code)
            }
            Toggle("显示原型练习奖励", isOn: $showingRewards)
            if showingRewards {
                Text("练习 XP \(summary.totalXP) · 今日 \(summary.dayNodeCount) 个不同任务")
                    .font(.headline).accessibilityValue("XP \(summary.totalXP) · \(summary.dayNodeCount)")
                    .accessibilityIdentifier("p42.summary")
                Text("练习等级 Lv.\(summary.practiceLevel) · 今日 +\(summary.dayXP) XP").font(.subheadline)
                Picker("每日目标", selection: $goal) {
                    Text("关闭").tag(P42Goal.off); Text("1 项").tag(P42Goal.one); Text("2 项").tag(P42Goal.two)
                }.pickerStyle(.segmented)
                if goal != .off {
                    Text(summary.goalMet ? "今天的练习目标已完成。" : "今天已完成 \(summary.dayNodeCount) / \(goal.rawValue) 项。此原型仅有两个不同任务。")
                        .font(.footnote)
                }
                if !summary.badges.isEmpty {
                    Text("练习徽章 · " + summary.badges.sorted { $0.rawValue < $1.rawValue }.map(\.title).joined(separator: "、"))
                        .font(.subheadline)
                }
            }
            button("再练这一段", "arrow.counterclockwise", "p42.restart", prominent: true) {
                quiet(); session.restartPractice(); clearVisuals()
            }
        }
    }
    func resultName(_ value: P42Assessment?) -> String {
        switch value {
        case .independentFirst: "首次听完就做对了"
        case .afterRetry: "重试后完成"
        case .assisted: "使用帮助后完成"
        case .afterDemo: "看过示范后亲手完成"
        case .visualOnly: "通过文字或演示练习，未取得完整听音证据"
        case .evidenceUnknown: "已完成操作；旧记录未注明过程"
        case nil: "已跳过，不计完成"
        }
    }
    var ledger: some View {
        let items = model.events.filter { $0.session == model.session }
        return VStack(alignment: .leading, spacing: 10) {
            Text("原型操作记录").font(.title2.bold())
            Text("仅本地测试数据。显示最近 30 条，本轮共 \(items.count) 条。").font(.footnote)
            ForEach(Array(items.suffix(30).reversed())) { event in
                HStack { Text(event.node.code); Text(verbatim: event.outcome); Spacer(); Text(event.occurredAt, style: .time) }
                    .font(.caption).padding(.vertical, 3)
            }
        }
    }
}
