import SwiftUI
import CourseAssistantKit

private struct StudioAskVisibleKey: EnvironmentKey { static let defaultValue: ((String) -> Void)? = nil }
extension EnvironmentValues {
    var studioAskVisible: ((String) -> Void)? {
        get { self[StudioAskVisibleKey.self] }
        set { self[StudioAskVisibleKey.self] = newValue }
    }
}
@MainActor extension View {
    func courseAssistantLanding(_ title:String, inlineAssistant:Bool = false) -> some View {
        courseAssistantSurface(point:{ StudioCoursePoint(scene:"my-room", mode:.exploration,phase:.exploration,title:title) }, inlineAssistant:inlineAssistant)
    }
    func courseAssistantSurface(point:@escaping ()->StudioCoursePoint?, admit:@escaping ()->Bool = {true},
        requiresResume:Bool = false, pause:@escaping ()->Void = {}, hint:(()->String?)? = nil,
        shownHint:(()->Bool)? = nil, inlineAssistant:Bool = false) -> some View {
        modifier(StudioAssistantSurface(point:point,admit:admit,requiresResume:requiresResume,pause:pause,hint:hint,shownHint:shownHint,inlineAssistant:inlineAssistant))
    }
}

@MainActor private struct StudioAssistantSurface: ViewModifier {
    @Environment(\.studioCourseAssistant) private var center
    @Environment(\.scenePhase) private var phase
    @StateObject private var host = StudioCourseHost()
    @State private var mounted = false
    @State private var token:HostContextToken?
    @State private var sheet: Sheet?
    @State private var message = ""
    @State private var pending = false
    @State private var recordingBusy = false
    let point:()->StudioCoursePoint?, admit:()->Bool
    let requiresResume:Bool, pause:()->Void
    var hint:(()->String?)?, shownHint:(()->Bool)?
    let inlineAssistant: Bool
    private enum Sheet: Int, Identifiable { case chat, guidance; var id:Self { self } }

