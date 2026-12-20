import AVFoundation
import Combine
import Foundation

/// Course media is separate from the learner's recordings. No recognizer, microphone
/// permission, network client, voice download, or P0 recording is involved.
@MainActor
final class CourseVoice: NSObject, ObservableObject, AVAudioPlayerDelegate, AVSpeechSynthesizerDelegate {
    @Published private(set) var message: String?
    private var audio: AVAudioPlayer?
    private let synth = AVSpeechSynthesizer()
    private var utterance: AVSpeechUtterance?
    private var ownsSession = false
    private var finished: (() -> Void)?

    /// Drop the receipt before stopping. A late AVFoundation callback from a
    /// cancelled/replaced request must never unlock a different activity.

    private let availableVoices: () -> [AVSpeechSynthesisVoice]
    init(availableVoices: @escaping () -> [AVSpeechSynthesisVoice] = { AVSpeechSynthesisVoice.speechVoices() }) {
        self.availableVoices = availableVoices
        super.init()
        synth.delegate = self
        synth.usesApplicationAudioSession = true
    }
    func stop(clearMessage: Bool = true) {
        finished = nil
        let a = audio
        audio = nil
        a?.stop()
        utterance = nil
        if synth.isSpeaking { synth.stopSpeaking(at: .immediate) }
        releaseSession()
        if clearMessage { message = nil }
    }
    private func releaseSession() {
        if ownsSession {
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
            ownsSession = false
        }
    }
    private func activateSession() -> Bool {
        if ownsSession { return true }
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playback, mode: .spokenAudio)
            try session.setActive(true)
            ownsSession = true
            return true
        } catch {
            message = "Audio output is unavailable. You can still read and study."
            return false
        }
    }
    func speak(_ english: String, accent: String, clip: Data?, onFinished: (() -> Void)? = nil) {
        stop()
        if let clip, let decoded = try? AVAudioPlayer(data: clip), decoded.duration > 0 {
            guard activateSession() else { return }
            decoded.delegate = self
            audio = decoded
            if decoded.prepareToPlay(), decoded.play() {
                finished = onFinished
                message = "Playing course audio."
                return
            }
            audio = nil
        }
        // Select a voice actually enumerated by this device. Never request a
        // downloadable voice or default to a language different from the pack.
        let voices = availableVoices().filter {
            $0.language.caseInsensitiveCompare(accent) == .orderedSame &&
                $0.identifier.hasPrefix("com.apple.") && !$0.voiceTraits.contains(.isPersonalVoice) &&
                !$0.voiceTraits.contains(.isNoveltyVoice)
        }
        guard let voice = voices.sorted(by: { $0.quality.rawValue > $1.quality.rawValue }).first else {
            releaseSession()
            message = "No local voice for \(accent) is available. You can still read this card."
            return
        }
        guard activateSession() else { return }
        let u = AVSpeechUtterance(string: english)
        u.voice = voice
        u.rate = AVSpeechUtteranceDefaultSpeechRate * 0.9
        utterance = u
        finished = onFinished
        synth.speak(u)
        message = "Using the local \(accent) voice."
    }
    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        Task { @MainActor in
            guard self.audio === player else { return }
            self.audio = nil
            self.releaseSession()
            let callback = self.finished
            self.finished = nil
            if flag { callback?() }
            self.message = flag ? "Course audio finished." : "Course audio stopped. Tap Listen to try again."
        }
    }
    nonisolated func audioPlayerDecodeErrorDidOccur(_ player: AVAudioPlayer, error: Error?) {
        Task { @MainActor in
            guard self.audio === player else { return }
            self.stop()
            self.message = "Course audio could not be decoded. Try the device voice instead."
        }
    }
    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel u: AVSpeechUtterance) {
        Task { @MainActor in
            guard self.utterance === u else { return }
            self.utterance = nil
            self.releaseSession()
            self.finished = nil
            self.message = "Device voice stopped."
        }
    }
    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish u: AVSpeechUtterance) {
        Task { @MainActor in
            guard self.utterance === u else { return }
            self.utterance = nil
            self.releaseSession()
            let callback = self.finished
            self.finished = nil
            callback?()
            self.message = "Device voice finished."
        }
    }
}
