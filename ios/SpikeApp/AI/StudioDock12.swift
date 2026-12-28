import SwiftUI
import UIKit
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
    enum Form:Equatable { case ball, compact, expanded }
    unowned let center:StudioCourseAssistant
    init(center:StudioCourseAssistant){self.center=center}
    @Published private(set) var form:Form = .ball
    @Published private(set) var visible:UUID?
    @Published private(set) var admitted=false
    @Published private(set) var position:StudioCoursePoint?
    @Published private(set) var guidance:String?
    @Published private(set) var pending=false
    @Published private(set) var courseAudio=false
    @Published private(set) var recording=false
    @Published private(set) var voice:CourseVoice12?
    @Published private(set) var resumeID:UUID?
    @Published var settings=false
    @Published var draft=""
    // A presentation receipt, never the hint or answer itself. The same host can
    // briefly lose admission while committing the help fact for this attempt.
    @Published private(set) var hintShownHere=false
    func presentedHint(_ event:UUID) {
        guard let engine=center.runtime?.engine, let point=position, let page=visible,
              point.phase == .unanswered, engine.requestHostHelp(eventID:event) == .shown,
              page==visible, point==position else {return}
        hintShownHere=true
    }
    @Published private(set) var offlinePracticeOwner:UUID?
    private var foregrounded=true
    func admitOfflinePractice(_ owner:UUID) -> Bool {
        guard offlinePracticeOwner == nil || offlinePracticeOwner == owner else {return false}
        offlinePracticeOwner=owner; generation=UUID();request?.cancel();request=nil;pending=false
        form = .ball; selectedLine=nil;draft="";hintShownHere=false
        let fenced=center.runtime?.engine.enterOfflinePractice(owner) ?? true
        let quiet=voice?.pauseForOfflinePractice(owner) ?? true
        center.revokeCurrentPage()
        // Never stop or cancel a prior human-initiated recording/save to admit
        // this lesson. Its existing owner decides when that work is finished.
        guard !center.capture.isBusy,!P43AudioOwnership.hasMediaOwner else{return false}
        StudioCourseOutput12.stopAll()
        return quiet && fenced && !StudioCourseOutput12.busy
    }
    func leaveOfflinePractice(_ owner:UUID) {
        guard offlinePracticeOwner==owner else {return}
        offlinePracticeOwner=nil;voice?.releaseOfflinePractice(owner)
        center.runtime?.engine.leaveOfflinePractice(owner)
        // Rebind display only; the voice lease remains revoked until an explicit tap.
        if conversationOpen && foregrounded { bind(explicit:false) }
    }
    private var generation=UUID()
    private var conversationOpen=false
    private var selectedLine:String?
    /// No automatic quote attachment on navigation. Carry an existing send grant only between
    /// equally restricted scopes with the same disclosed fragment/model, never widen a grant.
    private struct SendBoundary:Equatable {
        let free:Bool
        let line:String?
        let binding:AI08ProviderBinding?
    }
    private var lastBound:SendBoundary?
    private var endpoints=[UUID:StudioDockEndpoint12]()
    private var stack=[UUID]()
    private var request:Task<Void,Never>?
    private var voiceTerminal:AnyCancellable?
    private func attachVoice(_ v:CourseVoice12) {
        voice=v
        voiceTerminal=v.$phase.dropFirst().filter{$0 == .ended}.sink { [weak self] _ in
            // Own the terminal signal even between tab/sheet lifecycles or while collapsed.
            self?.finishPresentation()
        }
        StudioCourseOutput12.observe(self)
    }
    #if DEBUG && targetEnvironment(simulator)
    func installTestVoice12(_ v:CourseVoice12){precondition(voice==nil);attachVoice(v)}
    #endif
    var endpoint:StudioDockEndpoint12? { visible.flatMap {endpoints[$0]} }
    var location:String {
        guard let position else{return "当前学习页"}
        if !position.mayReference { return "My Room · 当前练习" }
        guard position.title == "My Room" else { return position.title }
        let mode = position.mode == .exploration ? "探索" : "听力回顾"
        return "My Room · " + mode + (position.displayedObject.map { " · " + $0 } ?? "")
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
        let allowed=next.flatMap {endpoints[$0]?.admit()} ?? false
        guard next != visible || pt != position || admitted != allowed else {return}
        if next != visible || pt != position {hintShownHere=false}
        invalidateScope(renewConsent:false);visible=next;position=pt;admitted=allowed;resumeID=nil
        if !allowed { if conversationOpen {guidance="正在保存或切换练习，当前提问已暂停。"};return }
        guard conversationOpen,foregrounded,pt != nil, !recording else{return}
        bind(explicit:false)
    }
    private func invalidateScope(renewConsent:Bool = true){
        generation=UUID();request?.cancel();request=nil;pending=false
        voice?.contextWillChange()
        // Old consent is authority for the previous displayed range, not a newly selected quote.
        if center.runtime?.engine.isPresented == true {
            if renewConsent {center.runtime?.engine.setSendingConsent(false)}
            center.runtime?.pageChanged()
        }
        endpoint?.host.invalidate()
        guidance=nil;selectedLine=nil;draft=""
    }
    func open(_ id:UUID, line:String?=nil) {
        guard offlinePracticeOwner == nil,visible==id,let ep=endpoint,let pt=ep.point(),pt==position,ep.admit() else{return}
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
        guard offlinePracticeOwner == nil,let id=visible, let ep=endpoint,let pt=position,foregrounded,!recording,!settings,
              ep.point()==pt,ep.admit() else{return}
        generation=UUID();let ticket=generation
        center.claim(ep.host)
        guard let token=ep.host.begin(at:pt,actual:{ep.admit() ? ep.point():nil},available:{[weak center] in
            guard let center else{return .disabled}
            return center.capture.isBusy ? .recordingBusy : center.runtime?.availability ?? .disabled
        },requiresResume:ep.requiresResume,pause:ep.pause,shownHint:ep.shownHint,pauseOnBegin:explicit)
        else{return}
        pending=true;guidance=nil
        let stillHere={ [weak self] in
            guard let self else{return false}
            return self.foregrounded && !self.recording && !self.settings && self.visible==id && self.generation==ticket && ep.admit() && ep.host.currentToken==token
        }
        request=Task { @MainActor [weak self] in
            guard let self else{return}
            defer {if generation==ticket {pending=false}}
            guard stillHere(),!Task.isCancelled else{return}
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
                let boundary=SendBoundary(free:pt.mayReference,line:selectedLine,binding:rt.selection())
                if let lastBound,lastBound != boundary {rt.engine.setSendingConsent(false)}
                let ref=CourseReferenceV1(token:token,courseID:pt.course,courseVersion:pt.version,sceneID:pt.scene,
                    mode:pt.mode,phase:pt.phase,knowledgeID:pt.mayReference ? pt.knowledgeID:nil,
                    displayTitle:pt.title,visibleText:pt.mayReference ? selectedLine:nil,helpPolicy:pt.mayReference ? .visibleOnly:.generalOnly)
                let valid={ [weak host=ep.host] in host?.currentToken }
                let ok:Bool
                if let card=ep.card?(), selectedLine != nil {
                    ok=rt.openCard(card,host:ep.host,token:token,displayedReference:ref,currentToken:valid)
                } else if let card=ep.card?() {
                    let lib=center.library
                    let epoch=lib.publicationRevision
                    let current={ (try? lib.cardForPreview(id:card.id,expectedRevision:card.revision))==card }
                    guard current() else {guidance="这张知识卡已改变。";return}
                    ok=rt.openCourse(host:ep.host,entry:.floating,token:token,reference:ref,currentToken:{
                        lib.publicationRevision==epoch ? valid():nil
                    },referenceIsCurrent:current)
                } else {ok=rt.openCourse(host:ep.host,entry:selectedLine==nil ? .floating:.selection,token:token,reference:ref,currentToken:valid)}
                guard ok else {guidance="位置、知识卡或配置已改变，请回到当前内容重试。";return}
                if explicit {rt.engine.userInteracted()}
                lastBound=boundary;ep.host.permitCourseInteraction();resumeID=nil
                if voice==nil {attachVoice(CourseVoice12(runtime:rt))}
                voice?.setForeground(foregrounded);voice?.setRecordingBusy(recording);voice?.setCourseAudio(StudioCourseOutput12.busy)
                voice?.contextDidChange()
            } catch { if stillHere() {guidance="暂时打不开本机 AI 配置；课程记录未改变。"} }
        }
    }
    func compact(){guard offlinePracticeOwner==nil else{return};form = .compact}
    func expand(){guard offlinePracticeOwner==nil else{return};form = .expanded}
    func collapse(){
        // Form only; never stop an enabled voice or trigger extraction.
        form = .ball
        if guidance != nil {closeGuidance()}
    }
    func closeGuidance(){
        generation=UUID();request?.cancel();pending=false;guidance=nil;form = .ball
        if voice?.conversationID == nil && center.runtime?.engine.sessionID == nil && center.runtime?.engine.hasLivePresentation != true {conversationOpen=false}
        if let ep=endpoint,ep.host.awaitingUser {resumeID=ep.host.pageID}
    }
    func resumeCourse(){guard let ep=endpoint,let t=ep.host.currentToken else{return}
        if ep.host.resume(t){resumeID=nil}}
    func end(){
        guard offlinePracticeOwner==nil else{return}
        generation=UUID();request?.cancel();pending=false
        if let voice {voice.end()} else {center.runtime?.engine.end()}
        finishPresentation()
    }
    private func finishPresentation(){
        generation=UUID();request?.cancel();pending=false
        if conversationOpen {
            UIAccessibility.post(notification:.announcement,argument:"好的，对话已结束，收音已停止。")
        }
        hintShownHere=false; conversationOpen=false; lastBound=nil; form = .ball;guidance=nil;draft="";selectedLine=nil
        if let ep=endpoint,ep.host.awaitingUser {resumeID=ep.host.pageID}
    }
    func removeReference(){voice?.contextWillChange();center.runtime?.engine.removeReference();selectedLine=nil
        center.runtime?.engine.setSendingConsent(false);voice?.contextDidChange()}
    func outputChanged(_ busy:Bool){
        if courseAudio != busy {courseAudio=busy};voice?.setCourseAudio(busy)
    }
    func pauseCourseForQuestion(){guard offlinePracticeOwner==nil else{return};endpoint?.pause();StudioCourseOutput12.stopAll()}
    func recordingChanged(_ busy:Bool) {
        recording=busy;voice?.setRecordingBusy(busy)
        if busy {
            // Keep the audio blocker through the fresh lease negotiation. Dropping it
            // before rebind must not mistakenly resume on the old page or lose voice intent.
            voice?.contextWillChange()
            generation=UUID();request?.cancel();pending=false;center.revokeCurrentPage()
        }
        else if conversationOpen && foregrounded {bind(explicit:false)}
    }
    func interrupt(){ voice?.interrupt() }
    func foreground(_ value:Bool) {
        foregrounded=value;voice?.setForeground(value)
        if !value { hintShownHere=false; invalidateScope() }
        else if conversationOpen {bind(explicit:false)}
    }
    func enterSettings(){guard offlinePracticeOwner==nil else{return};voice?.pause(); invalidateScope();settings=true}
    func settingsDismissed(){if conversationOpen {bind(explicit:true)}}
}
