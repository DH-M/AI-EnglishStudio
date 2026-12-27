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
    func courseAssistantLanding(_ title:String) -> some View {
        courseAssistantSurface(point:{ StudioCoursePoint(scene:"my-room",mode:.exploration,phase:.exploration,title:title) })
    }
    /// No permissive free-text fallback for a legacy/unknown task. Only the platform's
    /// fixed generic-method action is available until the page explicitly supplies context.
    func protectedCourseAssistant(_ title:String,pause:@escaping ()->Void = {}) -> some View {
        courseAssistantSurface(point:{StudioCoursePoint(course:"legacy-course",version:"1",scene:"learning",mode:.listening,phase:.unanswered,title:title)},pause:pause)
    }
    func courseAssistantSurface(point:@escaping ()->StudioCoursePoint?, admit:@escaping ()->Bool = {true},
        requiresResume:Bool = false, pause:@escaping ()->Void = {}, hint:(()->String?)? = nil,
        shownHint:(()->Bool)? = nil, card:(()->AI08KnowledgeCard?)? = nil) -> some View {
        modifier(StudioAssistantSurface(point:point,admit:admit,requiresResume:requiresResume,pause:pause,hint:hint,shownHint:shownHint,card:card))
    }
}

@MainActor private struct StudioAssistantSurface:ViewModifier {
    @Environment(\.studioCourseAssistant) private var center
    @StateObject private var host=StudioCourseHost()
    let point:()->StudioCoursePoint?, admit:()->Bool, requiresResume:Bool, pause:()->Void
    let hint:(()->String?)?, shownHint:(()->Bool)?, card:(()->AI08KnowledgeCard?)?
    var endpoint:StudioDockEndpoint12 {
        .init(host:host,point:point,admit:admit,requiresResume:requiresResume,pause:pause,hint:hint,shownHint:shownHint,card:card)
    }
    @ViewBuilder func body(content:Content)->some View{
        if let center {
            content
                .environment(\.studioAskVisible, point()?.mayReference==true ? {line in center.dock.open(host.pageID,line:line)} : nil)
                .modifier(StudioDockRenderer12(dock:center.dock,page:host.pageID))
                .onAppear {center.dock.mount(endpoint)}
                .onChange(of:point()) {_,_ in center.dock.changed(endpoint)}
                .onChange(of:admit()) {_,_ in center.dock.changed(endpoint)}
                .onDisappear {center.dock.leave(host.pageID)}
        } else {content}
    }
}

@MainActor struct StudioExtractionNotice:View {
    @ObservedObject var runtime:AI08CourseRuntime
    @ViewBuilder var body:some View {
        switch runtime.engine.notice {
        case .extracting,.saved,.noNewCards,.notSaved:
            Text(verbatim:runtime.engine.terminalCaption).font(.footnote).accessibilityIdentifier("courseAI.extraction")
        default: EmptyView()
        }
    }
}
