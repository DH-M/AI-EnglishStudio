import SwiftUI
import CourseAssistantKit

@MainActor struct StudioDockPanel12:View {
    @ObservedObject var dock:StudioDock12
    let keyboardTop:CGFloat?
    @FocusState private var focused:Bool
    var body:some View {
        VStack(alignment:.leading,spacing:2){
            HStack(spacing:2){
                // The panel marker belongs to the title, not an ancestor of its actions.
                Label("AI 助手",systemImage:"sparkle").font(.headline)
                    .accessibilityElement(children:.ignore).accessibilityLabel("AI 助手")
                    .accessibilityAddTraits(.isHeader).accessibilityIdentifier("courseAI.panel")
                Spacer(minLength:0)
                control("收起","minus","courseAI.collapse"){focused=false;dock.collapse()}
                control(dock.form == .expanded ? "缩小":"放大",dock.form == .expanded ? "arrow.down.right.and.arrow.up.left":"arrow.up.left.and.arrow.down.right","courseAI.resize"){
                    focused=false;if dock.form == .expanded {dock.compact()} else {dock.expand()}
                }
                control("结束对话","xmark","courseAI.end"){focused=false;dock.end()}
            }.padding(.horizontal,8)
            Divider()
            if !dock.pending, !dock.recording, dock.guidance == nil,
            let rt=dock.center.runtime,let voice=dock.voice {
                StudioConversation12(dock:dock,keyboardTop:keyboardTop,engine:rt.engine,voice:voice,focus:$focused)
            } else {
                ScrollView {
                    VStack(alignment:.leading,spacing:8){
                        Text(verbatim:dock.location).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                            .accessibilityIdentifier("courseAI.position")
                        if dock.pending {ProgressView("正在核对本机配置…")}
                        else if dock.recording {Text("课程正在准备、录音或保存，AI 收音已暂停。")}
                        else if let message=dock.guidance {
                            Text(verbatim:message).accessibilityIdentifier("courseAI.unavailable")
                            Button("选择或验证 AI 配置"){dock.enterSettings()}
                            Button("关闭，返回课程"){dock.closeGuidance()}.accessibilityIdentifier("courseAI.close")
                        } else {Text("点开助手后可启用语音或打字。")}
                    }.frame(maxWidth:.infinity,alignment:.leading).padding(.horizontal,12).padding(.vertical,6)
                }.scrollDismissesKeyboard(.interactively)
            }
        }
            .dynamicTypeSize(...DynamicTypeSize.accessibility1)
            .privacySensitive()
    }
    private func control(_ name:String,_ icon:String,_ id:String,_ action:@escaping ()->Void)->some View {
        Button(action:action){
            ZStack {
                Color.clear
                Image(systemName:icon).accessibilityHidden(true)
            }.frame(width:44,height:44).contentShape(Rectangle())
        }
            .buttonStyle(.plain).accessibilityLabel(Text(verbatim:name)).accessibilityIdentifier(id)
    }
}

@MainActor private struct StudioConversation12:View {
    @ObservedObject var dock:StudioDock12
    let keyboardTop:CGFloat?
    @ObservedObject var engine:AI08SessionEngine
    @ObservedObject var voice:CourseVoice12
    let focus:FocusState<Bool>.Binding
    @State private var more=false
    @State private var event:UUID?
    @State private var localNotice=""
    var body:some View {
        VStack(alignment:.leading,spacing:7){
            if let text=dock.endpoint?.hint?(), engine.hasLivePresentation, dock.position?.phase == .unanswered {
                if dock.hintShownHere {
                    Text(verbatim:text).font(.callout).accessibilityIdentifier("courseAI.hint")
                } else if let event, engine.mayRenderHostHelp(eventID:event) {
                    Text(verbatim:text).font(.callout).id(event).onAppear{dock.presentedHint(event)}
                }
            }
            ScrollViewReader { reader in
                ScrollView {
                    VStack(alignment:.leading,spacing:7) {
                        history
                    }.frame(maxWidth:.infinity,alignment:.leading)
                }.scrollDismissesKeyboard(.interactively).accessibilityIdentifier("courseAI.messages")
                    .onChange(of:engine.visibleExchanges.last?.id){_,_ in reader.scrollTo("latest",anchor:.bottom)}
                    .onChange(of:more){_,on in if on {reader.scrollTo("top",anchor:.top)}}
            }
            if engine.hasLivePresentation {
                VStack(alignment:.leading,spacing:4) {
                    controls
                }.fixedSize(horizontal:false,vertical:true).layoutPriority(1)
                    .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
            }
        }.padding(.horizontal,12).padding(.bottom,8)
            .accessibilityElement(children:.contain).accessibilityIdentifier("ai11.chat.panel")
            .onChange(of:dock.position){_,_ in event=nil;localNotice="";more=false}
    }

