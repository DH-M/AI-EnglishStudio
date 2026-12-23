import SwiftUI
import AVFoundation

/// This independent entrance cannot create a formal attempt/checkpoint or touch its navigation
/// hint. The explicit in-lesson exploration route, not this independent mode, records task help.
@MainActor struct P42FreeExploration: View {
    @Environment(\.scenePhase) private var phase
    let workspace:StudioWorkspace
    @StateObject private var voice=CourseVoice()
    @State private var course:P42FormalCourse?
    @State private var scene:P42FormalState?
    @State private var opened:P42FormalCourse.Card?
    @State private var message:String?
    @State private var pending:Exposure?
    @State private var saving=false, launching=false, go=false, transitionReady=false
    private struct Exposure { let id=UUID(), at=Date(), object:String, version:Int }
    var body:some View {
        ScrollView {
            VStack(alignment:.leading,spacing:12) {
                Text("点一个物品，按需听 Kristin 的示范或看例句。这里不算答题。")
                if let c=course,let s=scene {
                    P42FormalScene(course:c,state:s,node:nil,selected:opened?.objectID,demo:nil,
                        exploring:true,broad:false,choose:{ id in
                            guard !saving, pending == nil, let card=c.cards.first(where:{$0.objectID==id}) else { return }
                            voice.stop(); opened=card
                            record(Exposure(object:id,version:c.version))
                        },drop:{_,_,_ in},blank:{})
                } else {ProgressView()}
                if let message {Text(message).font(.footnote)}
                if let pending {
                    Button("重试保存本次探索") {record(pending)}.disabled(saving)
                    Button("不保存这次，继续探索"){self.pending=nil;message=nil}.disabled(saving)
                }
            }.padding()
        }.navigationTitle("自由探索 · 六个物品")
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
            .onDisappear{voice.stop()}
            .onChange(of:phase){ _,new in if new != .active {voice.stop()} }
            .onReceive(NotificationCenter.default.publisher(for:AVAudioSession.interruptionNotification)) { _ in voice.stop() }
            .onReceive(NotificationCenter.default.publisher(for:AVAudioSession.routeChangeNotification)) { n in
                if let raw=n.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt,
                   AVAudioSession.RouteChangeReason(rawValue:raw) == .oldDeviceUnavailable { voice.stop() }
            }
            .navigationDestination(isPresented:$go) { P42ListeningView(workspace:workspace) }
            .sheet(item:$opened,onDismiss:{voice.stop();if transitionReady {transitionReady=false;go=true}}) { card in
                if let c=course {
                    NavigationStack {
                        ScrollView {
                            VStack(alignment:.leading,spacing:12) {
                            P42WordMaterial(course:c,card:card,play:{ id,slow in
                                guard let clip=c.clip(id) else {return}
                                _ = voice.playLine(clip.text,accent:"en-US",clip:c.bytes(for:clip),rate:slow ? 0.8:1,onFinished:nil,onFailure:nil)
                            },stop:{voice.stop()},reveal:{_ in})
                            Divider(); Text("用这个物品练一项").font(.headline)
                            ForEach(c.allNodes.filter{$0.target == card.objectID && ($0.action == "find" || c.item(card.objectID)?.movable == true)}) { t in
                                Button(t.group == "word" ? "听单词，点物品" : t.instruction) { launch(object:card.objectID,task:t.id) }
                                    .frame(minHeight:44).disabled(launching || saving).accessibilityIdentifier("p42f.explore.practice."+t.id)
                            }
                            if let message {Text(message).font(.footnote)}
                            }.padding()
                        }.navigationTitle(card.word).toolbar {
                            ToolbarItem(placement:.confirmationAction){Button("关闭"){voice.stop();opened=nil}}
                        }
                    }
                }
            }
    }
    private func launch(object:String, task:String) {
        guard !launching,!saving else{return}
        voice.stop();launching=true
        Task {
            do {
                try await workspace.beginLinkedRoomPractice(object:object,task:task)
                UserDefaults.standard.set(true,forKey:"p42.formal.hasBookmark")
                UserDefaults.standard.set(false,forKey:"p42.formal.roundFinished")
                if opened?.objectID == object {transitionReady=true;opened=nil}
            } catch {message="未替换已有练习。若已有未结束的词卡练习，请先从听力互动继续或返回原题。"}
            launching=false
        }
    }
    private func record(_ event:Exposure) {
        guard !saving else{return}
        saving=true
        Task {
            do { try await workspace.recordRoomExploration(objectID:event.object,courseVersion:event.version,at:event.at,eventID:event.id)
                pending=nil; message=nil
            } catch {pending=event;message="刚才的探索记录未能保存。可以重试，不影响原有听力进度。"}
            saving=false
        }
    }
}
