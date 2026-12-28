import SwiftUI
import AVFoundation

/// This independent entrance cannot create a formal attempt/checkpoint or touch its navigation
/// hint. The explicit in-lesson exploration route, not this independent mode, records task help.
@MainActor struct P42FreeExploration: View {
    @Environment(\.scenePhase) private var phase
    @Environment(\.p42GoHome) private var goHome
    @Environment(\.studioCourseAssistant) private var assistant
    @State private var presentation=UUID()
    @State private var mounted=true
    @State private var wantsHome=false
    @State private var confirmDiscard=false
    @State private var audioStatus:String?
    let workspace:StudioWorkspace
    @StateObject private var voice=CourseVoice()
    @State private var course:P42FormalCourse?
    @State private var scene:P42FormalState?
    @State private var opened:P42FormalCourse.Card?
    @State private var message:String?
    @State private var pending:Exposure?
    @State private var saving=false
    @State private var launching=false
    @State private var launchPermit:P42LinkedLaunchPermit?
    @State private var speaking:P43Entry?
    @State private var speakAfterDismiss:P43Entry?
    @State private var returnCard:P42FormalCourse.Card?
    @State private var cardExposures=Set<String>()
    @State private var go=false
    @State private var transitionReady=false
    private struct Exposure { let id=UUID(), at=Date(), object:String, version:Int }
    var body:some View {
        ScrollView {
            VStack(alignment:.leading,spacing:12) {
                Text("点一个物品，按需听 Kristin 的示范或看例句。这里不算答题。")
                if let c=course,let s=scene {
                    P42FormalScene(course:c,state:s,node:nil,selected:opened?.objectID,demo:nil,
                        exploring:true,broad:false,choose:{ id in
                            guard !saving, pending == nil, let card=c.cards.first(where:{$0.objectID==id}) else { return }
                            voice.stop(); audioStatus=nil; cardExposures=[];opened=card
                            record(Exposure(object:id,version:c.version))
                        },drop:{_,_,_ in},blank:{})
                } else {ProgressView()}
                if let message {Text(message).font(.footnote)}
                if let pending {
                    Button("重试保存本次探索") {record(pending)}.disabled(saving)
                    Button("不保存这次，继续探索"){self.pending=nil;message=nil}.disabled(saving)
                }
            }.padding()
        }.courseAssistantSurface(point:{
            guard mounted,phase == .active,opened == nil,let c=course else{return nil}
            return .init(course:c.courseID,version:String(c.version),scene:"my-room",mode:.exploration,phase:.exploration,presentation:presentation)
        },admit:{!saving && !launching && !wantsHome},pause:{voice.stop()})
        .navigationTitle("自由探索 · 六个物品")
            .toolbar { ToolbarItem(placement:.topBarTrailing) { home } }
            .task {
                do {
                    let c=try P42FormalCourse.load()
                    var snapshot=P42FormalState(version:c.version)
                    do {
                        if let checkpoint=try await workspace.listeningLoad() {
                            let stored=try JSONDecoder().decode(P42FormalState.self,from:checkpoint.payload)
                            guard stored.session==checkpoint.sessionID,stored.courseVersion==checkpoint.courseVersion else {throw P42FormalCourse.Issue.unsupported}
                            let upgraded=try stored.upgraded(to:c)
                            guard upgraded.valid(for:c) else {throw P42FormalCourse.Issue.unsupported}
                            snapshot.positions=upgraded.positions
                        }
                    } catch { message="使用预设房间探索。原听力记录未修改。" }
                    course=c;scene=snapshot
                } catch {message="暂时无法读取离线房间，原记录已保留。"}
            }
            .onAppear{
                mounted=true
                if speaking == nil,let card=returnCard,!wantsHome {
                    returnCard=nil;opened=card // no new exploration fact, no automatic audio
                }
            }
            .onChange(of:speaking){ _,next in
                if next==nil,mounted,phase == .active,let card=returnCard,!wantsHome {
                    returnCard=nil;opened=card
                }
            }
            .navigationDestination(item:$speaking) { entry in
                if let center=assistant {
                    P43AdmissionGate(entry:entry,workspace:workspace,dock:center.dock)
                }
            }
            .onDisappear{mounted=false;invalidate()}
            .onChange(of:phase){ _,new in if new != .active {invalidate()} }
            .onReceive(NotificationCenter.default.publisher(for:AVAudioSession.interruptionNotification)) { n in
                if let raw=n.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt, AVAudioSession.InterruptionType(rawValue:raw) == .began { invalidate() }
            }
            .onP42OutputChange { invalidate() }
            .alert("这次探索记录还没保存",isPresented:$confirmDiscard) {
                Button("留在这里重试",role:.cancel){wantsHome=false}
                Button("不保存这次，回首页"){wantsHome=false;pending=nil;goHome()}
            } message:{Text("不会修改听力练习或奖励。")}
            .navigationDestination(isPresented:$go) { P42ListeningView(workspace:workspace) }
            .sheet(item:cardSheet,onDismiss:{
                voice.stop()
                if let requested=speakAfterDismiss {
                    speakAfterDismiss=nil
                    if !wantsHome,mounted,phase == .active {speaking=requested}
                    else {returnCard=nil;invalidate()}
                } else if wantsHome {finishHome()}
                else if mounted && phase == .active && transitionReady {transitionReady=false;go=true}
                else {invalidate()}
            }) { card in
                if let c=course {
                    NavigationStack {
                        ScrollView {
                            VStack(alignment:.leading,spacing:12) {
                            P42WordMaterial(course:c,card:card,play:{ id,slow in
                                guard mounted, phase == .active, !wantsHome, let clip=c.clip(id) else {return}
                                let ticket=presentation
                                let actual=voice.playLine(clip.text,accent:"en-US",clip:c.bytes(for:clip),rate:slow ? 0.8:1,
                                    onStarted:{source,_ in
                                        if ticket==presentation {
                                            audioStatus=source == .bundled ? "随包示范 · "+clip.voice : "设备离线示范（非原声）"
                                            if source == .bundled {noteExposure(id,card:card,course:c)}
                                        }
                                    },
                                    onFinished:nil,onFailure:{if ticket==presentation {audioStatus="未能播放完整，可以重试。"}})
                                if actual==nil {audioStatus="没有可用的本地示范，可以阅读或稍后重试。"}
                            },stop:{voice.stop()},reveal:{id in noteExposure(id,card:card,course:c)})
                            if let audioStatus { Text(audioStatus).font(.caption) }
                            Button("用它说一句") {
                                guard mounted,phase == .active,!wantsHome,!saving,!launching,
                                      pending==nil,let scene,assistant != nil else{return}
                                invalidate()
                                returnCard=card
                                speakAfterDismiss = .init(mode:.free,source:.card,
                                    layoutID:P43Entry.matchingLayout(course:c,state:scene),objectID:card.objectID,carryLineIDs:Array(cardExposures))
                                opened=nil
                            }.frame(minHeight:44).disabled(saving || launching || pending != nil)
                                .accessibilityIdentifier("p43.entry.card")
                            Divider(); Text("用这个物品练一项").font(.headline)
                            ForEach(c.allNodes.filter{$0.target == card.objectID && ($0.action == "find" || c.item(card.objectID)?.movable == true)}) { t in
                                Button(t.group == "word" ? "听单词，点物品" : t.instruction) { launch(object:card.objectID,task:t.id) }
                                    .frame(minHeight:44).disabled(launching || saving).accessibilityIdentifier("p42f.explore.practice."+t.id)
                            }
                            if let message {Text(message).font(.footnote)}
                            }.padding()
                        }.background(P41Ink.paper).foregroundStyle(P41Ink.ink).tint(P41Ink.green)
                            .courseAssistantSurface(point:{
                                guard mounted,phase == .active,opened?.id==card.id else{return nil}
                                return .init(course:c.courseID,version:String(c.version),scene:"my-room",mode:.exploration,phase:.exploration,
                                    presentation:presentation,title:card.word,knowledgeID:card.knowledgeID,displayedObject:card.word)
                            },admit:{!saving && !launching && !wantsHome},pause:{voice.stop()})
                            .navigationTitle(card.word).toolbar {
                            ToolbarItem(placement:.cancellationAction){home}
                            ToolbarItem(placement:.confirmationAction){Button("关闭"){invalidate();opened=nil}}
                        }
                    }
                }
            }
    }
    // SwiftUI commits an interactive dismissal through the binding before its
    // later onDismiss callback. Cancel a not-yet-claimed actor request at THAT
    // boundary; direct successful navigation already set opened=nil itself.
    private var cardSheet:Binding<P42FormalCourse.Card?> {
        Binding(get:{opened},set:{next in
            if next==nil && opened != nil {invalidate()}
            opened=next
        })
    }
    // Transfer only a genuinely offered, edition-matching line from the currently
    // visible card. Do not infer that offscreen rows/other cards were seen or heard.
    private func noteExposure(_ audioID:String,card:P42FormalCourse.Card,course:P42FormalCourse) {
        guard mounted,phase == .active,opened?.id==card.id,
              let clip=course.clip(audioID), let line=P43Content.clips.values.first(where:{
                  $0.english==clip.text && $0.voice==clip.voice
              }) else{return}
        cardExposures.insert(line.id)
    }
    private func invalidate() {
        presentation=UUID()
        if let permit=launchPermit,permit.cancelBeforeClaim() {
            launchPermit=nil;launching=false
            if mounted {message="打开关联练习已暂停，请主动重试。"}
        }
        if transitionReady && mounted {message="关联练习已保存。可从听力互动继续，未自动打开或播放。"}
        transitionReady=false;audioStatus=nil;voice.stop()
    }
    private var home:some View {
        Button("首页") {
            invalidate();wantsHome=true
            if opened != nil { opened=nil } else { finishHome() }
        }.frame(minWidth:44,minHeight:44).accessibilityIdentifier("p42h.home")
    }
    private func finishHome() {
        guard wantsHome, mounted, opened == nil, !saving, !launching else { return }
        if pending != nil { confirmDiscard=true;return }
        wantsHome=false;goHome()
    }
    private func launch(object:String, task:String) {
        guard mounted, phase == .active, !wantsHome, !launching,!saving else{return}
        let lease=presentation,permit=P42LinkedLaunchPermit()
        voice.stop();launching=true;launchPermit=permit
        Task {
            guard launchPermit===permit else{return}
            guard lease==presentation,mounted,phase == .active,!wantsHome,opened?.objectID==object else {
                _=permit.cancelBeforeClaim();launchPermit=nil;launching=false
                if mounted && !wantsHome {message="打开关联练习已暂停，请主动重试。"}
                finishHome();return
            }
            do {
                try await workspace.beginLinkedRoomPractice(object:object,task:task,permit:permit)
                guard launchPermit===permit else{return}
                UserDefaults.standard.set(true,forKey:"p42.formal.hasBookmark")
                UserDefaults.standard.set(false,forKey:"p42.formal.roundFinished")
                if lease==presentation, mounted, phase == .active, !wantsHome, opened?.objectID == object {transitionReady=true;opened=nil}
                else if mounted && !wantsHome {message="关联练习已保存。可从听力互动继续或再次点同一项，未自动播放。"}
            } catch {
                guard launchPermit===permit else{return}
                message="未替换已有练习。若已有未结束的词卡练习，请先从听力互动继续或返回原题。"
            }
            launchPermit=nil;launching=false;finishHome()
        }
    }
    private func record(_ event:Exposure) {
        guard !saving else{return}
        saving=true
        Task {
            do { try await workspace.recordRoomExploration(objectID:event.object,courseVersion:event.version,at:event.at,eventID:event.id)
                pending=nil; message=nil
            } catch {pending=event;message="刚才的探索记录未能保存。可以重试，不影响原有听力进度。"}
            saving=false;finishHome()
        }
    }
}