    @ViewBuilder private var history:some View {
        Text(verbatim:dock.location).font(.caption).id("top").accessibilityIdentifier("courseAI.position")
        if let selected=dock.center.runtime?.panelBinding ?? dock.center.runtime?.selection(){
            Text(verbatim:selected.providerID+" · "+selected.modelID).font(.caption)
            if let text=engine.previewReference {
                Text(verbatim:"引用："+text).accessibilityIdentifier("courseAI.quote")
                Button("移除引用"){dock.removeReference()}
            } else {
                Text("未附带课程原文").font(.caption)
                if let word=dock.position?.displayedObject,let id=dock.visible {
                    Button("你指的是“"+word+"”？作为当前引用"){dock.open(id,line:word)}
                        .accessibilityIdentifier("courseAI.resolveObject")
                }
            }
            if !engine.hasLivePresentation {
                Button("使用当前页重新核对"){if let id=dock.visible{dock.open(id)}}
            } else {
                if !engine.sendingConsent || more {
                    if let context=engine.previewContext12 {Text(verbatim:"同意后，此引用将附带："+context).font(.footnote)}
                    if engine.allowsFreeText {
                        Text("同意后，问题文字、允许的引用及必要上下文会发送至所选服务，可能收费。前台连续语音逐轮发送端侧识别文字，不上传原音。").font(.footnote)
                    } else {
                        Text("只发送固定的通用练习问题，可能收费。不发送题目、答案或历史消息。").font(.footnote)
                    }
                    Toggle("允许按此范围发送",isOn:Binding(get:{engine.sendingConsent},set:{allow in
                        if !allow {voice.pause()};engine.setSendingConsent(allow);engine.setContextConsent12(allow)
                    })).accessibilityIdentifier("courseAI.consent")
                }
                DisclosureGroup("发送范围与可选提炼",isExpanded:$more){
                    Toggle("允许结束或闲置时向同模型提炼一次（可能另行收费）",isOn:Binding(get:{engine.extractionConsent},set:{engine.setExtractionConsent($0)}))
                        .disabled(!engine.sendingConsent || !engine.canRequestExtraction)
                    if !engine.canRequestExtraction {Text("知识库暂不可写，不发起提炼。").font(.caption)}
                    if voice.mode == .text {
                        Toggle("朗读文字回答",isOn:$voice.readTextAloud)
                    }
                    if engine.allowsFreeText && (voice.mode == .text || voice.phase == .paused || voice.phase == .failed) {
                        Picker("语音识别语言",selection:$voice.localeID){
                            Text("中文").tag("zh-CN");Text("英语").tag("en-US")
                        }
                        Stepper("思考停顿：\(Int(voice.pauseSeconds)) 秒",value:$voice.pauseSeconds,in:2...12,step:1)
                    }
                }.font(.footnote)
                if more && engine.allowsFreeText && voice.mode == .text {
                    Button("解释这句话"){
                        if engine.previewReference==nil {localNotice="请先选中已显示的词句，或说出想问的句子。"}
                        else{localNotice="";dock.draft="解释这句话";dock.expand();focus.wrappedValue=true}
                    }
                }
                ForEach(engine.visibleExchanges){x in
                    Text(verbatim:"你："+x.question).font(.subheadline.weight(.semibold))
                    Text(verbatim:CourseVoice12.displayText(x.answer)).fixedSize(horizontal:false,vertical:true).textSelection(.enabled)
                }
                if let asking=engine.pendingQuestion {Text(verbatim:"你："+asking)}
                if !engine.partial.isEmpty {Text(verbatim:CourseVoice12.displayText(engine.partial))}
                Text(verbatim:engine.notice.caption).font(.caption).accessibilityIdentifier("courseAI.notice")
                if dock.courseAudio && engine.allowsFreeText {
                    Label("听课程中，AI 不会将示范声当提问",systemImage:"headphones")
                    Button("暂停课程后提问"){dock.pauseCourseForQuestion()}
                }
                if !localNotice.isEmpty {Text(verbatim:localNotice).font(.footnote)}
                if let preview=engine.retryPreview(for:selected) {
                    Text(verbatim:"上次问题："+preview).font(.caption)
                    Button("按当前引用重试"){voice.switchToText();engine.retryLast(using:selected)}
                        .accessibilityIdentifier("ai11.retry")
                }
            }
        } else {Button("选择已验证的默认配置"){dock.enterSettings()}}
        Color.clear.frame(height:2).id("latest")
    }

