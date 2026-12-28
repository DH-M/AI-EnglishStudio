#if os(iOS) && canImport(Speech)
import Foundation
import AVFAudio
import Speech
import UIKit

/// Non-actor bridge: the render tap runs on the audio engine's thread, never main.
/// A request cannot receive another buffer after close(), even if a queued tap arrives.
private final class PCMBridge12: @unchecked Sendable {
    private let lock = NSLock()
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var lastPulse: TimeInterval = -.infinity
    private let pulse: @MainActor () -> Void
    init(_ request:SFSpeechAudioBufferRecognitionRequest, pulse:@escaping @MainActor () -> Void) {
        self.request=request; self.pulse=pulse
    }
    func close() {
        lock.lock(); let request=self.request; self.request=nil; lock.unlock()
        request?.endAudio()
    }
    func append(_ buffer:AVAudioPCMBuffer) {
        lock.lock(); guard let request else { lock.unlock(); return }
        request.append(buffer)
        var signal=false
        if let data=buffer.floatChannelData?[0], buffer.frameLength>0 {
            var squares:Float=0; var count:Float=0
            for i in stride(from:0,to:Int(buffer.frameLength),by:8) {
                let x=data[i]; squares += x*x; count += 1
            }
            let now=ProcessInfo.processInfo.systemUptime
            // Only a conservative activity hint. Neither speaker identification nor a
            // sufficient basis for sending: final, legible ASR and user grant are required.
            if count>0 && squares/count > 0.00008 && now-lastPulse>=0.20 {
                lastPulse=now; signal=true
            }
        }
        lock.unlock()
        if signal { let pulse=self.pulse; Task { @MainActor in pulse() } }
    }
    func attach(to node:AVAudioInputNode, format:AVAudioFormat) {
        node.installTap(onBus:0,bufferSize:1024,format:format) { [weak self] buffer,_ in self?.append(buffer) }
    }
}

private func recognize12(_ recognizer:SFSpeechRecognizer, _ request:SFSpeechAudioBufferRecognitionRequest,
                         deliver:@escaping @MainActor (VoiceInput12)->Void) -> SFSpeechRecognitionTask {
    recognizer.recognitionTask(with:request) { result,error in
        let event:VoiceInput12
        if let result, result.isFinal {
            let words=result.bestTranscription
            let confident = !words.segments.isEmpty && words.segments.allSatisfy { $0.confidence >= 0.45 }
            event = .final(words.formattedString,confident:confident)
        } else if error != nil { event = .failure(.unavailable) }
        else if let result { event = .partial(result.bestTranscription.formattedString) }
        else { return }
        Task { @MainActor in deliver(event) }
    }
}

@MainActor final class DeviceCourseVoiceIO12: NSObject, CourseVoiceIO12, AVSpeechSynthesizerDelegate {
    var authorizationStage: ((String)->Void)?
    var onInterruption: (() -> Void)?
    private var engine: AVAudioEngine?, recognizer:SFSpeechRecognizer?, task:SFSpeechRecognitionTask?, bridge:PCMBridge12?
    private let synth=AVSpeechSynthesizer()
    private var speechItem:AVSpeechUtterance?, startSpeech:(@MainActor ()->Void)?, finishSpeech:(@MainActor (Bool)->Void)?
    private var audioOwned=false, tapInstalled=false
    private var observers:[NSObjectProtocol]=[]
    private let session=AVAudioSession.sharedInstance()

    override init() {
        super.init()
        synth.delegate=self; synth.usesApplicationAudioSession=true
        let center=NotificationCenter.default
        observers.append(center.addObserver(forName:AVAudioSession.interruptionNotification,object:session,queue:.main) { [weak self] n in
            guard let number=n.userInfo?[AVAudioSessionInterruptionTypeKey] as? NSNumber,
                  AVAudioSession.InterruptionType(rawValue:number.uintValue) == .began else { return }
            MainActor.assumeIsolated { self?.onInterruption?() }
        })
        observers.append(center.addObserver(forName:AVAudioSession.routeChangeNotification,object:session,queue:.main) { [weak self] n in
            guard let number=n.userInfo?[AVAudioSessionRouteChangeReasonKey] as? NSNumber else { return }
            switch AVAudioSession.RouteChangeReason(rawValue:number.uintValue) {
            case .oldDeviceUnavailable,.newDeviceAvailable,.noSuitableRouteForCategory,.routeConfigurationChange:
                MainActor.assumeIsolated { self?.onInterruption?() }
            default: break // our own category switch is not a disconnected device.
            }
        })
        observers.append(center.addObserver(forName:AVAudioSession.mediaServicesWereResetNotification,object:session,queue:.main) { [weak self] _ in
            MainActor.assumeIsolated { self?.onInterruption?() }
        })
    }
    deinit { for item in observers { NotificationCenter.default.removeObserver(item) } }

