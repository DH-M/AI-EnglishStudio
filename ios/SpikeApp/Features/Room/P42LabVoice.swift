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

    func silence(_ session: P42Session) {
        epoch = UUID()
        wait?.cancel(); wait = nil
        looping = false; output.stop()
        if session.snapshot.pendingAudio != nil { session.interrupt() }
        status = "idle"
    }

    func prompt(_ text: String, in session: P42Session, slow: Bool = false, replay: Bool = false) {
        silence(session)
        guard let token = session.playbackBegan(slow: slow, replay: replay) else { return }
        let live = epoch
        status = "playing"
        var provenSource = "bundled"
        let source = output.playLine(text, accent: "en-US", clip: P42AudioClips.data(for: text), rate: slow ? CourseVoice.prototypeSlowRate : 1,
            onFinished: { [weak self, weak session] in
                guard let self, let session, self.epoch == live, session.snapshot.pendingAudio == token else { return }
                session.playbackFinished(token, source: provenSource)
                self.status = session.failure == nil ? "finished" : "failed"
            }, onFailure: { [weak self, weak session] in
                guard let self, let session, self.epoch == live else { return }
                session.playbackFailed(token); self.status = "failed"
            })
        if source == nil { session.playbackFailed(token); status = "failed" }
        else if source == .installedVoice { provenSource = "installedVoice" }
    }

    func preview(_ text: String, in session: P42Session, repeating: Bool = false, then: (() -> Void)? = nil) {
        silence(session)
        looping = repeating
        playPreview(text, epoch: epoch, repeating: repeating, then: then)
    }

    private func playPreview(_ text: String, epoch live: UUID, repeating: Bool, then: (() -> Void)?) {
        guard live == epoch else { return }
        status = "playing"
        let source = output.playLine(text, accent: "en-US", clip: P42AudioClips.data(for: text), onFinished: { [weak self] in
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
            self.looping = false; self.status = "failed"
        })
        if source == nil { status = "failed"; looping = false }
    }
}
