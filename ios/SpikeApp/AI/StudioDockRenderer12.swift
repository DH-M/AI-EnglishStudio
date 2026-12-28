import SwiftUI
import CourseAssistantKit

private struct StudioObstacle12:PreferenceKey {
    static var defaultValue:[Anchor<CGRect>] {[]}
    static func reduce(value:inout [Anchor<CGRect>],nextValue:()->[Anchor<CGRect>]){value += nextValue()}
}
extension View {
    func assistantAvoid12() -> some View { anchorPreference(key:StudioObstacle12.self,value:.bounds){[$0]} }
}
/// Dense controls in the medium-height prototype preferences sheet can occupy both
/// candidate edges. Reserve real layout space there rather than waiting for measured
/// obstacles to disappear and a new preference/layout pass to bring the sole orb back.
private struct StudioReservedOrbRail12:EnvironmentKey { static let defaultValue=false }
extension EnvironmentValues {
    var studioReservedOrbRail12: Bool {
        get { self[StudioReservedOrbRail12.self] }
        set { self[StudioReservedOrbRail12.self]=newValue }
    }
}
private struct StudioFallback12:PreferenceKey{
    static var defaultValue=false
    static func reduce(value:inout Bool,nextValue:()->Bool){value = value || nextValue()}
}
@MainActor struct StudioDockRenderer12:ViewModifier {
    @ObservedObject var dock:StudioDock12
    let page:UUID
    @Environment(\.studioReservedOrbRail12) private var reservedRail
    @AppStorage("course.ai.dock.right.v12") private var right=true
    @AppStorage("course.ai.dock.y.v12") private var preferredY=0.64
    @State private var fallback=false
    @State private var keyboardTop:CGFloat?
    @GestureState private var drag:CGPoint?
    var active:Bool { dock.offlinePracticeOwner == nil && dock.visible==page && dock.position != nil }
    @ViewBuilder private func surface(_ content:Content)->some View {
        if reservedRail {
            // A sibling of the scroll view, not a hit-testing overlay or a new host.
            // The content keeps its identity when the existing dock changes form;
            // its toolbar, vertical scrolling and original switch remain native.
            HStack(spacing:0) {
                content.disabled(dock.resumeID==page).frame(maxWidth:.infinity)
                if active && dock.form == .ball {
                    // Reuse the orb itself: one AX button owns its label, dynamic
                    // state and named voice actions. Do not nest it inside a Button.
                    orb
                        .onTapGesture { dock.open(page) }
                        .accessibilityAction { dock.open(page) }
                        .frame(width:60)
                        .fixedSize(horizontal:true,vertical:false)
                }
            }
        } else {
            content.disabled(dock.resumeID==page)
        }
    }
    func body(content:Content)->some View {
        surface(content)
            .safeAreaInset(edge:.trailing,spacing:0) {
                // Only if both edges are entirely obstructed. The accessible side button
                // owns its own space, never overlays an answer/recording target.
                if active && fallback && dock.form == .ball && !reservedRail {
                    orb.accessibilityAction {dock.open(page)}.onTapGesture {dock.open(page)}
                        .frame(width:52)
                }
            }
            .overlayPreferenceValue(StudioObstacle12.self) { anchors in
                if active {
                    GeometryReader { geo in
                        let safe=CGRect(x:geo.safeAreaInsets.leading,y:geo.safeAreaInsets.top,
                            width:max(0,geo.size.width-geo.safeAreaInsets.leading-geo.safeAreaInsets.trailing),
                            height:max(0,geo.size.height-geo.safeAreaInsets.top-geo.safeAreaInsets.bottom))
                        let obstacles=anchors.map {geo[$0]}
                        let target=drag ?? CGPoint(x:right ? safe.maxX:safe.minX,y:safe.minY+safe.height*CGFloat(preferredY))
                        let origin=AI08OverlayGeometry.origin(in:safe,avoiding:obstacles,near:target)
                        ZStack(alignment:.topLeading) {
                            // No full-screen material, hit area or dismiss gesture.
                            if dock.form == .ball {
                                if !reservedRail, let origin, !fallback {
                                    orb
                                        .accessibilityAction {dock.open(page)}
                                        .accessibilityAction(named:Text("移到左侧")){right=false}
                                        .accessibilityAction(named:Text("移到右侧")){right=true}
                                        // A stationary release opens even when a busy host
                                        // delivers touch-up too late for TapGesture. Keep a
                                        // drag latched until release or system cancellation.
                                        .gesture(DragGesture(minimumDistance:0,coordinateSpace:.named("studioDock12"))
                                            .updating($drag) { g, state, _ in
                                                if state != nil || hypot(g.translation.width,g.translation.height) >= 8 {
                                                    state=CGPoint(x:g.location.x-26,y:g.location.y-26)
                                                }
                                            }
                                            .onEnded { g in
                                                if drag == nil && hypot(g.translation.width,g.translation.height) < 8 {
                                                    dock.open(page)
                                                    return
                                                }
                                                right=g.location.x >= safe.midX
                                                preferredY=Double(min(1,max(0,(g.location.y-26-safe.minY)/max(1,safe.height))))
                                            })
                                        .position(x:origin.x+26,y:origin.y+26)
                                }
                                if let rt=dock.center.runtime {
                                    StudioEndReceipt12(engine:rt.engine)
                                        .frame(maxWidth:max(1,safe.width-32))
                                        .position(x:safe.midX,y:safe.minY+24)
                                        .allowsHitTesting(false)
                                }
                                if dock.resumeID==page {
                                    Button("继续原题"){dock.resumeCourse()}.buttonStyle(.borderedProminent)
                                        .accessibilityIdentifier("courseAI.resume").position(x:safe.midX,y:max(safe.minY+24,safe.maxY-32))
                                }
                            } else {
                                // Today proposes an already shortened overlay AND reports
                                // keyboard overlap in safeAreaInsets.bottom. In editing mode
                                // the keyboard edge replaces that inset in local coordinates.
                                let bottom=keyboardTop.map { $0-geo.frame(in:.global).minY } ?? safe.maxY
                                let room=max(0,bottom-safe.minY-12)
                                let expanded=dock.form == .expanded || keyboardTop != nil
                                let width=min(max(1,safe.width-16),expanded ? 640:430)
                                let height=expanded ? room : min(room,max(320,room*0.46))
                                StudioDockPanel12(dock:dock,keyboardTop:keyboardTop)
                                    .frame(width:width,height:height)
                                    .background(.regularMaterial,in:RoundedRectangle(cornerRadius:20))
                                    .overlay {RoundedRectangle(cornerRadius:20).stroke(.secondary.opacity(0.25)).allowsHitTesting(false)}
                                    .shadow(color:.black.opacity(0.15),radius:8,y:2)
                                    .frame(width:safe.width,height:room,alignment:.bottom)
                                    .offset(x:safe.minX,y:safe.minY+6)
                            }
                        }
                        .frame(width:geo.size.width,height:geo.size.height,alignment:.topLeading)
                        .coordinateSpace(name:"studioDock12")
                        .preference(key:StudioFallback12.self,value:!reservedRail && origin==nil && safe.height>80 && safe.width>80)
                        .sheet(isPresented:$dock.settings,onDismiss:{dock.settingsDismissed()}) {
                            NavigationStack {StudioCourseSettings(center:dock.center).toolbar {
                                ToolbarItem(placement:.confirmationAction){Button("返回课程"){dock.settings=false}}
                            }}
                        }
                        .onChange(of:geo.size){_,_ in fallback=false}
                    }
                }
            }
            .onReceive(NotificationCenter.default.publisher(for:UIResponder.keyboardWillChangeFrameNotification)) { note in
                guard let frame=note.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect else {return}
                keyboardTop=frame.minY
            }
            .onReceive(NotificationCenter.default.publisher(for:UIResponder.keyboardWillHideNotification)) { _ in keyboardTop=nil }
            .onPreferenceChange(StudioFallback12.self){needed in if needed {fallback=true}}
            .onChange(of:active){_,_ in fallback=false}
    }
    @ViewBuilder private var orb:some View {
        if let voice=dock.voice { StudioLiveOrb12(dock:dock,voice:voice,page:page) }
        else { StudioOrb12(phase:dock.center.runtime?.availability == .offline ? .failed:.idle,state:dock.recording ? "课程录音中":(dock.center.runtime?.availability == .offline ? "当前离线":"点一下提问"),restricted:dock.recording,spokenEnd:{dock.end()},pause:{},expand:{dock.open(page)}) }
    }
}

