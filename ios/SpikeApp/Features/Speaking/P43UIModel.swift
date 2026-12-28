import Combine
import Foundation
import SwiftUI

/// Serialize commits across presentations of the *same* injected workspace. Page B
/// must not read its restore point halfway through Page A's queued acknowledgments.
@MainActor private final class P43UIWriteLane:ObservableObject {
    private final class Weak {weak var value:P43UIWriteLane?;init(_ v:P43UIWriteLane){value=v}}
    private static var registry=[ObjectIdentifier:Weak]()
    static func lane(_ workspace:StudioWorkspace)->P43UIWriteLane {
        registry=registry.filter{$0.value.value != nil};let k=ObjectIdentifier(workspace)
        if let lane=registry[k]?.value{return lane}
        let lane=P43UIWriteLane(workspace);registry[k]=Weak(lane);return lane
    }
    let workspace:StudioWorkspace
    init(_ w:StudioWorkspace){workspace=w}
    private struct Batch {let effects:[P43Effect],session:UUID}
    private var pending=[Batch](),pump:Task<Void,Never>?
    @Published var failure:String?
    func settle() async {await pump?.value}
    func append(_ effects:[P43Effect],session:UUID) {pending.append(.init(effects:effects,session:session));flush()}
    func retry(){failure=nil;flush()}
    private func flush(){
        guard pump==nil,failure==nil,!pending.isEmpty else{return}
        pump=Task { @MainActor in
            defer{pump=nil}
            while let b=pending.first {
                do {try await workspace.speakingApply(b.effects,sessionID:b.session);pending.removeFirst()}
                catch {failure="还没保存进度。可继续本次练习，或重试原批次。";return}
            }
        }
    }
}