    private var voiceStatus:some View {
        Text(verbatim:voice.statusText).font(.footnote).accessibilityIdentifier("courseAI.voice.status")
    }

    @ViewBuilder private var controls:some View {
        Divider()
        if engine.isReceiving {Button("停止生成"){voice.cancelTurn();engine.stop()}}
        if !engine.sendingConsent {
            Button("请确认发送范围"){dock.expand();more=true}.font(.caption)
        }
        if engine.allowsFreeText {
            #if DEBUG && targetEnvironment(simulator)
            if dock.center.configuredFixture14, let keyboardTop {
                // The XCTest keyboard element excludes the suggestion strip on iOS 18.5.
                // Expose the unmodified OS notification coordinate, never a computed gap.
                Text(verbatim:voice.statusText).font(.footnote)
                    .accessibilityIdentifier("courseAI.voice.status")
                    .accessibilityValue(Text(verbatim:String(Double(keyboardTop))))
            } else {
                voiceStatus
            }
            #else
            voiceStatus
            #endif
            if voice.mode == .voice && !voice.transcript.isEmpty {Text(verbatim:voice.transcript).font(.callout).lineLimit(2)}
            if voice.mode == .voice {
                HStack {
                    Button("暂停收音"){voice.pause()}
                    Button("我说完了"){voice.finishTurn()}
                }
                HStack {
                    Button("继续说"){voice.resumeVoice()}.disabled(!engine.sendingConsent || dock.courseAudio)
                    Button("取消本轮"){voice.cancelTurn()}
                }
                Button("改用文字"){
                    if [.failed,.confirming,.listening].contains(voice.phase) {dock.draft=voice.transcript}
                    voice.switchToText();dock.expand();focus.wrappedValue=true
                }
            } else {
                HStack {
                    if focus.wrappedValue {
                        Button("完成"){focus.wrappedValue=false}.frame(minHeight:44)
                            .accessibilityIdentifier("courseAI.done")
                    } else {
                        Button("开启前台连续语音"){focus.wrappedValue=false;voice.startVoice()}
                            .disabled(!engine.sendingConsent || dock.courseAudio).accessibilityIdentifier("courseAI.voice.start")
                    }
                    Spacer()
                    Button("设置"){more.toggle();focus.wrappedValue=false;dock.expand()}
                        .accessibilityIdentifier("courseAI.options")
                }
                HStack {
                    TextField("输入学习问题",text:$dock.draft,axis:.vertical)
                        .textInputAutocapitalization(.never).lineLimit(1...3).textFieldStyle(.roundedBorder).focused(focus).accessibilityIdentifier("courseAI.input")
                        .onChange(of:focus.wrappedValue){_,on in if on {dock.expand()}}
                    Button("发送"){
                        let message=dock.draft.trimmingCharacters(in:.whitespacesAndNewlines)
                        voice.sendText(message)
                        if engine.isReceiving {dock.draft="";focus.wrappedValue=false}
                    }.disabled(!engine.sendingConsent || dock.draft.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty || engine.isReceiving)
                        .frame(minWidth:44,minHeight:44).accessibilityIdentifier("courseAI.send")
                }
            }
        } else {
            Text("当前为未答题，只提供本题提示和通用方法。").font(.footnote)
            if voice.phase != .idle {Text(verbatim:voice.statusText).font(.footnote)}
            Button("问通用练习方法"){voice.sendStudyStrategy()}.accessibilityIdentifier("courseAI.strategy")
                .disabled(!engine.sendingConsent || engine.isReceiving)
            if !dock.hintShownHere,let ep=dock.endpoint,ep.hint?() != nil {
                Button("查看本题原有提示"){
                    dock.expand()
                    let id=UUID();event=engine.authorizeHostHelp(eventID:id) == .authorized ? id:nil
                }
                    .accessibilityIdentifier("courseAI.showHint")
            }
        }
    }
}
