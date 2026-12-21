import AVFoundation
import Combine
import Foundation

/// Prompt receipts are issued only for a live task prompt, never an explanation,
/// word card, countdown, demonstration or chunk loop.
@MainActor
final class P42LabVoice: ObservableObject {
    private let output = CourseVoice()
    private var epoch = UUID()
    private var wait: Task<Void, Never>?
    @Published private(set) var status = "idle"
    @Published private(set) var looping = false
    @Published private(set) var previewSource: String?

    func silence(_ session: P42Session, reason: P42InterruptionReason = .userAction) {
        epoch = UUID()
        wait?.cancel(); wait = nil
        looping = false; output.stop()
        if session.snapshot.pendingAudio != nil { session.interrupt(reason: reason) }
        status = "idle"; previewSource = nil
    }

    func prompt(_ text: String, in session: P42Session, slow: Bool = false, trigger: P42PlaybackTrigger = .primary) {
        silence(session)
        guard let token = session.playbackBegan(slow: slow, trigger: trigger) else { return }
        let live = epoch
        status = "playing"
        var reportedSource: String?
        let source = output.playLine(text, accent: "en-US", clip: P42AudioClips.data(for: text), rate: slow ? CourseVoice.prototypeSlowRate : 1,
            onStarted: { [weak self, weak session] source, rate in
                guard let self, let session, self.epoch == live, session.snapshot.pendingAudio == token else { return }
                let name = source == .bundled ? "bundled" : "installedVoice"
                guard session.playbackStarted(token, source: name, rate: Double(rate)) else {
                    self.silence(session); self.status = "failed"; return
                }
                reportedSource = name
            }, onFinished: { [weak self, weak session] in
                guard let self, let session, self.epoch == live, session.snapshot.pendingAudio == token else { return }
                guard let reportedSource else {
                    session.playbackFailed(token); self.status = "failed"; return
                }
                session.playbackFinished(token, source: reportedSource)
                self.status = session.failure == nil ? "finished" : "failed"
            }, onFailure: { [weak self, weak session] in
                guard let self, let session, self.epoch == live, session.snapshot.pendingAudio == token else { return }
                session.playbackFailed(token); self.status = "failed"
            })
        if source == nil { session.playbackFailed(token); status = "failed" }
    }

    func preview(_ text: String, in session: P42Session, repeating: Bool = false,
                 onStart: (() -> Bool)? = nil, then: (() -> Void)? = nil) {
        silence(session)
        guard session.failure == nil else { return }
        looping = repeating
        playPreview(text, epoch: epoch, repeating: repeating, onStarted: { [weak self, weak session] in
            guard let self, let session, let onStart, !onStart() else { return }
            self.silence(session)
        }, then: then)
    }

    private func playPreview(_ text: String, epoch live: UUID, repeating: Bool,
                             onStarted: (() -> Void)? = nil, then: (() -> Void)?) {
        guard live == epoch else { return }
        status = "playing"
        let source = output.playLine(text, accent: "en-US", clip: P42AudioClips.data(for: text),
            onStarted: { [weak self] source, _ in
                guard let self, live == self.epoch else { return }
                self.previewSource = source == .bundled ? "随包音频" : "iPhone 系统语音"
                onStarted?()
            }, onFinished: { [weak self] in
            guard let self, live == self.epoch else { return }
            self.status = "idle"
            if repeating {
                self.wait = Task { @MainActor [weak self] in
                    try? await Task.sleep(nanoseconds: 1_000_000_000)
                    guard !Task.isCancelled, let self, self.epoch == live else { return }
                    self.playPreview(text, epoch: live, repeating: true, then: nil)
                }
            } else { then?() }
        }, onFailure: { [weak self] in
            guard let self, live == self.epoch else { return }
            self.looping = false; self.status = "failed"; self.previewSource = nil
        })
        if source == nil { status = "failed"; looping = false; previewSource = nil }
    }
}