/// Pure lesson transitions do not pretend sounds were heard. Media callbacks report
/// starts/completions; storage receives the original action's event batch, in order.
@MainActor final class P43UIModel:ObservableObject {
    let entry:P43Entry, workspace:StudioWorkspace, assets:P43UIResources, media:P43MediaController
    @Published private(set) var lesson:P43Lesson
    @Published private(set) var mode:P43Mode
    @Published private(set) var resume:P43Snapshot?
    @Published private(set) var bookmark:P43Bookmark?
    @Published private var readWarning:String?
    @Published private(set) var needsLayoutChoice:Bool
    private let lane:P43UIWriteLane
    var storeWarning:String? {readWarning ?? lane.failure}
    @Published private(set) var loaded=false
    @Published var localNotice:String?
    private var observation:AnyCancellable?,writeObservation:AnyCancellable?
    private var attached=false
    private var mediaBoundary:P43Scope?
    init(entry:P43Entry,workspace:StudioWorkspace) {
        let resources=P43UIResources.load()
        self.assets=resources;self.entry=entry;self.mode=entry.mode;self.workspace=workspace
        self.lane=P43UIWriteLane.lane(workspace);self.needsLayoutChoice=entry.layoutID.map{P43LayoutID(rawValue:$0)==nil} ?? false
        self.media=P43MediaController(workspace:workspace)
        self.lesson=P43Lesson(mode:entry.mode,layout:entry.layoutID.flatMap(P43LayoutID.init(rawValue:)) ?? .morning,
                              source:entry.source.rawValue,available:resources.available)
        writeObservation=lane.objectWillChange.sink{[weak self] _ in self?.objectWillChange.send()}
        observation=media.objectWillChange.sink{[weak self] _ in self?.objectWillChange.send()}
        media.onSaved = {[weak self] id,scope in self?.mediaFact(id,scope:scope,saved:true)}
        media.onHeard = {[weak self] id,scope in self?.mediaFact(id,scope:scope,saved:false)}
    }
    func appear() async {
        attached=true
        guard !loaded else {bindMedia();return}
        do {
            await lane.settle()
            let saved=try await workspace.speakingResume()
            let mark=try await workspace.speakingBookmark()
            guard attached else{return}
            resume=saved;bookmark=mark
        } catch {readWarning="暂时不能读写本机记录。仅本次有效，原有记录未更改。"}
        guard attached else{return}
        loaded=true
        if !needsLayoutChoice,assets.pictures[lesson.layout.rawValue] != nil,entry.source == .card, mode == .free {
            send(.startFree(topic:"F02",start:0))
            if let object=entry.objectID,P43Content.objects(in:lesson.layout).contains(object) {
                send(.selectObject(object))
            }
        }
        bindMedia()
    }
    func disappear() {
        guard attached else{return}
        send(.leave);media.interrupt();attached=false
    }
    func background() {
        guard attached else{return}
        send(.interrupt);media.interrupt()
    }
    func send(_ action:P43Action) {
        guard attached else{return}
        let effects=lesson.send(action)
        let durable=effects.filter {
            switch $0 {case .event,.checkpoint,.bookmark:return true;default:return false}
        }
        if !durable.isEmpty {
            for e in durable {
                switch e {case .checkpoint(let s):resume=s
                case .bookmark(let b):bookmark=b
                default:break}
            }
            if readWarning==nil {lane.append(durable,session:lesson.scope.sessionID)}
        }
        // Invalidate obsolete callbacks before a new node or layout obtains the player.
        bindMedia()
        for effect in effects {
            switch effect {
            case .stop: media.stopPlayback()
            case .play(let p):
                guard p.scope==lesson.scope,let url=assets.audio[p.lineID] else {
                    send(.playbackFailed(p.id));continue
                }
                media.playDemo(url,rate:Float(p.rate),onStart:{[weak self] in self?.send(.playbackStarted(p.id))},
                               onComplete:{[weak self] in self?.send(.playbackCompleted(p.id))},
                               onInterrupt:{[weak self] in self?.send(.playbackFailed(p.id))})
            default:break
            }
        }
    }
    func beginFreeAfterStory() {
        guard lesson.node == .recap else{return}
        media.stopPlayback();mode = .free
        let layout=lesson.layout
        lesson=P43Lesson(mode:.free,layout:layout,source:entry.source.rawValue,available:assets.available)
        send(.startFree(topic:"F04",start:1))
    }
    func newLanding() {
        if lesson.node != .recap {send(.finish)}
        media.stopPlayback()
        lesson=P43Lesson(mode:mode,layout:lesson.layout,source:entry.source.rawValue,available:assets.available)
        bindMedia()
    }
    func chooseLayout(_ value:P43LayoutID) {
        guard assets.pictures[value.rawValue] != nil else{return}
        needsLayoutChoice=false
        if lesson.node == .landing {lesson=P43Lesson(mode:mode,layout:value,source:entry.source.rawValue,available:assets.available);bindMedia()}
        else {send(.changeLayout(value))}
    }
    func record() {
        guard lesson.performable,!lesson.listenOnly else{return}
        guard storeWarning==nil else{localNotice="本机不能保存录音。可以不录音继续练习。";return}
        let s=lesson.scope
        let example=lesson.facts.last(where:{ $0.scope.taskID==s.taskID && $0.scope.sessionID==s.sessionID && $0.revealed && lesson.demoIDs.contains($0.lineID ?? "") })?.lineID ?? lesson.demoIDs.first
        send(.stop);media.stopPlayback()
        guard media.phase == .idle else{return}
        media.bind(P43MediaScope(sessionID:s.sessionID,attemptID:s.attemptID,mode:mode.rawValue,node:s.taskID,layoutID:s.layout.rawValue,revision:s.layoutRevision,objectID:lesson.objectID,source:entry.source.rawValue,pageID:s.pageID,exampleLineID:example))
        media.recordTap()
    }
    func canOfferExample(_ clip:P43MediaClip)->Bool {
        guard let id=clip.exampleLineID,assets.audio[id] != nil,clip.canPlay else{return false}
        // On the review page the stored clip belongs to this same session. During
        // another question never use its answer as a comparison without the binding.
        return lesson.node == .recap || (clip.attemptID==lesson.scope.attemptID && lesson.demoIDs.contains(id))
    }
    func reference(_ clip:P43MediaClip,compare:Bool) {
        guard canOfferExample(clip),let id=clip.exampleLineID,let url=assets.audio[id] else{return}
        let scope=lesson.scope,rate:Float=lesson.slow ? 0.8 : 1
        var live:UUID?
        let begin:()->Void = {[weak self] in let op=UUID();live=op;self?.send(.linkedExample(id,scope,"started",op))}
        let end:()->Void = {[weak self] in guard let op=live else{return};live=nil;self?.send(.linkedExample(id,scope,"completed",op))}
        if compare {media.compare(clip.id,example:url,rate:rate,onExampleStart:begin,onExampleCompleted:end)}
        else {media.playDemo(url,rate:rate,onStart:begin,onComplete:end,onInterrupt:{live=nil})}
    }
    private func bindMedia() {
        let s=lesson.scope
        guard mediaBoundary != s else{return}
        mediaBoundary=s
        media.bind(P43MediaScope(sessionID:s.sessionID,attemptID:s.attemptID,mode:mode.rawValue,node:s.taskID,
                                 layoutID:s.layout.rawValue,revision:s.layoutRevision,objectID:lesson.objectID,
                                 source:entry.source.rawValue,pageID:s.pageID))
    }
    private func mediaFact(_ id:UUID,scope:P43MediaScope,saved:Bool) {
        let current=lesson.scope
        guard attached,current.pageID==scope.pageID,current.sessionID==scope.sessionID,
              current.attemptID==scope.attemptID,current.taskID==scope.node,
              current.layout.rawValue==scope.layoutID,current.layoutRevision==scope.revision else{return}
        send(saved ? .clipSaved(id,current) : .clipHeard(id,current))
    }
    func retryStorage() {
        Task {
            await lane.settle()
            do {
                let saved=try await workspace.speakingResume(),mark=try await workspace.speakingBookmark()
                readWarning=nil;lane.retry()
                if lesson.node == .landing {resume=saved;bookmark=mark}
            } catch {readWarning="本机记录仍不可用。你可以继续练习，本次不承诺保存。"}
        }
    }
}