    private func localRecognizer(_ locale:String, requireAvailable:Bool = true) throws -> SFSpeechRecognizer {
        guard let r=SFSpeechRecognizer(locale:Locale(identifier:locale)), r.supportsOnDeviceRecognition else { throw VoiceProblem12.locale }
        guard !requireAvailable || r.isAvailable else { throw VoiceProblem12.unavailable }
        return r
    }
    var needsPermissionPrompt: Bool {
        SFSpeechRecognizer.authorizationStatus() == .notDetermined || AVAudioApplication.shared.recordPermission == .undetermined
    }
    func authorize(locale:String, stillAllowed:@escaping @MainActor ()->Bool) async throws {
        guard stillAllowed() else { throw VoiceProblem12.cancelled }
        // Authorization may still be undetermined here. Check local-only capability first,
        // but do not use a pre-permission transient availability result to block the prompt.
        _ = try localRecognizer(locale,requireAvailable:false)
        authorizationStage?("正在检查语音识别权限，请在系统提示中选择。")
        let speech:SFSpeechRecognizerAuthorizationStatus
        if SFSpeechRecognizer.authorizationStatus() == .notDetermined {
            speech=await withCheckedContinuation { c in SFSpeechRecognizer.requestAuthorization { c.resume(returning:$0) } }
        } else { speech=SFSpeechRecognizer.authorizationStatus() }
        guard stillAllowed() else { throw VoiceProblem12.cancelled }
        guard speech == .authorized else { throw VoiceProblem12.speechPermission }
        authorizationStage?("正在检查麦克风权限，请在系统提示中选择。")
        let mic=await AVAudioApplication.requestRecordPermission()
        guard stillAllowed() else { throw VoiceProblem12.cancelled }
        guard mic else { throw VoiceProblem12.microphone }
        _ = try localRecognizer(locale)
    }
    private func claim(_ capture:Bool) throws {
        if capture {
            try session.setCategory(.playAndRecord,mode:.default,options:[.defaultToSpeaker,.allowBluetooth])
        } else { try session.setCategory(.playback,mode:.spokenAudio,options:[]) }
        try session.setActive(true); audioOwned=true
    }
    func listen(locale:String, receive:@escaping @MainActor (VoiceInput12)->Void) throws {
        stop()
        guard UIApplication.shared.applicationState == .active else { throw VoiceProblem12.cancelled }
        guard !synth.isSpeaking && !synth.isPaused else { throw VoiceProblem12.output }
        guard SFSpeechRecognizer.authorizationStatus() == .authorized else { throw VoiceProblem12.speechPermission }
        guard AVAudioApplication.shared.recordPermission == .granted else { throw VoiceProblem12.microphone }
        let r=try localRecognizer(locale)
        do {
            try claim(true)
            guard session.isInputAvailable else { throw VoiceProblem12.input }
            let e=AVAudioEngine(); engine=e
            let node=e.inputNode, format=node.outputFormat(forBus:0)
            guard format.sampleRate>0 && format.channelCount>0 else { throw VoiceProblem12.input }
            let request=SFSpeechAudioBufferRecognitionRequest()
            request.requiresOnDeviceRecognition=true; request.shouldReportPartialResults=true
            request.taskHint = .dictation
            let b=PCMBridge12(request,pulse:{ receive(.voiceActivity) }); bridge=b; recognizer=r
            b.attach(to:node,format:format); tapInstalled=true
            task=recognize12(r,request,deliver:receive)
            e.prepare(); try e.start()
            guard e.isRunning else { throw VoiceProblem12.input }
        } catch { stop(); throw error }
    }
    func finishInput() {
        engine?.stop()
        if tapInstalled { engine?.inputNode.removeTap(onBus:0); tapInstalled=false }
        bridge?.close(); bridge=nil
        releaseSession()
    }
    private func releaseSession() {
        if audioOwned {
            do {
                try session.setActive(false,options:.notifyOthersOnDeactivation)
                audioOwned=false
            } catch { /* keep ownership until actual deactivation or a manual retry */ }
        }
    }
    func speak(_ text:String,locale:String,started:@escaping @MainActor ()->Void,
               finished:@escaping @MainActor (Bool)->Void) throws {
        stop()
        let language=text.unicodeScalars.contains { (0x3400...0x9fff).contains(Int($0.value)) } ? "zh" : "en"
        let choices=AVSpeechSynthesisVoice.speechVoices().filter {
            $0.identifier.hasPrefix("com.apple.") && !$0.voiceTraits.contains(.isPersonalVoice) &&
                !$0.voiceTraits.contains(.isNoveltyVoice) && $0.language.lowercased().hasPrefix(language+"-")
        }
        guard let voice=choices.first(where:{ $0.language.caseInsensitiveCompare(locale) == .orderedSame }) ?? choices.first else { throw VoiceProblem12.output }
        do {
            try claim(false)
            let item=AVSpeechUtterance(string:text); item.voice=voice
            speechItem=item; startSpeech=started; finishSpeech=finished; synth.speak(item)
        } catch { stop(); throw error }
    }
    var offlinePracticeQuiescent: Bool {
        !tapInstalled && bridge == nil && task == nil && !(engine?.isRunning ?? false)
            && !synth.isSpeaking && !synth.isPaused && speechItem == nil && !audioOwned
    }
    func stop() {
        let queued = speechItem != nil
        speechItem=nil; startSpeech=nil; finishSpeech=nil
        if queued || synth.isSpeaking || synth.isPaused { synth.stopSpeaking(at:.immediate) }
        finishInput(); task?.cancel(); task=nil; recognizer=nil; engine=nil
    }
    nonisolated func speechSynthesizer(_ synthesizer:AVSpeechSynthesizer,didStart utterance:AVSpeechUtterance) {
        Task { @MainActor [weak self, utterance] in
            guard let self, let current=speechItem, current === utterance else { return }
            startSpeech?()
        }
    }
    nonisolated func speechSynthesizer(_ synthesizer:AVSpeechSynthesizer,didFinish utterance:AVSpeechUtterance) {
        callback(utterance,ok:true)
    }
    nonisolated func speechSynthesizer(_ synthesizer:AVSpeechSynthesizer,didCancel utterance:AVSpeechUtterance) {
        callback(utterance,ok:false)
    }
    nonisolated private func callback(_ finishedItem:AVSpeechUtterance,ok:Bool) {
        Task { @MainActor [weak self, finishedItem] in
            guard let self, let current=speechItem, current === finishedItem else { return }
            let done=finishSpeech; speechItem=nil; startSpeech=nil; finishSpeech=nil
            releaseSession(); done?(ok)
        }
    }
}
#endif
