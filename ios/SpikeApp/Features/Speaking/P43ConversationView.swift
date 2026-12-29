import SwiftUI
import CourseAssistantKit

@MainActor extension P43PracticeScreen {
    func openRecordingTools() {
        if voice.more {afterOptions = .clips} else {layer = .clips}
        voice.end()
    }
    func startVoice() {
        guard !busy, !l.listenOnly else { return }
        layer = nil
        if isLanding {
            m.send(m.mode == .free ? .startFree(topic:nil,start:0) : .startStory(.s06a))
        }
        voice.open(m, dock:dock)
    }
    func askSam(_ object: String) {
        guard !busy, l.availableObjects.contains(object) else { return }
        voice.open(m, dock:dock, object:object)
    }
    var conversationBody: some View {
        VStack(spacing: 0) {
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        voiceScene
                        if voice.turns.isEmpty {
                            Text("手机在本机识别你说的话，Sam 会回应。临时语音不保存。回答后会继续听，可在更多中改为手动。")
                                .font(.callout)
                        }
                        ForEach(voice.turns.filter { !$0.teacher || !voice.folded }) { turn in
                            VStack(alignment:.leading,spacing:6) {
                                Text("你 · " + turn.source).font(.caption)
                                Text(verbatim:turn.input)
                                Text(turn.teacher ? "老师提示" : "Sam").font(.caption.bold()).foregroundStyle(P43UIStyle.green)
                                Text(verbatim:turn.response.text).font(.title3)
                                    .accessibilityIdentifier("p43.voice.reply")
                            }.padding(12).frame(maxWidth:.infinity,alignment:.leading)
                                .background(.background,in:RoundedRectangle(cornerRadius:14))
                        }
                        if let turn = voice.last, !voice.folded {
                            HStack {
                                action("再听","speaker.wave.2","p43.voice.replay"){voice.replay()}
                                if turn.scope == l.scope {
                                    action("改听写","pencil","p43.voice.correct"){voice.correct(turn);typing=true}
                                }
                            }
                        }
                        if !voice.editing && !voice.draft.isEmpty {
                            Text("你 · 听写中  " + voice.draft).foregroundStyle(.secondary)
                        }
                        if let msg=m.media.notice {Text(msg).font(.footnote)}
                        Color.clear.frame(height:1).id("voiceEnd")
                    }.padding().frame(maxWidth:600).frame(maxWidth:.infinity)
                }.scrollDismissesKeyboard(.interactively)
                if let last=voice.last, !voice.folded {
                    Button {proxy.scrollTo("voiceEnd",anchor:.bottom)} label: {
                        Text("最新回复 · " + last.response.text).lineLimit(2).font(.callout)
                            .frame(maxWidth:.infinity,minHeight:44,alignment:.leading)
                    }.padding(.horizontal).accessibilityIdentifier("p43.voice.latest")
                        .onAppear {voice.shown(last)}.onChange(of:last.id) {_,_ in voice.shown(last)}
                }
            }
            Divider()
            voiceBar
        }.tint(P43UIStyle.green)
    }
    @ViewBuilder var voiceScene: some View {
        P43UIKicker(text:P43UIStyle.layoutName(l.layout) + " · " + (l.topic?.id ?? l.publicTitle))
        Text(voicePrompt).accessibilityIdentifier("p43.voice.prompt")
        if let p=m.assets.pictures[l.layout.rawValue],let image=m.assets.images[p.id] {
            P43UIRoom(picture:p,artwork:image,highlighted:voice.referent ?? (l.node == .s06a ? "cup" : highlightedObject),
                      select:{object in voice.pause();showRoom(object)},interactive:!voice.teacher)
                .frame(maxHeight:type.isAccessibilitySize ? 150 : 210)
        }
        HStack {
            action(roomActionTitle,"viewfinder","p43.voice.zoom"){voice.pause();showRoom()}
            if l.node == .free {
                action("换图","photo","p43.voice.layout"){voice.pause();layer = .layouts}
            } else if l.questionID != nil {
                action("听题","speaker.wave.2","p43.voice.question"){
                    voice.pause("听完后请主动继续");m.send(.repeatLast)
                }
            }
        }.disabled(voice.teacher)
        if let (scope,id)=m.foundFeedback,scope==l.scope {
            status("指到了"+P43Content.name(id)+"。","p43.voice.found")
        }
        if l.exerciseID == "G07" { Text(l.pairObjects.joined(separator:" · ")) }
        if let item = voice.referent { Text("当前物品 · " + P43Content.name(item) + " · " + item) }
        if voice.teacher {
            Button(voice.folded ? "展开老师提示" : "收起老师提示"){voice.folded.toggle()}.frame(minHeight:44)
        }
        Text(voice.binding.map { (voice.once ? "单次在线增强 · " : "在线增强 · ") + $0.modelID } ?? "本机问答 · 支持物品和位置")
            .font(.footnote).accessibilityIdentifier("p43.voice.capability")
    }
    var voicePrompt: String {
        if ["G17","G18","G20","G21","G23"].contains(l.exerciseID ?? "") { return "试着直接向 Sam 询问物品的位置。" }
        if l.exerciseID == "G19" { return "试着直接请 Sam 帮忙。" }
        switch l.node {
        case .s06a: return "看 Sam 指的物品，说出它的名字。"
        case .s06b: return "把刚才的物品说进一句话里。"
        case .s07a: return "听 Sam 要找什么。可以先说，再指给他看。"
        case .s08a: return "你的书找不到了。试着直接问 Sam。"
        case .s08b: return "可以接着问，或在图里指一指书。"
        default: return l.publicPrompt
        }
    }
    var voiceBar: some View {
        VStack(alignment:.leading,spacing:4) {
            Text(voice.name + " · " + voice.status)
                .font(.caption.bold()).accessibilityIdentifier("p43.voice.status")
            if voice.editing {
                HStack {
                    TextField("输入或修改",text:$voice.draft,axis:.vertical)
                        .lineLimit(1...3).focused($typing).textFieldStyle(.roundedBorder)
                        .accessibilityIdentifier("p43.voice.input")
                    icon("确认发送","arrow.up.circle.fill","p43.voice.send"){typing=false;voice.sendDraft()}
                    icon("取消","xmark","p43.voice.cancel"){voice.pause()}
                }
            }
            HStack(spacing:6) {
                if voice.canStart {
                    action(voice.phase == .ready ? "开始说":"继续说","mic.fill","p43.voice.mic",primary:true){voice.start()}
                        .disabled(voice.editing)
                } else if voice.phase == .listening {
                    action(type.isAccessibilitySize ? "说完":"我说完了","checkmark","p43.voice.finish",primary:true){voice.finish()}
                } else {
                    action(type.isAccessibilitySize ? "停止" : (voice.phase == .speaking ? "停止朗读":"取消本轮"),"stop.fill","p43.voice.cancelTurn",primary:true){voice.pause()}
                }
                icon("暂停全部声音与收音","pause.fill","p43.voice.pause"){voice.pause()}
                icon(voice.teacher ? "老师退下":"问老师",voice.teacher ? "person.crop.circle.badge.minus":"questionmark.circle","p43.voice.teacher"){voice.switchRole()}
                icon("更多 · 输入、录音与设置","ellipsis.circle","p43.voice.more"){voice.options()}
            }
            if !typing && !type.isAccessibilitySize {
                HStack {
                    Button {voice.edit("");typing=true} label:{Text("打字").frame(minWidth:44,minHeight:44)}.accessibilityIdentifier("p43.voice.type")
                    Spacer()
                    Button {voice.switchRole()} label:{Text(voice.teacher ? "老师退下":"问老师").frame(minHeight:44)}
                    Spacer()
                    Button {openRecordingTools()} label:{Text("录音回听").frame(minHeight:44)}
                    Spacer()
                    Button {voice.end()} label:{Text("自己练").frame(minHeight:44)}.accessibilityIdentifier("p43.voice.solo")
                }.font(.callout).buttonStyle(.borderless).frame(minHeight:44)
                Text("录音只存本机，不会发给 Sam").font(.caption2)
            }
        }.padding(.horizontal,12).padding(.vertical,5).background(.thinMaterial)
            .dynamicTypeSize(...DynamicTypeSize.accessibility2)
    }
    var voiceOptions: some View {
        NavigationStack {
            Form {
                Section("当前为 " + voice.name + " · 已暂停") {
                    Button("打字"){voice.more=false;voice.edit("");typing=true}
                    Button("进入录音回听 · 只存本机，不会发给 Sam"){openRecordingTools()}
                    Button("自己练 · 结束本次对话"){voice.end()}
                    Button("全部停止"){voice.revoke();voice.more=false}
                    if l.node == .free {
                        Button("换话题"){afterOptions = .topics;voice.end()}
                    } else {
                        Button("回到原题 · 可跳过或听示范"){voice.end()}
                    }
                }
                Section("本机识别 · 临时听写不保存") {
                    Toggle("回答后继续听",isOn:$voice.continuous)
                    Toggle("说完手动提交",isOn:$voice.manual)
                    if !voice.manual { Stepper("停顿等待 \(voice.seconds) 秒",value:$voice.seconds,in:2...20) }
                    if voice.teacher { Toggle("老师用中文识别，关闭用英语",isOn:$voice.chinese) }
                    Text("Sam 用英语识别。权限允许后请再点开始说。切换角色会取消半句，回到原题后需主动继续。")
                }
                Section("可选 · " + voice.name + " 在线增强") {
                    Text("本机不能理解时，本角色会把本次问题文字交给所选服务，可能产生费用。不上传录音或整段历史。切换角色、换图或结束即撤回，已送达的文字无法撤回。")
                    if let b = voice.binding {
                        Text(b.providerID + " · " + b.modelID)
                        Toggle("附上上一轮明确提到的物品名",isOn:$voice.includeObject)
                        Button("撤回发送许可"){voice.revoke()}
                    } else if let selection = voice.candidate {
                        Text(selection.providerID + " · " + selection.modelID)
                        Button("仅同意 " + voice.name + " 下次使用增强时发送一次") {
                            voice.once = true
                            voice.binding = selection
                            voice.candidate = nil
                            voice.status = "已允许单次发送 · 麦克风关闭"
                        }
                        Button("同意本次与 " + voice.name + " 连续发送问题文字") {
                            voice.once = false
                            voice.binding = selection
                            voice.candidate = nil
                            voice.status = "已允许当前角色发送 · 麦克风关闭"
                        }
                    } else {
                        Button("检查所选服务与模型"){voice.configure()}
                    }
                    Text(voice.status).font(.footnote)
                }
                if !voice.lastTiming.isEmpty {
                    Section("上次完整回复 · 仅本次显示") {
                        Text(voice.lastTiming).font(.footnote)
                    }
                }
            }.navigationTitle("语音与隐私").navigationBarTitleDisplayMode(.inline)
                .toolbar {Button("返回"){voice.more=false}}
        }
    }
}
