import Foundation
import StudioDomain

@MainActor extension P42ListeningModel {
    var hasReferenceOutput:Bool {referenceLine != nil || referenceTask != nil || referenceLoop}
    var hasPausedLine:Bool {
        guard playing == "paused",let a=state?.attempt.active else { return false }
        return ["prompt","feedback"].contains(a.entry) && a.source != nil
    }
    func clearReference() {
        referenceGeneration=UUID(); referenceTask?.cancel(); referenceTask=nil
        referenceLine=nil; referenceVoice.stop(); referenceLoop=false
    }
    func endReference(_ reason:String) {
        let old=referenceLine
        clearReference()
        if let old { submit { s,f in
            guard s.attempt.id == old.attempt else {return}
            f.append(Self.playFact(old,"audioInterrupted",reason))
        } }
    }
    /// Keep the original AV player and token at the learner's exact paused position.
    /// Reference clips have a separate player and factual log, never a prompt receipt.
    func playReference(_ clip:P42FormalCourse.Clip, in c:P42FormalCourse, taskID:String, entry:String,
                       slow:Bool,trigger:String,repeatClip:Bool,then:(()->Void)?) {
        guard visible, let s=state else {return}
        endReference("referenceReplaced")
        let gate=referenceGeneration, sid=s.session
        let h=P42FormalState.Hearing(token:UUID(),taskID:taskID,attempt:s.attempt.id,clipID:clip.id,
            entry:entry,trigger:trigger,requestedRate:slow ? 0.8 : 1,originAttempt:s.feedback?.completedAttempt)
        referenceLine=h;referenceLoop=repeatClip
        submit({ state,f in
            guard state.session==sid,state.attempt.id==h.attempt,self.referenceGeneration==gate else {return}
            f.append(Self.playFact(h,"audioRequested"))
        },after:{ [weak self] in
            guard let self,self.visible,self.referenceGeneration==gate else{return}
            let failed:()->Void = { [weak self] in
                guard let self,self.referenceGeneration==gate,let record=self.referenceLine else{return}
                self.clearReference()
                self.notice="这条示范没能播放，原练习仍停在暂停处。"
                self.submit { state,f in if state.session==sid { f.append(Self.playFact(record,"audioFailed")) } }
            }
            let source=self.referenceVoice.playLine(clip.text,accent:"en-US",clip:c.bytes(for:clip),rate:slow ? 0.8 : 1,onStarted:{ [weak self] source,rate in
                guard let self,self.referenceGeneration==gate,var record=self.referenceLine else{return}
                record.source=source == .bundled ? "bundled":"installedVoice";record.actualRate=Double(rate)
                self.referenceLine=record
                self.voiceSource=source == .bundled ? "随包示范 · "+clip.voice : "设备离线示范（非原声）"
                self.submit { state,f in if state.session==sid { f.append(Self.playFact(record,"audioStarted")) } }
            },onFinished:{ [weak self] in
                guard let self,self.referenceGeneration==gate,let record=self.referenceLine,record.source != nil else{return}
                self.referenceLine=nil
                self.submit({ state,f in
                    guard state.session==sid,state.attempt.id==h.attempt else{return}
                    f.append(Self.playFact(record,"audioFinished"))
                },after:{ [weak self] in
                    guard let self,self.referenceGeneration==gate,self.visible else{return}
                    if !repeatClip { then?();return }
                    self.referenceTask=Task { @MainActor [weak self] in
                        do {try await Task.sleep(nanoseconds:850_000_000)}catch{return}
                        guard let self,self.visible,self.referenceGeneration==gate,self.hasPausedLine else{return}
                        self.playReference(clip,in:c,taskID:taskID,entry:entry,slow:slow,trigger:"loop",repeatClip:true,then:nil)
                    }
                })
            },onFailure:failed)
            if source==nil {failed()}
        })
    }
}
