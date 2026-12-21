import AVFoundation
import Combine
import Foundation

enum RoomAudioState: String { case idle, playing, finished, unavailable, paused }

enum RoomLine: String, CaseIterable {
    case welcome, room, help, look, desk, book, cup

    var text: String {
        switch self {
        case .welcome: "Hi! Come in."
        case .room: "This is my room."
        case .help: "Can you help me?"
        case .look: "Look!"
        case .desk: "A desk."
        case .book: "A book."
        case .cup: "A cup."
        }
    }
    var object: RoomObject? { RoomObject(rawValue: rawValue) }
    func bytes(bundle: Bundle = .main) -> Data? {
        guard let url = bundle.url(forResource: rawValue, withExtension: "m4a", subdirectory: "Courses/p41-room") else { return nil }
        return try? Data(contentsOf: url)
    }
}

@MainActor
protocol RoomSpeaking: AnyObject {
    func stop()
    func play(_ line: RoomLine, ended: @escaping () -> Void, failed: @escaping () -> Void) -> CourseVoiceSource?
}

@MainActor
private final class RoomLocalSpeaker: RoomSpeaking {
    private let voice = CourseVoice()
    func stop() { voice.stop() }
    func play(_ line: RoomLine, ended: @escaping () -> Void, failed: @escaping () -> Void) -> CourseVoiceSource? {
        voice.playLine(line.text, accent: "en-US", clip: line.bytes(), onFinished: ended, onFailure: failed)
    }
}

/// Only S01–S03 are live here. A bookmark is not evidence of hearing, understanding
/// or speaking. There is no microphone, transcript, automatic input or timer.
@MainActor
final class RoomSession: ObservableObject {
    let mode: RoomMode
    @Published private(set) var step: RoomStep
    @Published private(set) var selection: RoomObject?
    @Published private(set) var firstLook: Bool
    @Published private(set) var highlighted: RoomObject?
    @Published private(set) var spokenText: String?
    @Published private(set) var audioState: RoomAudioState = .idle
    @Published private(set) var usingDeviceVoice = false
    @Published private(set) var checkpointMessage: String?

    private let speaker: any RoomSpeaking
    private let store: RoomCheckpointStore
    private var model: RoomCheckpoint
    private var saved: RoomCheckpoint?
    private var wasRestored = false
    private var entered = false
    private var generation: UInt64 = 0
    private var observers: [NSObjectProtocol] = []
    private static let welcome: [RoomLine] = [.welcome, .room, .help]
    private static let observe: [RoomLine] = [.look, .desk, .book, .cup]

