import AVFoundation
import Foundation
import SwiftUI
import StudioData
import UIKit

struct P43MediaScope:Equatable,Sendable {
    let sessionID:UUID,attemptID:UUID
    let mode:String,node:String,layoutID:String,revision:Int,objectID:String?,source:String,pageID:UUID?,exampleLineID:String?
    init(sessionID:UUID,attemptID:UUID,mode:String,node:String,layoutID:String,revision:Int,objectID:String?,source:String,pageID:UUID?=nil,exampleLineID:String?=nil){
        self.sessionID=sessionID;self.attemptID=attemptID;self.mode=mode;self.node=node;self.layoutID=layoutID;self.revision=revision;self.objectID=objectID;self.source=source;self.pageID=pageID;self.exampleLineID=exampleLineID
    }
}
enum P43MediaPhase:Equatable {case idle,askingPermission,preparing,recording,saving,saveFailed,playing}
struct P43MediaClip:Identifiable,Equatable {
    let id:UUID,state:String,durationMs:Int
    var attemptID:UUID?=nil,exampleLineID:String?=nil,originSession:UUID?=nil
    var canPlay:Bool{state=="available"}
}
struct P43MediaStorage {
    var prepare:() async throws->Void
    var save:(UUID,P43MediaScope,Data,Int,Int64) async throws->Void
    var list:(UUID) async throws->[P43MediaClip]
    var read:(UUID) async throws->Data
    var delete:(UUID) async throws->Void
    var recover:(UUID,UUID) async throws->Void
    var heard:(UUID,UUID,UUID,Date) async throws->Void
    var abandon:(UUID) async throws->Void
    init(_ w:StudioWorkspace){
        prepare={_ = try await w.speakingStore()}
        save={try await w.speakingSaveClip($0,$1,bytes:$2,duration:$3,created:$4)}
        list={try await w.speakingClips($0).map{P43MediaClip(id:$0.id,state:$0.state,durationMs:$0.durationMs,attemptID:$0.attemptID,exampleLineID:$0.exampleLineID,originSession:$0.sessionID)}}
        recover={try await w.speakingRecoverClip($0,originSession:$1)}
        heard={try await w.speakingClipHeard($0,session:$1,eventID:$2,at:$3)}
        read={try await w.speakingClipBytes($0)}
        delete={try await w.speakingDeleteClip($0)}
        abandon={try await w.speakingAbandonClip($0)}
    }
    init(prepare:@escaping () async throws->Void,save:@escaping (UUID,P43MediaScope,Data,Int,Int64) async throws->Void,list:@escaping (UUID) async throws->[P43MediaClip],read:@escaping (UUID) async throws->Data,delete:@escaping (UUID) async throws->Void,abandon:@escaping (UUID) async throws->Void,heard:@escaping (UUID,UUID,UUID,Date) async throws->Void={_,_,_,_ in},recover:@escaping (UUID,UUID) async throws->Void={_,_ in}){
        self.prepare=prepare;self.save=save;self.list=list;self.read=read;self.delete=delete;self.abandon=abandon;self.heard=heard;self.recover=recover
    }
}
@MainActor final class P43MediaController:ObservableObject {
    @Published private(set) var phase:P43MediaPhase = .idle
    @Published private(set) var seconds=0
    @Published private(set) var notice:String?
    @Published private(set) var playbackLabel:String?
    @Published private(set) var clips:[P43MediaClip]=[]
    var onSaved:((UUID,P43MediaScope)->Void)?,onHeard:((UUID,P43MediaScope)->Void)?
    private let store:P43MediaStorage,device:P43RecordingDevice
    private let acquire:(UUID,@escaping ()->Void)->Bool,release:(UUID)->Void,clock:()->TimeInterval
    private var reloadID=UUID()
    private var scope:P43MediaScope?,generation=UUID(),lease:UUID?,ticker:Timer?
    private var startTime:TimeInterval=0
    private struct Pending {
        var id:UUID,scope:P43MediaScope,url:URL
        var bytes:Data?,duration:Int,created:Int64
        var scratch:P43CaptureScratch?=nil
        var deliverToPage:Bool=true
    }
    private var pending:Pending?,afterSave:(()->Void)?,interrupted:(()->Void)?
    private var tokens:[NSObjectProtocol]=[]
    private var queue:[(Data,Float,Bool)]=[]
    private var clipReading:UUID?
    private var completed:(()->Void)?,exampleBegan:(()->Void)?,exampleFinished:(()->Void)?
    private enum Issue:Error{case unavailable}
    convenience init(workspace:StudioWorkspace){
        self.init(storage:P43MediaStorage(workspace),device:P43AppleRecordingDevice(),
                  acquire:{P43AudioOwnership.acquire($0,stop:$1)},release:{P43AudioOwnership.release($0)},
                  now:{ProcessInfo.processInfo.systemUptime},observe:true)
    }
    init(storage:P43MediaStorage,device:P43RecordingDevice,acquire:@escaping (UUID,@escaping ()->Void)->Bool,release:@escaping (UUID)->Void,now:@escaping ()->TimeInterval,observe:Bool){
        self.store=storage;self.device=device;self.acquire=acquire;self.release=release;clock=now
        if observe {
            let nc=NotificationCenter.default
            tokens.append(nc.addObserver(forName:UIApplication.didEnterBackgroundNotification,object:nil,queue:.main){[weak self] _ in Task{@MainActor in self?.interrupt()}})
            tokens.append(nc.addObserver(forName:UIApplication.protectedDataWillBecomeUnavailableNotification,object:nil,queue:.main){[weak self] _ in Task{@MainActor in self?.interrupt()}})
            tokens.append(nc.addObserver(forName:AVAudioSession.interruptionNotification,object:nil,queue:.main){[weak self] n in
                if (n.userInfo?[AVAudioSessionInterruptionTypeKey] as? NSNumber)?.uintValue == AVAudioSession.InterruptionType.began.rawValue {Task{@MainActor in self?.interrupt()}}
            })
            tokens.append(nc.addObserver(forName:AVAudioSession.routeChangeNotification,object:nil,queue:.main){[weak self] n in
                guard let raw=(n.userInfo?[AVAudioSessionRouteChangeReasonKey] as? NSNumber)?.uintValue,
                      let reason=AVAudioSession.RouteChangeReason(rawValue:raw),
                      [.oldDeviceUnavailable,.newDeviceAvailable,.routeConfigurationChange].contains(reason) else{return}
                guard let old=n.userInfo?[AVAudioSessionRouteChangePreviousRouteKey] as? AVAudioSessionRouteDescription else{return}
                let signature: (AVAudioSessionRouteDescription)->[String] = { route in
                    (route.inputs.map{"in:"+$0.uid} + route.outputs.map{"out:"+$0.uid}).sorted()
                }
                guard signature(old) != signature(AVAudioSession.sharedInstance().currentRoute) else{return}
                Task{@MainActor in self?.interrupt()}
            })
        }
    }
    deinit{for t in tokens {NotificationCenter.default.removeObserver(t)};ticker?.invalidate()}
    func bind(_ next:P43MediaScope){
        guard next != scope else{return};interrupt();scope=next;clips=[];reload()
    }
    func reload(){
        guard let view=scope else{return};let id=UUID();reloadID=id
        Task {do {let v=try await store.list(view.sessionID);guard self.scope==view,self.reloadID==id else{return};self.clips=v}
            catch {guard self.scope==view,self.reloadID==id else{return};self.notice="本机片段暂不可读，仍可无麦练习。"}}
    }
    private func take()->Bool{
        guard lease==nil else{return false}
        let id=UUID()
        guard acquire(id,{[weak self] in guard self?.lease==id else{return};self?.interrupt()}) else {notice="另一个声音仍在使用中，请先停止。";return false}
        lease=id;return true
    }
    private func drop(){
        guard let id=lease else{return};lease=nil;device.deactivate();release(id)
    }
    func recordTap(){
        guard let view=scope,phase == .idle else{return}
        let op=UUID();generation=op;afterSave=nil;notice=nil
        switch device.permission {
        case .unknown:
            phase = .askingPermission
            device.request {[weak self] ok in guard let self,self.generation==op,self.scope==view,self.phase == .askingPermission else{return}
                self.phase = .idle;self.notice=ok ? "已允许麦克风。再点一次才开始录音。":"麦克风未允许，你仍可直接说或只听。"}
        case .denied:notice="麦克风未允许，你仍可直接说或只听。"
        case .granted:
            guard take() else{return};phase = .preparing
            Task {
                do {
                    try await store.prepare()
                    guard generation==op,scope==view,phase == .preparing else{return}
                    guard device.permission == .granted,lease != nil else {drop();phase = .idle;return}
                    let id=UUID(),url=FileManager.default.temporaryDirectory.appendingPathComponent("p43-"+id.uuidString.lowercased()+".m4a")
                    pending=Pending(id:id,scope:view,url:url,bytes:nil,duration:0,created:Int64(Date().timeIntervalSince1970*1000))
                    try device.start(at:url){[weak self] ok in
                        guard let self,self.generation==op,self.phase == .recording else{return}
                        if ok {self.stopAndSave()}else{self.stopAndSave();self.notice="录音中断，正在核实片段是否能保存。"}
                    }
                    pending?.scratch=try P43CaptureScratch(id:id,url:url)
                    phase = .recording;seconds=0;startTime=clock();notice=nil
                    let t=Timer(timeInterval:0.25,repeats:true){[weak self] _ in Task{@MainActor in guard self?.generation==op else{return};self?.tick()}}
                    ticker=t;RunLoop.main.add(t,forMode:.common)
                }catch{
                    guard generation==op else{return};device.stopRecording();try? pending?.scratch?.removeOwned()
                    pending=nil;drop();phase = .idle;notice="未能开始录音，你仍可无麦练习。"
                }
            }
        }
    }
    func tick(){
        guard phase == .recording else{return}
        guard device.permission == .granted else {interrupt();return}
        seconds=min(60,max(0,Int(clock()-startTime)))
        if seconds>=60 {stopAndSave()}else if seconds>=50{notice="这段还可以录10秒以内。"}
    }
    func stopAndSave(onSaved:(()->Void)?=nil){
        guard phase == .recording,var p=pending else{return}
        phase = .saving;ticker?.invalidate();ticker=nil;device.stopRecording()
        afterSave=onSaved
        let elapsed=max(1,min(60000,Int((clock()-startTime)*1000)))
        p.duration=elapsed;pending=p;persist()
    }
    func retrySave(){
        guard phase == .saveFailed,pending != nil else{return}
        phase = .saving;persist()
    }
    private func persist(){
        guard var p=pending else{return}
        // Stop the hardware while retaining the logical lease until receipt.
        if lease != nil {device.deactivate()}
        do {
            if p.bytes==nil {
                guard let scratch=p.scratch else {throw Issue.unavailable}
                let b=try scratch.read()
                let sample=try AVAudioPlayer(data:b)
                guard sample.duration.isFinite,sample.duration>0,sample.duration<61.001 else {throw Issue.unavailable}
                p.bytes=b;p.duration=max(1,Int(sample.duration*1000));pending=p
            }
            guard let bytes=p.bytes else{throw Issue.unavailable}
            // The validated immutable bytes survive save retries. Unlink the
            // unique capture name before any reservation/file publish, avoiding
            // a recoverable on-disk recording plus a forgotten temporary copy.
            try p.scratch?.removeOwned();p.scratch=nil;pending=p
            Task {
                do {
                    try await store.save(p.id,p.scope,bytes,p.duration,p.created)
                    guard pending?.id==p.id else{return}
                    let shouldNotify=pending?.deliverToPage==true;pending=nil;drop();phase = .idle;notice=scope==p.scope && shouldNotify ? "本段已保存":nil;let f=afterSave;afterSave=nil
                    if scope==p.scope && shouldNotify {onSaved?(p.id,p.scope);f?()};reload()
                }catch{guard pending?.id==p.id else{return};drop();phase = .saveFailed;notice="本段还没保存。可重试或放弃本段。"}
            }
        }catch{drop();phase = .saveFailed;notice="本段未能读取或损坏，可重试或明确放弃。"}
    }
    func discard(onDiscarded:(()->Void)?=nil){
        guard phase == .recording || phase == .saveFailed,let p=pending else{return}
        let failed=(phase == .saveFailed)
        ticker?.invalidate();ticker=nil;device.stopRecording();drop();afterSave=nil
        generation=UUID();phase = .saving
        Task {
            do {
                if failed {try await store.abandon(p.id)}
                try p.scratch?.removeOwned()
                guard pending?.id==p.id else{return};pending=nil;phase = .idle;notice="本段已放弃，没有新增可回听片段。";if scope==p.scope {onDiscarded?()}
            }catch{phase = .saveFailed;notice="未能确认放弃，请重试。"}
        }
    }
    func playDemo(_ url:URL,rate:Float,onStart:@escaping ()->Void,onComplete:@escaping ()->Void,onInterrupt:@escaping ()->Void){
        guard phase == .idle,url.isFileURL,let view=scope else{onInterrupt();return}
        do {let data=try Data(contentsOf:url);guard scope==view,take() else {onInterrupt();return}
            generation=UUID();interrupted=onInterrupt;completed=onComplete;queue=[(data,rate,false)];phase = .playing
            if next(){onStart()}
        } catch {onInterrupt()}
    }
    func playClip(_ id:UUID,onCompleted:(()->Void)?=nil){startClip(id,example:nil,rate:1,onExampleStart:nil,onExampleCompleted:nil,onCompleted:onCompleted)}
    func compare(_ id:UUID,example:URL,rate:Float,onExampleStart:(()->Void)?=nil,onExampleCompleted:(()->Void)?=nil,onCompleted:(()->Void)?=nil){startClip(id,example:example,rate:rate,onExampleStart:onExampleStart,onExampleCompleted:onExampleCompleted,onCompleted:onCompleted)}
    private func startClip(_ id:UUID,example:URL?,rate:Float,onExampleStart:(()->Void)?,onExampleCompleted:(()->Void)?,onCompleted:(()->Void)?){
        guard let view=scope,phase == .idle,clips.contains(where:{$0.id==id && $0.canPlay}),take() else{return}
        let op=UUID();generation=op;phase = .playing;clipReading=id;completed=onCompleted;exampleBegan=onExampleStart;exampleFinished=onExampleCompleted
        Task {
            do {
                let own=try await store.read(id)
                guard scope==view,generation==op,phase == .playing else{return}
                if let url=example {guard url.isFileURL else{throw Issue.unavailable};let d=try Data(contentsOf:url);queue=[(d,rate,false),(own,1,true),(d,rate,false)]}
                else {queue=[(own,1,true)]}
                _=next()
            }catch{guard generation==op else{return};stopPlayback();notice="片段不可播放，已停止。";reload()}
        }
    }
    @discardableResult private func next()->Bool{
        guard phase == .playing,let view=scope else{return false}
        if queue.isEmpty {playbackLabel=nil;exampleBegan=nil;exampleFinished=nil;let finished=completed;completed=nil;interrupted=nil;clipReading=nil;drop();phase = .idle;finished?();return true}
        let item=queue.removeFirst(),op=generation
        playbackLabel=item.2 ? "正在听自己的录音":"正在听示范"
        do {try device.play(item.0,rate:item.1){[weak self] ok in
            guard let self,self.generation==op,self.scope==view,self.phase == .playing else{return}
            if ok {
                if item.2,let id=self.clipReading {
                    let eid=UUID(),date=Date()
                    Task {
                        do {
                            try await self.store.heard(id,view.sessionID,eid,date)
                            guard self.scope==view,self.generation==op else{return};self.onHeard?(id,view)
                        } catch {
                            guard self.scope==view,self.generation==op else{return}
                            self.notice="已回听；这次回听记录未能写入。"
                        }
                    }
                }else if !item.2 {self.exampleFinished?()};guard self.generation==op else{return};_=self.next()
            }
            else {self.stopPlayback();self.notice="播放没有完成，请主动重试。"}
        };if !item.2 {exampleBegan?()};return true}catch{stopPlayback();notice="播放没有完成，请主动重试。";return false}
    }
    func stopPlayback(){
        guard phase == .playing else{return}
        generation=UUID();queue=[];clipReading=nil;playbackLabel=nil;exampleBegan=nil;exampleFinished=nil;let cb=interrupted;interrupted=nil;completed=nil
        device.stopOutput();drop();phase = .idle;cb?()
    }
    func recoverClip(_ id:UUID){
        guard let view=scope,phase == .idle,let row=clips.first(where:{$0.id==id}),row.state=="recoverable",let original=row.originSession else{return}
        phase = .saving
        Task {do {try await store.recover(id,original);if scope==view {notice="已恢复保存到原练习。";if original==view.sessionID {onSaved?(id,view)}}}
            catch {if scope==view{notice="仍未保存，未把损坏或缺失的文件当成成品。"}}
            phase = .idle;reload()}
    }
    func discardUnfinished(_ id:UUID){
        guard let view=scope,phase == .idle,let row=clips.first(where:{$0.id==id}),["recoverable","unfinished"].contains(row.state) else{return}
        phase = .saving
        Task {do {try await store.abandon(id);if scope==view {notice="已放弃该未保存片段。"}}
            catch {if scope==view {notice="无法核验待处理文件，未删除。"}}
            phase = .idle;reload()}
    }
    func deleteClip(_ id:UUID){
        guard let view=scope,clips.contains(where:{$0.id==id && $0.state != "deleted"}) else{return}
        if phase == .playing {stopPlayback()};guard phase == .idle else{return}
        Task {do {try await store.delete(id);guard scope==view else{return};notice="所选片段已删除，历史保存事实保留。";reload()}
            catch{guard scope==view else{return};notice="删除尚未完成，请重试。";reload()}}
    }
    func interrupt(){
        afterSave=nil;pending?.deliverToPage=false
        switch phase {
        case .recording:stopAndSave()
        case .playing:stopPlayback()
        case .askingPermission,.preparing:generation=UUID();drop();phase = .idle
        default:break
        }
    }
}
