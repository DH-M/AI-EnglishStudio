import SwiftUI

extension P42LabView {
    @ViewBuilder func sheetContents(_ item: P42Sheet) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                switch item {
                case .help: helpMenu
                case .panel: closeListening
                case .words:
                    Text("挑一个想听的词").font(.title2.bold())
                    Text("这些词来自整个房间，不代表当前题目的答案。").font(.callout)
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
                case .settings: prototypeSettings
                }
            }.frame(maxWidth: 520, alignment: .leading).frame(maxWidth: .infinity).padding(17)
        }
        .id(item)
        .foregroundStyle(P41Ink.ink).background(P41LandingColors.paper)
        .navigationTitle(sheetTitle(item))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if item == .panel || item == .words || (item == .card && !model.exploring) {
                ToolbarItem(placement: .cancellationAction) {
                    Button("上一级") {
                        sound.silence(session); part = 0
                        sheet = item == .card ? .words : .help
                    }.accessibilityIdentifier("p42.helpBack")
                }
            }
            ToolbarItem(placement: .confirmationAction) {
                Button("关闭") { sound.silence(session); sheet = nil }.accessibilityIdentifier("p42.closeSheet")
            }
        }
    }

    func sheetTitle(_ item: P42Sheet) -> String {
        switch item {
        case .help: return "没听懂"
        case .panel: return "分段精听"
        case .words, .card: return "单词卡"
        case .settings: return "听音原型设置"
        }
    }

    var helpMenu: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("想怎么再试一次？").font(.title2.bold())
            Text("打开这里不会显示答案，也不会扣分。").font(.callout)
            helpHeading("先听")
            helpPair(
                button("慢一点", "tortoise", "p42.help.slow") {
                    quiet()
                    shouldPlaySlowAfterHelp = true
                    sheet = nil
                }.disabled(paused || session.failure != nil),
                button("分段精听", "waveform", "p42.panel") { sheet = .panel }
            )
            helpHeading("看线索")
            helpPair(
                button("范围提示", "viewfinder", "p42.hint.3") { showHint(3) },
                button("一个关键词", "text.magnifyingglass", "p42.hint.4") { showHint(4) }
            )
            helpHeading("需要更多（可能显示答案）")
            helpPair(
                button("英文字幕", "captions.bubble", "p42.hint.5") { showHint(5) },
                button("中文意思", "character.bubble", "p42.hint.6") { showHint(6) }
            )
            helpPair(
                button("看 Sam 示范", "play.rectangle", "p42.hint.7") { showHint(7) },
                button("单词卡", "text.book.closed", "p42.word") { sheet = .words }
            )
        }
    }
    func helpHeading(_ text: String) -> some View {
        Text(text).font(.caption.weight(.semibold)).foregroundStyle(P41Ink.brass)
            .accessibilityAddTraits(.isHeader)
    }
    @ViewBuilder func helpPair<L: View, R: View>(_ first: L, _ second: R) -> some View {
        if textSize.isAccessibilitySize { VStack(spacing: 6) { first; second } }
        else { HStack(spacing: 7) { first; second } }
    }

    var prototypeSettings: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("这些偏好只用于两步听音原型。").font(.callout)
            VStack(alignment: .leading, spacing: 6) {
                Text("每日目标").font(.headline).accessibilityAddTraits(.isHeader)
                goalChoice(.off, title: "关闭")
                goalChoice(.one, title: "1 项")
                goalChoice(.two, title: "2 项")
            }.accessibilityElement(children: .contain).accessibilityIdentifier("p42.goal")
                .assistantAvoid12()
            // Keep one native, labeled Switch. Its accessibility frame is the actual
            // control, not the wide row whose empty center need not change the switch.
            HStack(spacing: 8) {
                Text("显示练习奖励")
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .contentShape(Rectangle())
                    .onTapGesture { preferences.showsRewards.toggle() }
                    .accessibilityHidden(true)
                Toggle("显示练习奖励", isOn: $preferences.showsRewards)
                    .labelsHidden().toggleStyle(.switch).fixedSize()
                    .frame(minWidth: 52, minHeight: 44)
                    .accessibilityLabel("显示练习奖励")
                    .accessibilityIdentifier("p42.rewardVisibility")
            }.assistantAvoid12()
            Text("关闭目标不会隐藏奖励；隐藏奖励也不会停止记录练习或关闭目标。")
                .font(.footnote).foregroundStyle(P41LandingColors.quiet)
        }
    }

    private func goalChoice(_ goal: P42Goal, title: String) -> some View {
        let selected = preferences.goal == goal
        return Button {
            preferences.goal = goal
        } label: {
            HStack(spacing: 10) {
                Image(systemName: selected ? "largecircle.fill.circle" : "circle")
                    .foregroundStyle(P41Ink.green).accessibilityHidden(true)
                Text(title)
                Spacer()
            }
            .padding(.horizontal, 9).frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("p42.goal." + String(goal.rawValue))
    }

    func wordName(_ o: RoomObject) -> String {
        switch o { case .cup: "杯子"; case .book: "书"; case .desk: "书桌" }
    }
    var closeListening: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("把一句拆开听").font(.title2.bold())
            Text("打开精听内容会显示英文题干。精听不会替代本题完整播放，也不会自动提交答案。")
                .font(.callout)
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
                    button(i == 0 ? "听整句" : (i == 1 ? "分段示范 · Put the book" : "分段示范 · On the desk"),
                           "speaker.wave.2", "p42.part.\(i)") {
                        part = i + 1; sound.preview(line, in: session)
                    }
                }
                button(sound.looping ? "停止循环" : "间隔循环当前内容",
                       sound.looping ? "stop.fill" : "repeat", "p42.panel.loop") {
                    if sound.looping { sound.silence(session) }
                    else { sound.preview(pieces[min(part - 1, pieces.count - 1)], in: session, repeating: true) }
                }
                Text("分段是独立示范，不是原句切片。「Put the book」使用设备语音；设备语音不可用时可读文字或回到整句。")
                    .font(.footnote)
                previewPlaybackNote
            }
        }
    }

    @ViewBuilder var previewPlaybackNote: some View {
        if sound.status == "failed" {
            Text("当前音频不可用，可以继续阅读。").font(.callout)
                .accessibilityIdentifier("p42.previewSource")
        } else if let source = sound.previewSource {
            Text("示范来源：\(source)").font(.footnote)
                .accessibilityIdentifier("p42.previewSource")
        }
    }

    var wordCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(chosen.rawValue).font(.custom("Georgia", size: 36, relativeTo: .largeTitle))
                .accessibilityIdentifier("p42.card.word")
            if chosen == .desk {
                Text("on the desk").font(.title3)
                Text("房间里东西放在书桌上时，可以用 on the desk。at the desk 指在书桌旁或桌前，不是同一个意思。")
                    .font(.footnote)
            } else {
                Text(chosen == .book ? "a blue book" : "a cup of water").font(.title3)
                Text("上面是延伸读法；播放键只播放整词。").font(.footnote)
            }
            button("听整词", "speaker.wave.2", "p42.card.play") { sound.preview(chosen.rawValue, in: session) }
            previewPlaybackNote
            DisclosureGroup("中文帮助") { Text(wordName(chosen)).frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 8) }
            DisclosureGroup("拼读与国际音标") {
                Text(chosen == .cup ? "/kʌp/   c /k/ · u /ʌ/ · p /p/" :
                     chosen == .book ? "/bʊk/   在 book 这个词中，oo 读 /ʊ/。" : "/dɛsk/   d /d/ · e /ɛ/ · s /s/ · k /k/")
                    .padding(.vertical, 8)
            }
            Text("不开麦，不做发音评分。").font(.footnote).foregroundStyle(P41LandingColors.quiet)
        }
    }

    var resultsView: some View {
        let currentEvents = model.events.filter { $0.session == model.session }
        let ids = Set(currentEvents.map(\.id))
        let results = model.results.filter { ids.contains($0.id) }
        let summary = P42Rewards.summary(results: model.results, day: P42Rewards.localDay(at: Date(), timeZone: .current),
                                         goal: preferences.goal, sessionResultIDs: ids)
        return VStack(alignment: .leading, spacing: 10) {
            progressBadge
            if !results.isEmpty {
                P42RoomScene(focus: $focus, framing: .summary, placed: model.bookOnDesk,
                             demoOffset: 0, selected: nil, broad: false, acceptingInput: false, draggable: false,
                             tap: { _ in }, drop: { _ in }, background: {})
                    .clipShape(RoundedRectangle(cornerRadius: 12))
            }
            sam("Sam", summaryGreeting(results.count))
            ForEach([P42Node.findBook, .placeBook], id: \.self) { node in
                resultRow(node, result: results.first(where: { $0.node == node }), events: currentEvents)
            }
            if !results.isEmpty {
                VStack(alignment: .leading, spacing: 3) {
                    Text("可以再听一听").font(.caption.weight(.semibold)).foregroundStyle(P41Ink.brass)
                    Text(results.count == 1 ? "下一轮可以从尚未完成的那一步再试。" :
                        "想巩固这一轮？可以对照两句英语，再按自己的节奏重练。").font(.footnote)
                }
                .padding(10).frame(maxWidth: .infinity, alignment: .leading)
                .background(P41LandingColors.mist, in: RoundedRectangle(cornerRadius: 9))
            }
            if preferences.goal != .off {
                Text("今日完成 \(summary.dayNodeCount) / \(preferences.goal.rawValue) 项")
                    .font(.footnote).accessibilityIdentifier("p42.summary")
            }
            if preferences.showsRewards {
                DisclosureGroup {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("本轮新增 \(summary.sessionXP) XP").accessibilityIdentifier("p42.xp.round")
                        Text("今日累计 \(summary.dayXP) XP").accessibilityIdentifier("p42.xp.day")
                        Text("历史总量 \(summary.totalXP) XP · 练习等级 \(summary.practiceLevel)")
                            .accessibilityIdentifier("p42.xp.total")
                        Text("本轮新徽章：" + (summary.sessionNewBadges.isEmpty ? "无" :
                            summary.sessionNewBadges.map(\.title).sorted().joined(separator: "、")))
                            .accessibilityIdentifier("p42.badges.round")
                        if !summary.badges.isEmpty {
                            Text("已有徽章：" + summary.badges.map(\.title).sorted().joined(separator: "、"))
                        }
                    }.padding(.top, 5)
                } label: {
                    Text("成长记录").font(.footnote)
                        .frame(minHeight: 44, alignment: .leading).accessibilityIdentifier("p42.growth")
                }
                .font(.footnote)
                .padding(.horizontal, 10).background(P41LandingColors.mist.opacity(0.6), in: RoundedRectangle(cornerRadius: 9))
            }
            Text("这是本轮的操作记录，不评定英语水平。").font(.caption)
                .foregroundStyle(P41LandingColors.quiet)
        }.padding(.horizontal, 17).padding(.vertical, 10)
    }

    func summaryGreeting(_ count: Int) -> String {
        switch count {
        case 0: return "这次两步都跳过了。准备好时再练就行。"
        case 1: return "你完成了其中一步，另一项留到下次。"
        default: return "你找到了书，又把它放到了书桌上。"
        }
    }

    func resultRow(_ node: P42Node, result: P42Result?, events: [P42Receipt]) -> some View {
        let title = switch (node, result != nil) {
        case (.findBook, true): "找到了书"
        case (.placeBook, true): "把书放到书桌上"
        case (.findBook, false): "找书"
        default: "放书"
        }
        return VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .center, spacing: 8) {
                Image(systemName: result == nil ? "minus" : "checkmark")
                    .font(.subheadline.weight(.semibold)).foregroundStyle(P41Ink.green)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).font(.subheadline.weight(.semibold)).accessibilityIdentifier("p42.result." + node.code)
                    Text(node.request).font(.custom("Georgia", size: 16, relativeTo: .body))
                }
                Spacer(minLength: 6)
                Button {
                    sound.preview(node.request, in: session)
                } label: {
                    Image(systemName: "speaker.wave.2").frame(minWidth: 44, minHeight: 44)
                        .background(P41LandingColors.mist, in: RoundedRectangle(cornerRadius: 8))
                }.accessibilityLabel(node == .findBook ? "重听找书指令" : "重听放书指令")
                    .accessibilityIdentifier("p42.resultPlay." + node.code)
            }
            Text(resultMethod(result, events: events.filter { $0.node == node }))
                .font(.footnote).foregroundStyle(P41LandingColors.quiet)
                .accessibilityIdentifier("p42.method." + node.code)
            Divider()
        }
    }

    func resultMethod(_ result: P42Result?, events: [P42Receipt]) -> String {
        guard let result else { return "已跳过，不计完成。" }
        guard let evidence = result.evidence else { return "已完成操作；旧记录未注明过程。" }
        var details: [String] = []
        if evidence.normalPromptCount > 0 && evidence.slowPromptCount > 0 {
            details.append("原速、慢速都完整播放过")
        } else if evidence.normalPromptCount > 0 { details.append("原速播完后完成") }
        else if evidence.slowPromptCount > 0 { details.append("慢速播放后完成") }
        if evidence.userReplayCount > 0 { details.append("重听后完成") }
        if evidence.systemReplayCount > 0 { details.append("听了系统重播") }
        if evidence.systemPromptCount > evidence.systemReplayCount { details.append("听了系统补播") }
        if evidence.fullPromptCount == 0 { details.append("未有完整题干播放") }
        if evidence.lastPlayback == .interrupted && evidence.fullPromptCount > 0 { details.append("末次播放中断") }
        if evidence.presentedHintLevels.contains(3) { details.append("看过范围提示") }
        if evidence.presentedHintLevels.contains(4) {
            if events.contains(where: { $0.operation == .hintPresented(4) }) { details.append("看过关键词") }
            if events.contains(where: { $0.outcome == "relatedWord" }) { details.append("看过相关单词卡") }
        }
        if evidence.presentedHintLevels.contains(5) { details.append("看过英文提示") }
        if evidence.presentedHintLevels.contains(6) { details.append("看过中文帮助") }
        if evidence.demonstrationCompleted { details.append("看完示范后自行完成") }
        else if evidence.demonstrationPresented { details.append("看过部分示范后自行完成") }
        if evidence.positionFeedbackShown { details.append("位置提示已开始播放") }
        if evidence.validMistakes > 0 { details.append("再试后完成") }
        if evidence.correctedMistakes > 0 { details.append("更正误触后完成") }
        if evidence.legacyDetailsUnknown { details.append("部分旧过程未知") }
        return (details.isEmpty ? "已完成操作" : details.joined(separator: "；")) + "。"
    }

    var resultActions: some View {
        VStack(spacing: 6) {
            button("再练这两步", "arrow.counterclockwise", "p42.restart", prominent: true) {
                quiet(); session.restartPractice(); clearVisuals()
            }
            button("返回探索", "safari", "p42.returnExplore") { quiet(); dismiss() }
        }
        .padding(.horizontal, 17).padding(.top, 8).padding(.bottom, 3)
        .frame(maxWidth: 520).frame(maxWidth: .infinity)
        .background(alignment: .top) {
            P41LandingColors.paper.overlay(alignment: .top) { Divider() }
        }
    }
}