    init(mode: RoomMode, store: RoomCheckpointStore = .init(), speaker: (any RoomSpeaking)? = nil) {
        self.mode = mode
        self.store = store
        self.speaker = speaker ?? RoomLocalSpeaker()
        var initial = RoomCheckpoint.fresh()
        var readWarning: String?
        if mode == .guided {
            do {
                if let existing = try store.read() {
                    initial = existing
                    saved = existing
                    wasRestored = existing.began
                }
            } catch {
                readWarning = "无法读取此前的位置。可临时体验，原记录不会被覆盖。"
            }
        } else { initial.step = .explore }
        model = initial
        step = initial.step
        selection = initial.step == .explore ? initial.selection : nil
        firstLook = initial.firstLook
        checkpointMessage = readWarning
        if wasRestored {
            // A script cue or the selected object's spelling may be deliberately revealed.
            // Merely restoring this UI text is not an audio start/completion receipt.
            switch initial.step {
            case .welcome: spokenText = Self.welcome[min(initial.cue, Self.welcome.count - 1)].text
            case .observe: spokenText = Self.observe[initial.cue].text
            case .explore: spokenText = initial.selection.flatMap { RoomLine(rawValue: $0.rawValue)?.text }
            case .finished: break
            }
        }
        let nc = NotificationCenter.default
        observers.append(nc.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] note in
            let kind = (note.userInfo?[AVAudioSessionInterruptionTypeKey] as? NSNumber)?.uintValue
            if kind == AVAudioSession.InterruptionType.began.rawValue {
                Task { @MainActor in self?.pause() }
            }
        })
        observers.append(nc.addObserver(forName: AVAudioSession.routeChangeNotification, object: nil, queue: .main) { [weak self] note in
            guard let value = (note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? NSNumber)?.uintValue,
                  let reason = AVAudioSession.RouteChangeReason(rawValue: value),
                  [.oldDeviceUnavailable, .newDeviceAvailable, .noSuitableRouteForCategory, .override].contains(reason) else { return }
            Task { @MainActor in self?.pause() }
        })
    }

    deinit { observers.forEach { NotificationCenter.default.removeObserver($0) } }

    func enter() {
        guard !entered else { return }
        entered = true
        guard mode == .guided else { return }
        if wasRestored {
            if step == .welcome || step == .observe { audioState = .paused }
            return
        }
        model.began = true
        persist()
        replay()
    }

    func pause() {
        guard audioState == .playing else { return }
        invalidate()
        audioState = .paused
    }

    func replay() {
        switch step {
        case .welcome, .observe:
            let lines = step == .welcome ? Self.welcome : Self.observe
            let i = lines.indices.contains(model.cue) ? model.cue : 0
            play(lines[i], cue: i)
        case .explore:
            if let object = selection, let line = RoomLine(rawValue: object.rawValue) { play(line, cue: nil) }
        case .finished: break
        }
    }

    func select(_ object: RoomObject) {
        guard let line = RoomLine(rawValue: object.rawValue) else { return }
        if step == .observe {
            // Interrupt Sam for an object phrase; this independent playback must NOT finish
            // the pending guided cue or move its checkpoint. Replay resumes that cue.
            play(line, cue: nil)
            return
        }
        guard step == .explore else { return }
        selection = object
        model.selection = object
        if mode == .guided { persist() }
        play(line, cue: nil)
    }

    func continueGuide() {
        guard mode == .guided else { return }
        switch step {
        case .welcome: move(to: .observe)
        case .observe: move(to: .explore)
        case .explore: move(to: firstLook ? .observe : .finished)
        case .finished: break
        }
    }

    func enterDiscovery() {
        guard mode == .guided, step == .welcome else { return }
        move(to: .explore, firstLook: true)
    }

    func showIntroduction() {
        guard mode == .guided, step == .explore else { return }
        move(to: .observe)
    }

    func restartGuide() {
        guard mode == .guided else { return }
        do {
            guard step == .finished, let saved else { throw RoomCheckpointStore.Failure.changed }
            let next = try store.startOver(replacing: saved)
            model = next
            self.saved = next
            model.began = true
            wasRestored = false
            move(to: .welcome)
        } catch {
            checkpointMessage = "既有记录未更改，暂时无法开始新的引导。"
        }
    }

    private func invalidate() {
        generation &+= 1
        speaker.stop()
        highlighted = nil
        usingDeviceVoice = false
    }

    private func move(to next: RoomStep, firstLook: Bool = false) {
        invalidate()
        audioState = .idle
        spokenText = nil
        model.step = next
        model.cue = 0
        model.firstLook = firstLook
        // Keep the finished round's last explicitly selected object in its history
        // without turning it into a learning result or exposing it in the finish UI.
        if next != .finished { model.selection = nil }
        step = next
        selection = nil
        self.firstLook = firstLook
        persist()
        if next == .welcome || next == .observe { replay() }
    }

    private func persist() {
        guard mode == .guided else { return }
        do {
            try store.save(model, replacing: saved)
            saved = model
            checkpointMessage = nil
        } catch {
            checkpointMessage = "本次位置暂未保存。可以继续体验；已有进度没有被覆盖。"
        }
    }

    private func play(_ line: RoomLine, cue: Int?) {
        invalidate()
        let token = generation
        let expected = step
        spokenText = line.text
        highlighted = line.object
        audioState = .playing
        let source = speaker.play(line, ended: { [weak self] in
            guard let self, self.generation == token, self.step == expected, self.audioState == .playing else { return }
            self.audioState = .finished
            self.highlighted = nil
            guard let cue, expected == .welcome || expected == .observe else { return }
            let lines = expected == .welcome ? Self.welcome : Self.observe
            if cue + 1 < lines.count {
                self.model.cue = cue + 1
                self.persist()
                self.play(lines[cue + 1], cue: cue + 1)
            } else if expected == .observe {
                self.move(to: .explore)
            } else {
                self.model.cue = lines.count
                self.persist() // invitation waits for an explicit decision
            }
        }, failed: { [weak self] in
            guard let self, self.generation == token, self.audioState == .playing else { return }
            self.highlighted = nil
            self.audioState = .unavailable
        })
        guard generation == token, audioState == .playing else { return }
        usingDeviceVoice = source == .installedVoice
        if source == nil {
            highlighted = nil
            audioState = .unavailable
        }
    }
}