    @ViewBuilder func body(content:Content) -> some View {
        if let center {
            let eligible = point() != nil
            let canOpen = eligible && !recordingBusy && !host.awaitingUser && sheet == nil && !pending
            AI08FloatingPortal(enabled:canOpen && !inlineAssistant,onOpen:{ open($0,nil,center) }) {
                VStack(spacing:0) {
                    content.environment(\.studioAskVisible, point()?.mayReference == true && !recordingBusy ? { open(.selection,$0,center) } : nil)
                        .disabled(host.awaitingUser || pending)
                        .frame(maxWidth:.infinity,maxHeight:.infinity)
                        .ai08ProtectFromFloatingButton()
                    if let runtime = center.runtime { StudioExtractionNotice(runtime:runtime).ai08ProtectFromFloatingButton() }
                    if host.awaitingUser && sheet == nil && !pending {
                        Button("继续原题") {
                            if let token { _ = host.resume(token) }
                        }.buttonStyle(.borderedProminent).frame(minHeight:48).accessibilityIdentifier("courseAI.resume")
                            .ai08ProtectFromFloatingButton()
                    } else if eligible && recordingBusy {
                        Text("录音正在进行或保存；完成后再问 AI。").font(.footnote).accessibilityIdentifier("courseAI.recordingBusy")
                    } else if eligible && inlineAssistant {
                        // Today and Explore hide the navigation bar, so a toolbar fallback
                        // would disappear. Use the existing reserved space outside the scroll.
                        Button { open(.toolbar,nil,center) } label: {
                            Label("向 AI 助手提问", systemImage:"text.bubble")
                                .labelStyle(.iconOnly).font(.title2)
                                .frame(width:52,height:52).background(.green,in:Circle()).foregroundStyle(.white)
                        }
                        .buttonStyle(.plain).disabled(!canOpen)
                        .accessibilityIdentifier("courseAI.open")
                        .frame(height:72).frame(maxWidth:.infinity, alignment:.trailing).padding(.horizontal,16)
                    } else if eligible { Color.clear.frame(height:72).accessibilityHidden(true) }
                }
            }
            .onAppear { mounted = true }
            .onReceive(center.capture.$isBusy) { busy in recordingBusy=busy; if busy { clear(center) } }
            .onDisappear { mounted = false; clear(center) }
            .onChange(of:point()) { _,_ in clear(center) }
            .onChange(of:phase) { _,p in if p != .active { clear(center) } }
            .sheet(item:$sheet,onDismiss:{
                if token != nil && token == host.currentToken { center.runtime?.engine.collapse() }
            }) { route in
                if route == .chat, let runtime = center.runtime, let selected = runtime.panelBinding ?? runtime.selection() {
                    StudioAssistantChat(runtime:runtime,selected:selected,storageReady:center.libraryReady,
                        hint:hint,close:{sheet=nil})
                } else {
                    NavigationStack {
                        List {
                            Text(message.isEmpty ? "当前无法使用 AI，课程仍可离线学习。" : message)
                                .accessibilityIdentifier("courseAI.unavailable")
                            NavigationLink("本 App 的 AI 设置") { StudioCourseSettings(center:center) }
                            Text("关闭后不会自动播放、录音或提交答案。")
                        }.navigationTitle("AI 助手").toolbar {
                            ToolbarItem(placement:.confirmationAction) { Button("关闭") { sheet=nil }.accessibilityIdentifier("courseAI.close") }
                        }
                    }
                }
            }
        } else { content }
    }
    private func clear(_ center:StudioCourseAssistant) {
        center.release(host); token=nil; pending=false; sheet=nil
    }
    private func open(_ entry:AssistantEntrySourceV1,_ selected:String?,_ center:StudioCourseAssistant) {
        guard mounted, phase == .active, !pending, sheet == nil, !host.awaitingUser, admit(), let original = point(),
              !center.capture.isBusy, selected == nil || original.mayReference else { return }
        center.claim(host)
        guard let lease = host.begin(at:original,actual:point,available:{[weak center] in
            guard let center else { return .disabled }
            if center.capture.isBusy { return .recordingBusy }
            return center.runtime?.availability ?? .disabled
        },requiresResume:requiresResume,pause:pause,shownHint:original.phase == .unanswered ? shownHint:nil) else { return }
        token=lease; pending=true
        Task { @MainActor in
            defer { if token==lease { pending=false } }
            do {
                let r = try await center.prepareRuntime()
                guard mounted, phase == .active, token == lease, host.currentToken == lease else { return }
                if r.availability == .offline {
                    // Await the OS's first local observation, not an HTTP reachability probe.
                    let known=await r.waitForInitialReachability()
                    guard mounted,phase == .active,token==lease,host.currentToken==lease else{return}
                    if known==nil,r.availability == .offline {
                        message="尚未收到系统网络状态，没有发送。请稍后重试，或继续离线课程。"
                        sheet = .guidance;return
                    }
                }
                if r.availability == .ready {
                    // The course remains usable even if the optional v6 transaction fails.
                    try? await center.prepareLibrary()
                    guard mounted, phase == .active, token == lease, host.currentToken == lease else { return }
                    let ref = CourseReferenceV1(token:lease,courseID:original.course,courseVersion:original.version,
                        sceneID:original.scene,mode:original.mode,phase:original.phase,knowledgeID:original.mayReference ? original.knowledgeID:nil,
                        displayTitle:original.title,visibleText:original.mayReference ? selected:nil,
                        helpPolicy:original.mayReference ? .visibleOnly:.generalOnly)
                    if r.openCourse(host:host,entry:entry,token:lease,reference:ref,currentToken:{[weak host] in host?.currentToken}) {
                        sheet = .chat; return
                    }
                }
                switch r.availability {
                case .disabled,.unconfigured: message="AI 尚未启用或没有已验证的配置。可前往本 App 设置，或返回继续离线学习。"
                case .offline: message="当前离线。知识库和原有课程仍可使用。"
                case .recordingBusy: message="请先完成当前录音。"
                case .ready: message="对话或课程位置已改变。请返回原页后重试。"
                }
            } catch { message="无法读取本 App 的 AI 配置，原课程与学习记录未改变。" }
            guard mounted, phase == .active, token == lease, host.currentToken == lease else { return }
            sheet = .guidance
        }
    }
}

@MainActor struct StudioAssistantChat: View {
    @ObservedObject var runtime: AI08CourseRuntime
    let selected: AI08ProviderBinding, storageReady:Bool
    var hint:(()->String?)?
    let close:()->Void
    private var help: (() -> AnyView)? {
        guard let hint, hint() != nil else { return nil }
        return { AnyView(Text(verbatim:hint() ?? "")) }
    }
    var body:some View {
        AI08AssistantPanel(engine:runtime.engine,selected:selected,
            storageNote:storageReady ? nil : "个人知识库暂不可写，此次不会报告保存成功。",
            hostHelpTitle:"查看本题范围提示",hostHelp:help)
            .onChange(of:runtime.engine.isPresented) { _,presented in if !presented { close() } }
    }
}
@MainActor struct StudioExtractionNotice:View {
    @ObservedObject var runtime:AI08CourseRuntime
    @ViewBuilder var body:some View {
        switch runtime.engine.notice {
        case .extracting,.saved,.noNewCards,.notSaved:
            Text(verbatim:runtime.engine.notice.caption).font(.footnote).accessibilityIdentifier("courseAI.extraction")
        default: EmptyView()
        }
    }
}
