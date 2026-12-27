import SwiftUI
import Combine
import CourseAssistantKit

/// AudioSession is process-wide. Publish ownership synchronously BEFORE touching it,
/// and release only the matching owner after it finished. Course playback has priority.
@MainActor enum StudioCourseOutput12 {
    private static var owners = [UUID:()->Void]()
    private static weak var listener: StudioDock12?
    static var busy:Bool { !owners.isEmpty }
    static func observe(_ dock:StudioDock12) { listener=dock; dock.outputChanged(busy) }
    static func begin(_ id:UUID,stop:@escaping ()->Void) {
        let was=busy; owners[id]=stop
        if !was { listener?.outputChanged(true) }
    }
    static func end(_ id:UUID) {
        if owners.removeValue(forKey:id) != nil, !busy { listener?.outputChanged(false) }
    }
    static func stopAll() { for stop in Array(owners.values) { stop() } }
}

@MainActor struct StudioDockEndpoint12 {
    let host: StudioCourseHost
    let point: () -> StudioCoursePoint?
    let admit: () -> Bool
    let requiresResume: Bool
    let pause: () -> Void
    let hint: (() -> String?)?
    let shownHint: (() -> Bool)?
    let card: (() -> AI08KnowledgeCard?)?
}

/// The only presentation/session owner, shared by tabs, navigation and modal surfaces.
/// Visible routes supply (and revoke) capabilities; they never create a second engine.
@MainActor final class StudioDock12: ObservableObject {
    enum Form { case ball, compact, expanded }
    unowned let center:StudioCourseAssistant
    init(center:StudioCourseAssistant){self.center=center}
    @Published private(set) var form:Form = .ball
    @Published private(set) var visible:UUID?
    @Published private(set) var position:StudioCoursePoint?
    @Published private(set) var guidance:String?
    @Published private(set) var pending=false
    @Published private(set) var courseAudio=false
    @Published private(set) var recording=false
    @Published private(set) var voice:CourseVoice12?
    @Published private(set) var resumeID:UUID?
    @Published var settings=false
    @Published var draft=""
    private var foregrounded=true
    private var generation=UUID()
    private var conversationOpen=false
    private var selectedLine:String?
    private var endpoints=[UUID:StudioDockEndpoint12]()
    private var stack=[UUID]()
    private var request:Task<Void,Never>?
    var endpoint:StudioDockEndpoint12? { visible.flatMap {endpoints[$0]} }
    var location:String {
        guard let position else{return "当前学习页"}
        if !position.mayReference { return "My Room · 当前练习" }
        return position.title=="My Room" ? "My Room" : position.title
    }
    func mount(_ ep:StudioDockEndpoint12){
        let id=ep.host.pageID; endpoints[id]=ep;stack.removeAll{$0==id};stack.append(id);choose()
    }
    func changed(_ ep:StudioDockEndpoint12) {
        let id=ep.host.pageID
        guard endpoints[id] != nil else {return}
        endpoints[id]=ep
        if stack.last==id { choose() }
    }
    func leave(_ id:UUID) {
        stack.removeAll{$0==id};let removed=endpoints.removeValue(forKey:id)
        choose();removed?.host.invalidate()
    }
    private func choose(){
        let next=stack.last, pt=next.flatMap{endpoints[$0]?.point()}
        guard next != visible || pt != position else {return}
        invalidateScope();visible=next;position=pt;resumeID=nil
        guard conversationOpen,foregrounded,pt != nil, !recording else{return}
        bind(explicit:false)
    }
    private func invalidateScope(){
        generation=UUID();request?.cancel();request=nil;pending=false
        voice?.contextWillChange()
        // Old consent is authority for the previous displayed range, not a newly selected quote.
        if center.runtime?.engine.isPresented == true {
            center.runtime?.engine.setSendingConsent(false)
            center.runtime?.pageChanged()
        }
        endpoint?.host.invalidate()
        guidance=nil;selectedLine=nil;draft=""
    }
    func open(_ id:UUID, line:String?=nil) {
        guard visible==id,let ep=endpoint,let pt=ep.point(),pt==position,ep.admit() else{return}
        form = .compact
        if recording {guidance="课程录音优先，完成后可继续提问。";return}
        if let line {
            guard pt.mayReference, !line.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty else{return}
            if line != selectedLine { invalidateScope(); selectedLine=line }
        }
        if center.runtime?.engine.hasLivePresentation == true && selectedLine==center.runtime?.engine.reference?.panelVisibleText {return}
        if !pending {conversationOpen=true;bind(explicit:true)}
    }
    /// No instantiation/credential lookup merely by mounting or moving a ball.
    private func bind(explicit:Bool) {
        guard let id=visible, let ep=endpoint,let pt=position,foregrounded,!recording,
              ep.point()==pt,ep.admit() else{return}
        generation=UUID();let ticket=generation
        center.claim(ep.host)
        guard let token=ep.host.begin(at:pt,actual:ep.point,available:{[weak center] in
            guard let center else{return .disabled}
            return center.capture.isBusy ? .recordingBusy : center.runtime?.availability ?? .disabled
        },requiresResume:ep.requiresResume,pause:ep.pause,shownHint:ep.shownHint,pauseOnBegin:explicit)
        else{return}
        pending=true;guidance=nil
        let stillHere={ [weak self] in
            guard let self else{return false}
            return self.foregrounded && !self.recording && self.visible==id && self.generation==ticket && ep.host.currentToken==token
        }
        request=Task { @MainActor [weak self] in
            guard let self else{return}
            defer {if generation==ticket {pending=false}}
            do {
                let rt=try await center.prepareRuntime()
                guard stillHere(),!Task.isCancelled else{return}
                if rt.availability == .offline { _=await rt.waitForInitialReachability() }
                guard stillHere(),!Task.isCancelled else{return}
                guard rt.availability == .ready else {
                    guidance = rt.availability == .offline ? "当前离线，可以继续课程和查看本地知识库。" : "尚未启用或选择已验证的 AI 配置。可以先继续离线学习。"
                    return
                }
                try? await center.prepareLibrary()
                guard stillHere(),!Task.isCancelled else{return}
                let ref=CourseReferenceV1(token:token,courseID:pt.course,courseVersion:pt.version,sceneID:pt.scene,
                    mode:pt.mode,phase:pt.phase,knowledgeID:pt.mayReference ? pt.knowledgeID:nil,
                    displayTitle:pt.title,visibleText:pt.mayReference ? selectedLine:nil,helpPolicy:pt.mayReference ? .visibleOnly:.generalOnly)
                let valid={ [weak host=ep.host] in host?.currentToken }
                let ok:Bool
                if let card=ep.card?(), selectedLine != nil {
                    ok=rt.openCard(card,host:ep.host,token:token,displayedReference:ref,currentToken:valid)
                } else {ok=rt.openCourse(host:ep.host,entry:selectedLine==nil ? .floating:.selection,token:token,reference:ref,currentToken:valid)}
                guard ok else {guidance="位置、知识卡或配置已改变，请回到当前内容重试。";return}
                ep.host.permitCourseInteraction();resumeID=nil
                if voice==nil {voice=CourseVoice12(runtime:rt);StudioCourseOutput12.observe(self)}
                voice?.setForeground(foregrounded);voice?.setRecordingBusy(recording);voice?.setCourseAudio(StudioCourseOutput12.busy)
                voice?.contextDidChange()
            } catch { if stillHere() {guidance="暂时打不开本机 AI 配置；课程记录未改变。"} }
        }
    }
    func compact(){form = .compact}
    func expand(){form = .expanded}
    func collapse(){
        // Form only; never stop an enabled voice or trigger extraction.
        form = .ball
        if guidance != nil {closeGuidance()}
    }
    func closeGuidance(){
        generation=UUID();request?.cancel();pending=false;guidance=nil;form = .ball
        if let ep=endpoint,ep.host.awaitingUser {resumeID=ep.host.pageID}
    }
    func resumeCourse(){guard let ep=endpoint,let t=ep.host.currentToken else{return}
        if ep.host.resume(t){resumeID=nil}}
    func end(){
        generation=UUID();request?.cancel();pending=false
        if let voice {voice.end()} else {center.runtime?.engine.end()}
        finishPresentation()
    }
    func didEndVoice(){finishPresentation()}
    private func finishPresentation(){
        conversationOpen=false; form = .ball;guidance=nil;draft="";selectedLine=nil
        if let ep=endpoint,ep.host.awaitingUser {resumeID=ep.host.pageID}
    }
    func removeReference(){voice?.contextWillChange();center.runtime?.engine.removeReference();selectedLine=nil
        center.runtime?.engine.setSendingConsent(false);voice?.contextDidChange()}
    func outputChanged(_ busy:Bool){
        if courseAudio != busy {courseAudio=busy};voice?.setCourseAudio(busy)
    }
    func pauseCourseForQuestion(){endpoint?.pause();StudioCourseOutput12.stopAll()}
    func recordingChanged(_ busy:Bool) {
        recording=busy;voice?.setRecordingBusy(busy)
        if busy {generation=UUID();request?.cancel();pending=false;center.revokeCurrentPage()}
        else if conversationOpen && foregrounded {bind(explicit:false)}
    }
    func interrupt(){ voice?.interrupt() }
    func foreground(_ value:Bool) {
        foregrounded=value;voice?.setForeground(value)
        if !value { invalidateScope() }
        else if conversationOpen {bind(explicit:false)}
    }
    func enterSettings(){voice?.pause(); invalidateScope();settings=true}
    func settingsDismissed(){if conversationOpen {bind(explicit:true)}}
}