@MainActor private struct StudioLiveOrb12:View {
    @ObservedObject var dock:StudioDock12
    @ObservedObject var voice:CourseVoice12
    let page:UUID
    var body:some View {
        StudioOrb12(phase:voice.phase,state:dock.recording ? "课程录音中" : (dock.courseAudio ? "听课程中":voice.statusText),
                    restricted:dock.recording || dock.courseAudio,spokenEnd:dock.end,pause:voice.pause,expand:{dock.open(page)})
    }
}
@MainActor private struct StudioOrb12:View {
    let phase:CourseVoicePhase12,state:String,restricted:Bool
    let spokenEnd:()->Void,pause:()->Void,expand:()->Void
    @Environment(\.accessibilityReduceMotion) private var reduce
    private var icon:String {
        if restricted{return "pause.fill"}
        switch phase {
        case .listening:return "waveform"
        case .requesting,.authorizing:return "ellipsis"
        case .speaking:return "dot.radiowaves.left.and.right"
        case .paused,.confirming:return "pause.fill"
        case .failed:return "exclamationmark.triangle"
        case .idle,.ended:return "sparkle"
        }
    }
    private var shortLabel:String {
        if restricted {return state.contains("课程录音") ? "课内录音":"听课程中"}
        switch phase {
        case .listening:return "正在听"
        case .requesting:return "思考中"
        case .speaking:return "回答中"
        case .authorizing:return "授权中"
        case .confirming:return "请确认"
        case .failed:return "不可用"
        case .ended:return "已结束"
        default:return "已暂停"
        }
    }
    private var animated:Bool { !reduce && !restricted && [.listening,.requesting,.speaking].contains(phase) }
    var body:some View {
        TimelineView(.animation(minimumInterval:1/12,paused:!animated)){ timeline in
            let glow=animated ? (0.5+0.5*sin(timeline.date.timeIntervalSinceReferenceDate*2.0)):0.38
            ZStack {
                Circle().fill(RadialGradient(colors:[Color(red:0.45,green:0.76,blue:0.54),Color(red:0.10,green:0.38,blue:0.24),Color(red:0.04,green:0.20,blue:0.15)],center:.topLeading,startRadius:0,endRadius:63))
                Circle().strokeBorder(LinearGradient(colors:[.mint.opacity(0.8),.white.opacity(0.22),Color(red:0.85,green:0.76,blue:0.48)],startPoint:.topLeading,endPoint:.bottomTrailing),lineWidth:2)
                Circle().strokeBorder(Color.mint.opacity(0.15+0.24*glow),lineWidth:1).padding(4)
                VStack(spacing:1){
                    Image(systemName:icon).font(.system(size:phase == .idle || phase == .ended ? 24:18,weight:.medium))
                    if restricted || phase != .idle { Text(verbatim:shortLabel).font(.system(size:9,weight:.bold)).lineLimit(1) }
                }.foregroundStyle(Color(red:1,green:0.95,blue:0.80))
            }.frame(width:52,height:52).shadow(color:.black.opacity(0.22),radius:3,y:2)
        }
        .contentShape(Circle()).accessibilityElement(children:.ignore).accessibilityAddTraits(.isButton)
        .accessibilityLabel("向 AI 助手提问").accessibilityValue(state).accessibilityIdentifier("courseAI.open")
        .accessibilityAction(named:Text("展开")){expand()}.accessibilityAction(named:Text("暂停收音")){pause()}.accessibilityAction(named:Text("结束对话")){spokenEnd()}
    }
}

/// The visible receipt is emitted by the real storage/engine result, never by the end button.
@MainActor private struct StudioEndReceipt12:View {
    @ObservedObject var engine:AI08SessionEngine
    @State private var visible=false
    private var caption:String? {
        switch engine.notice {
        case .extracting,.saved,.noNewCards,.notSaved:return engine.terminalCaption
        default:return nil
        }
    }
    var body:some View {
        VStack {
            if visible,let caption {
                Text(verbatim:caption).font(.footnote).padding(.vertical,4).padding(.horizontal,9)
                    .background(.regularMaterial,in:Capsule()).accessibilityIdentifier("courseAI.extraction")
            }
        }.task(id:engine.notice){
            visible=caption != nil
            if caption != nil && engine.notice != .extracting {
                do {try await Task.sleep(for:.seconds(5))} catch {return}
                visible=false
            }
        }
    }
}
