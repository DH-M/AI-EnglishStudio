import AVFoundation
import Combine
import Foundation

enum CourseVoiceSource: Equatable { case bundled, installedVoice }

/// Course media is separate from the learner's recordings. No recognizer, microphone
/// permission, network client, voice download, or P0 recording is involved.
@MainActor
final class CourseVoice: NSObject, ObservableObject, AVAudioPlayerDelegate, AVSpeechSynthesizerDelegate {
    @Published private(set) var message: String?
    static let prototypeSlowRate: Float = 0.8
    private var audio: AVAudioPlayer?
    /// Read the active player, not the requested hint, for audio diagnostics and tests.
    var currentBundledRate: Float? { audio.map { $0.rate } }
    /// Timing tests sample real decoded media position, excluding setup and delegate latency.
    var currentBundledTime: TimeInterval? { audio?.currentTime }
    private let synth = AVSpeechSynthesizer()
    private var utterance: AVSpeechUtterance?
    private let outputOwner = UUID()
    private var ownsSession = false
    private var started: ((CourseVoiceSource, Float) -> Void)?
    private var finished: (() -> Void)?
    private var failed: (() -> Void)?

    private let availableVoices: () -> [AVSpeechSynthesisVoice]
    init(availableVoices: @escaping () -> [AVSpeechSynthesisVoice] = { AVSpeechSynthesisVoice.speechVoices() }) {
        self.availableVoices = availableVoices
        super.init()
        synth.delegate = self
        synth.usesApplicationAudioSession = true
    }
    /// Invalidate the receipt before stopping; stale delegates cannot unlock another activity.
    func stop(clearMessage: Bool = true) {
        started = nil
        finished = nil
        failed = nil
        let a = audio
        audio = nil
        a?.stop()
        utterance = nil
        if synth.isSpeaking { synth.stopSpeaking(at: .immediate) }
        releaseSession()
        if clearMessage { message = nil }
    }
    // Opt-in P4.2 continuation: preserve token and the same actual media position.
    // Prior callers keep stop/replay behavior and do not opt in.
    func pauseActiveLine() -> Bool {
        if let a = audio, a.isPlaying { a.pause(); return true }
        if utterance != nil && synth.isSpeaking { return synth.pauseSpeaking(at:.immediate) }
        return false
    }
    func continueActiveLine() -> Bool {
        if let a = audio, !a.isPlaying {
            // An optional reference player may have deactivated the shared session.
            do { try AVAudioSession.sharedInstance().setActive(true) } catch { return false }
            return a.play()
        }
        if utterance != nil && synth.isPaused {
            do { try AVAudioSession.sharedInstance().setActive(true) } catch { return false }; return synth.continueSpeaking()
        }
        return false
    }
    private func releaseSession() {
        if ownsSession {
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
            ownsSession = false
            StudioCourseOutput12.end(outputOwner)
        }
    }
    private func activateSession() -> Bool {
        if ownsSession { return true }
        StudioCourseOutput12.begin(outputOwner){[weak self] in self?.stop()}
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playback, mode: .spokenAudio)
            try session.setActive(true)
            ownsSession = true
            return true
        } catch {
            StudioCourseOutput12.end(outputOwner)
            message = "Audio output is unavailable. You can still read and study."
            return false
        }
    }
    func speak(_ english: String, accent: String, clip: Data?, onFinished: (() -> Void)? = nil) {
        _ = playLine(english, accent: accent, clip: clip, onFinished: onFinished, onFailure: nil)
    }

    /// Same local media pipeline as P3.1, with an explicit source and negative receipt
    /// for a caller that sequences actual, successfully finished lines.
    func playLine(_ english: String, accent: String, clip: Data?, rate: Float = 1.0,
                  onStarted: ((CourseVoiceSource, Float) -> Void)? = nil,
                  onFinished: (() -> Void)?, onFailure: (() -> Void)?) -> CourseVoiceSource? {
        stop()
        // Only the two reviewed rates; existing callers retain unmodified normal playback.
        let rateScale: Float = rate == Self.prototypeSlowRate ? Self.prototypeSlowRate : 1.0
        if let clip, let decoded = try? AVAudioPlayer(data: clip), decoded.duration > 0 {
            guard activateSession() else { return nil }
            if rateScale != 1.0 {
                decoded.enableRate = true
                decoded.rate = rateScale
            }
            decoded.delegate = self
            audio = decoded
            if decoded.prepareToPlay(), decoded.play() {
                finished = onFinished
                failed = onFailure
                message = "Playing course audio."
                onStarted?(.bundled, decoded.rate)
                return .bundled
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
            return nil
        }
        guard activateSession() else { return nil }
        let u = AVSpeechUtterance(string: english)
        u.voice = voice
        u.rate = AVSpeechUtteranceDefaultSpeechRate * 0.9 * rateScale
        utterance = u
        started = onStarted
        finished = onFinished
        failed = onFailure
        synth.speak(u)
        message = "Using the local \(accent) voice."
        return .installedVoice
    }
    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        Task { @MainActor in
            guard self.audio === player else { return }
            self.audio = nil
            self.releaseSession()
            let callback = flag ? self.finished : self.failed
            self.finished = nil
            self.failed = nil
            self.message = flag ? "Course audio finished." : "Course audio stopped. Tap Listen to try again."
            callback?()
        }
    }
    nonisolated func audioPlayerDecodeErrorDidOccur(_ player: AVAudioPlayer, error: Error?) {
        Task { @MainActor in
            guard self.audio === player else { return }
            let callback = self.failed
            self.stop()
            self.message = "Course audio could not be decoded. Try the device voice instead."
            callback?()
        }
    }
    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didStart u: AVSpeechUtterance) {
        Task { @MainActor in
            guard self.utterance === u else { return }
            let callback = self.started
            self.started = nil
            callback?(.installedVoice, u.rate)
        }
    }
    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel u: AVSpeechUtterance) {
        Task { @MainActor in
            guard self.utterance === u else { return }
            self.utterance = nil
            self.releaseSession()
            let callback = self.failed
            self.started = nil
            self.finished = nil
            self.failed = nil
            self.message = "Device voice stopped."
            callback?()
        }
    }
    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish u: AVSpeechUtterance) {
        Task { @MainActor in
            guard self.utterance === u else { return }
            self.utterance = nil
            self.releaseSession()
            let callback = self.finished
            self.started = nil
            self.finished = nil
            self.failed = nil
            self.message = "Device voice finished."
            callback?()
        }
    }
}
