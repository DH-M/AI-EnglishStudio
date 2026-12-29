import SwiftUI
import CourseAssistantKit

enum P43UILayer:String,Identifiable { case help, more, topics, layouts, objects, newObject, room, clips, unfinished, ways, exercises, phrases
    var id:String {rawValue}
}
enum P43UIHelpPage { case home, word, saying, hearing }
enum P43UIExit:Identifiable {case back, end, help, listen, topics
    var id:String {String(describing:self)}
}
struct P43UIViewport:PreferenceKey {
    static var defaultValue=CGRect.zero
    static func reduce(value:inout CGRect,nextValue:()->CGRect){value=nextValue()}
}
extension View {
    func p43Viewport(_ value:Binding<CGRect>)->some View {
        background(GeometryReader{g in Color.clear.preference(key:P43UIViewport.self,value:g.frame(in:.global))})
            .onPreferenceChange(P43UIViewport.self){value.wrappedValue=$0}
    }
}

@MainActor struct P43PracticeScreen:View {
    @Environment(\.dismiss) var dismiss
    @Environment(\.scenePhase) var scenePhase
    @Environment(\.dynamicTypeSize) var type
    @StateObject var m:P43UIModel
    @State var afterOptions:P43UILayer?
    @State var layer:P43UILayer?
    @State var replacementScope:P43Scope?
    @State var helpPage:P43UIHelpPage = .home
    @State var request:P43UIExit?
    @State var promptRecordingChoice=false
    @State var deleting:UUID?
    @State var promptDeletion=false
    @State var deletingUnfinished=false
    @State var chosenTopic:String?
    @State var usageObject:String?
    @State var caption=true
    @State var mainViewport=CGRect.zero
    @State var sheetViewport=CGRect.zero
    let dock: StudioDock12
    @StateObject var voice = P43Conversation(device: P43Conversation.makeDevice())
    @FocusState var typing: Bool
    var voiceActive: Bool { voice.active && l.performable }
    init(entry:P43Entry,workspace:StudioWorkspace,dock:StudioDock12) {
        self.dock=dock
        _m=StateObject(wrappedValue:P43UIModel(entry:entry,workspace:workspace))
    }
    var l:P43Lesson {m.lesson}
    var recording:Bool {m.media.phase == .recording}
    var busy:Bool {
        switch m.media.phase {case .askingPermission,.preparing,.recording,.saving,.saveFailed:return true
        default:return false}
    }
    var isLanding:Bool {l.node == .landing}
    var isRecap:Bool {l.node == .recap}
    var pictureOK:Bool {!m.needsLayoutChoice && m.assets.pictures[l.layout.rawValue] != nil}
    var body:some View {
        VStack(spacing:0) {
            if voiceActive { conversationBody } else {
            ScrollViewReader { reader in
                ScrollView {
                    LazyVStack(alignment:.leading,spacing:13) {
                        Color.clear.frame(height:1).id("top").accessibilityHidden(true)
                        if m.loaded && pictureOK && l.listenOnly {performanceControls}
                        if m.loaded && !isRecap && m.media.clips.contains(where:{["recoverable","unfinished"].contains($0.state)}) {
                            action("有未完成的录音保存 · 查看或处理","tray","p43.unfinished"){layer = .unfinished}.disabled(busy)
                        }
                        if !m.loaded { ProgressView("准备本地练习") }
                        else if !pictureOK {
                            Text("这幅练习图暂时不可用。原课程布局和记录未改变。").accessibilityIdentifier("p43.missingLayout")
                            if m.assets.pictures["morning"] != nil {
                                action("改用晨光书房","arrow.triangle.2.circlepath","p43.replaceLayout") {m.chooseLayout(.morning)}
                            }
                        } else if isLanding {landing}
                        else if isRecap {recap}
                        else {practice}
                        if let receipt=m.bookmarkReceipt {Text(receipt).font(.footnote).accessibilityIdentifier("p43.bookmark.receipt")}
                        if let n=m.storeWarning {
                            Text(n).font(.footnote).accessibilityIdentifier("p43.readOnly")
                            action("重试本地存储","arrow.clockwise","p43.retryStorage"){m.retryStorage()}
                        }
                        if let s=m.localNotice ?? l.notice {Text(s).font(.footnote).foregroundStyle(P43UIStyle.quiet).accessibilityIdentifier("p43.notice")}
                        if let s=m.media.notice {Text(s).font(.footnote).accessibilityIdentifier("p43.media.notice")}
                    }.padding(.horizontal,16).padding(.bottom,12).frame(maxWidth:580).frame(maxWidth:.infinity)
                }.p43Viewport($mainViewport)
                    .onChange(of:l.node){_,_ in reader.scrollTo("top",anchor:.top)}
                    .onChange(of:l.listenOnly){_,_ in reader.scrollTo("top",anchor:.top)}
            }
            if m.loaded && !isLanding && !isRecap && pictureOK {Divider(); footer}
            }
        }
        .background(P43UIStyle.paper).foregroundStyle(P43UIStyle.ink)
        .navigationBarBackButtonHidden(true)
        .navigationTitle(m.mode == .guided ? "情景口语":"自由口语").navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement:.topBarLeading) {
                Button{handle(.back)}label:{Image(systemName:"chevron.backward").frame(minWidth:44,minHeight:44)}
                    .accessibilityLabel("返回来源页").accessibilityIdentifier("p43.back")
            }
            ToolbarItem(placement:.topBarTrailing) {
                if !isLanding && !isRecap {Button("结束"){handle(.end)}.frame(minHeight:44).accessibilityIdentifier("p43.end")}
            }
        }
        .task {await m.appear()}
         .onDisappear {voice.end();m.disappear()}
        .onChange(of:l.scope) { _,scope in voice.changed(scope) }
        .onChange(of:layer) { _,value in if value != nil && voiceActive {voice.pause()} }
        .sheet(isPresented:$voice.more,onDismiss:{if let next=afterOptions {afterOptions=nil;layer=next}}) { voiceOptions }
        .onChange(of:m.media.clips){_,_ in m.refreshMediaFacts(for:l.sessionID)}
        .onChange(of:scenePhase){_,v in voice.scene(active:v == .active,background:v == .background); if v == .background {replacementScope=nil;m.background();request=nil;promptRecordingChoice=false} else if v == .active {m.refreshMediaFacts(for:l.sessionID)} }
        .sheet(item:$layer,onDismiss:{
            m.closeRoom()
            if l.helpOpen {m.send(.closeHelp)}
            helpPage = .home;chosenTopic=nil;usageObject=nil
            // A sheet replacement also dismisses the previous sheet. Open the
            // new selection only after the previous one has been torn down.
            if let scope = replacementScope {
                replacementScope=nil
                if scenePhase == .active, scope == l.scope { showRoom(replace:true) }
            }
        }) { value in sheetBody(value) }
        .confirmationDialog(recording ? "仍在录音" : "本段还没保存",isPresented:$promptRecordingChoice,titleVisibility:.visible) {
            if recording {
                Button("结束并保留本段"){let target=request;request=nil;m.media.stopAndSave { if let target {perform(target)} }}
                Button("继续录音",role:.cancel){request=nil}
            } else if m.media.phase == .saveFailed {
                Button("重试保存"){m.media.retrySave();request=nil}
                Button("放弃未保存的本段",role:.destructive){let target=request;request=nil;m.media.discard {if let target{perform(target)}}}
                Button("留下",role:.cancel){request=nil}
            } else {Button("留下",role:.cancel){request=nil}}
        }
    }
    func action(_ title:String,_ icon:String,_ id:String,primary:Bool=false,selected:Bool=false,_ f:@escaping ()->Void)-> P43UIAction {
        P43UIAction(title:title,icon:icon,id:id,primary:primary,selected:selected,action:f)
    }
    func handle(_ goal:P43UIExit) {
        if recording || m.media.phase == .saveFailed {request=goal;promptRecordingChoice=true;return}
        if busy {m.localNotice="请先等当前录音操作结束。";return}
        perform(goal)
    }
    func perform(_ goal:P43UIExit) {
        if voice.active {voice.end()}
        switch goal {
        case .back:m.media.stopPlayback();dismiss()
        case .end:layer=nil;m.send(.finish)
        case .help:helpPage = .home;m.send(.openHelp);layer = .help
        case .listen:m.send(l.listenOnly ? .endListenOnly : .beginListenOnly)
        case .topics:chosenTopic=nil;layer = .topics
        }
    }
    func icon(_ title:String,_ icon:String,_ id:String,_ f:@escaping ()->Void)->some View {
        Button(action:f){Image(systemName:icon).font(.body.weight(.semibold)).frame(minWidth:44,minHeight:44)}
            .buttonStyle(.bordered).accessibilityLabel(title).accessibilityIdentifier(id)
    }
    func openObject(_ object:String) {
        showRoom(object)
    }
    func lookupWord(_ id:String) {usageObject=nil;m.send(.help(.word,object:id))}
    func allowedLayout(_ layout:P43LayoutID)->Bool {m.assets.pictures[layout.rawValue] != nil}
    func canStartExercise(_ g:P43Exercise)->Bool {
        var required=[g.promptLine].compactMap{$0}
        if ["G17","G18","G20","G21","G23"].contains(g.id),let o=g.objectID {
            guard let answer=P43Content.answer(o,in:g.initialLayout) else{return false};required.append(answer)
        }
        if g.id=="G20" || g.id=="G21" {required += ["Q16","Q17"]}
        if g.id=="G19" {required.append("Q15")};if g.id=="G24" {required.append("Q07")}
        return required.allSatisfy{m.assets.audio[$0] != nil}
    }
    func applyStart(_ action:P43Action) {layer=nil;caption=true;m.send(action)}
    func explicit(_ intent:P43Intent) { guard !busy else{return};m.send(.propose(intent));m.send(.confirm)}
    func requestRehearsal(_ intent:P43Intent) {guard !busy else{return};m.send(.propose(intent))}
    func status(_ text:String,_ id:String)->some View {Text(verbatim:text).font(.subheadline).foregroundStyle(P43UIStyle.quiet).accessibilityIdentifier(id)}
    func speaker(_ who:String)->some View {
        HStack {P41SamPortrait().frame(width:30,height:30);Text(who).font(.subheadline.weight(.semibold));Spacer()}
    }
    @ViewBuilder func line(_ viewport:CGRect,english:Bool=true) -> some View {
        if let display=l.display,let t=P43Content.clips[display.lineID],english {
            VStack(alignment:.leading,spacing:4){
                if !display.role.isEmpty {Text(verbatim:display.role).font(.caption.weight(.semibold)).foregroundStyle(P43UIStyle.green)}
                Text(verbatim:t.english).font(.title3.weight(.medium)).fixedSize(horizontal:false,vertical:true)
                    .accessibilityIdentifier("p43.line."+t.id)
                    .background(GeometryReader { g in
                        let frame=g.frame(in:.global)
                        Color.clear.onAppear {presentIfVisible(display,frame,viewport)}
                            .onChange(of:frame){_,f in presentIfVisible(display,f,viewport)}
                            .onChange(of:viewport){_,v in presentIfVisible(display,frame,v)}
                            .onChange(of:display.id){_,_ in presentIfVisible(display,frame,viewport)}
                    })
                if display.help == .translation {Text(verbatim:t.chinese).font(.body)}
            }
        }
    }
    private func presentIfVisible(_ display:P43Display,_ frame:CGRect,_ viewport:CGRect) {
        let overlap=frame.intersection(viewport)
        guard !overlap.isNull,overlap.height>=min(frame.height,12),overlap.width>0 else{return}
        m.send(.presented(display.id))
    }
}
