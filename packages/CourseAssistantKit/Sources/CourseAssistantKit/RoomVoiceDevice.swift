import Foundation

/// Callbacks describe device receipts only. A final event is input to a local
/// conversation decision, never consent to send or record a learning event.
public enum RoomVoiceEvent: Equatable {
    case authorizing, authorized, listening, finishing
    case partial(String), final(String, confident: Bool), failed(String)
}

@MainActor public protocol RoomVoiceOperating: AnyObject {
    var onInterruption: (() -> Void)? { get set }
    var quiet: Bool { get }
    func start(locale: String, silence: Int?, allowed: @escaping @MainActor () -> Bool,
               event: @escaping @MainActor (RoomVoiceEvent) -> Void)
    func finish()
    func speak(_ text: String, started: @escaping @MainActor () -> Void,
               finished: @escaping @MainActor (Bool) -> Void)
    @discardableResult func stop() -> Bool
}

/// One foreground turn. The caller owns the course audio lease and explicitly
/// schedules each subsequent turn after successful output and tail drain.
@MainActor public final class RoomVoiceDevice: RoomVoiceOperating {
    typealias Wake = @MainActor () -> Void
    typealias Timer = @MainActor (Int, @escaping Wake) -> Task<Void, Never>?
    private let io: any CourseVoiceIO12
    private let needsPrompt: () -> Bool
    private let schedule: Timer
    private var generation = UUID(), segment = UUID(), tick = UUID()
    private var authorization: Task<Void, Never>?, timeout: Task<Void, Never>?, silenceTimer: Task<Void, Never>?
    private var allowed: (@MainActor () -> Bool)?
    private var receive: (@MainActor (RoomVoiceEvent) -> Void)?
    private var automatic: Int?
    private var language = "en-US", stable = "", draft = ""
    private var segments = 0
    private var confident = true, heard = false, closing = false
    public var onInterruption: (() -> Void)?
    public var quiet: Bool { io.offlinePracticeQuiescent }

    #if os(iOS) && canImport(Speech)
    public convenience init() {
        let device = DeviceCourseVoiceIO12()
        self.init(io: device, needsPrompt: { device.needsPermissionPrompt })
        device.onInterruption = { [weak self] in
            self?.stop()
            self?.onInterruption?()
        }
    }
    #endif

    init(io: any CourseVoiceIO12, needsPrompt: @escaping () -> Bool,
         schedule: @escaping Timer = { seconds, wake in
             Task { @MainActor in
                 do { try await Task.sleep(for: .seconds(seconds)) } catch { return }
                 wake()
             }
         }) {
        self.io = io
        self.needsPrompt = needsPrompt
        self.schedule = schedule
    }

    @discardableResult public func stop() -> Bool {
        generation = UUID()
        segment = UUID()
        cancelSilence()
        authorization?.cancel()
        authorization = nil
        timeout?.cancel()
        timeout = nil
        allowed = nil
        receive = nil
        draft = ""
        stable = ""
        segments = 0
        closing = false
        confident = true
        io.stop()
        return quiet
    }

    private func end(_ event: RoomVoiceEvent) {
        let callback = receive
        let stopped = stop()
        callback?(stopped ? event : .failed(VoiceProblem12.lost.caption))
    }

    private func check() -> Bool {
        guard receive != nil else { return false }
        guard allowed?() == true else {
            end(.failed(VoiceProblem12.cancelled.caption))
            return false
        }
        return true
    }

    public func start(locale: String, silence: Int?, allowed: @escaping @MainActor () -> Bool,
                      event: @escaping @MainActor (RoomVoiceEvent) -> Void) {
        guard stop(), allowed() else { event(.failed(VoiceProblem12.cancelled.caption)); return }
        guard ["en-US", "zh-CN"].contains(locale) else { event(.failed(VoiceProblem12.locale.caption)); return }
        self.allowed = allowed
        receive = event
        automatic = silence.map { min(20, max(2, $0)) }
        language = locale
        let id = generation, prompt = needsPrompt()
        event(.authorizing)
        guard id == generation else { return }
        authorization = Task { @MainActor [weak self] in
            guard let self, id == generation else { return }
            do {
                try await io.authorize(locale: locale) { [weak self] in
                    self?.generation == id && allowed()
                }
                guard generation == id, check() else { return }
                // A successful permission sheet is not the start gesture.
                if prompt { end(.authorized); return }
                timeout = schedule(55) { [weak self] in
                    guard let self, generation == id, !closing else { return }
                    end(.failed("已到本轮听写时限，没有发送。请核对文字或重新说。"))
                }
                beginSegment()
            } catch {
                guard generation == id else { return }
                end(.failed((error as? VoiceProblem12 ?? .input).caption))
            }
        }
    }

    private func beginSegment() {
        guard check() else { return }
        guard segments < 8 else {
            end(.failed("本轮分段较多，没有发送。请核对听写或分段重说。"))
            return
        }
        segments += 1
        draft = ""
        heard = false
        segment = UUID()
        let part = segment
        do {
            try io.listen(locale: language) { [weak self] input in
                guard let self, segment == part, check() else { return }
                process(input)
            }
            guard segment == part, check() else { return }
            receive?(.listening)
        } catch {
            guard segment == part else { return }
            end(.failed((error as? VoiceProblem12 ?? .input).caption))
        }
    }

    private func cancelSilence() {
        tick = UUID()
        silenceTimer?.cancel()
        silenceTimer = nil
    }

    private func resetSilence() {
        cancelSilence()
        guard !closing, let seconds = automatic, !stable.isEmpty || !draft.isEmpty else { return }
        let pending = tick
        silenceTimer = schedule(seconds) { [weak self] in
            guard let self, tick == pending else { return }
            finish()
        }
    }

    public func finish() {
        guard segments > 0, !closing, check() else { return }
        closing = true
        cancelSilence()
        timeout?.cancel()
        if !heard && draft.isEmpty && !stable.isEmpty {
            end(.final(stable, confident: confident))
            return
        }
        let part = segment
        receive?(.finishing)
        guard part == segment else { return }
        io.finishInput()
        guard part == segment else { return }
        timeout = schedule(4) { [weak self] in
            guard let self, segment == part else { return }
            end(.failed("没有收到最终识别结果。可改听写或重说。"))
        }
    }

    private func joined(_ text: String) -> String {
        [stable, text.trimmingCharacters(in: .whitespacesAndNewlines)]
            .filter { !$0.isEmpty }.joined(separator: language == "zh-CN" ? "" : " ")
    }

    private func process(_ input: VoiceInput12) {
        switch input {
        case .voiceActivity:
            heard = true
            resetSilence()
        case .partial(let text):
            draft = text
            resetSilence()
            receive?(.partial(joined(text)))
        case .failure(let issue):
            end(.failed(issue.caption))
        case let .final(text, reliable):
            guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                end(.failed(VoiceProblem12.noSpeech.caption))
                return
            }
            stable = joined(text)
            confident = confident && reliable && heard
            guard stable.utf8.count <= CourseOutboundPolicyV1.maxQuestionBytes else {
                end(.final(stable, confident: false))
                return
            }
            if closing { end(.final(stable, confident: confident)); return }

            // An early recognizer final seals only its segment. Neither a pause
            // nor a system segment boundary can submit a manual long turn.
            segment = UUID()
            io.stop()
            guard quiet else { end(.failed(VoiceProblem12.lost.caption)); return }
            let id = generation
            receive?(.partial(stable))
            guard id == generation else { return }
            beginSegment()
            if id == generation { resetSilence() }
        }
    }

    public func speak(_ text: String, started: @escaping @MainActor () -> Void,
                      finished: @escaping @MainActor (Bool) -> Void) {
        guard stop(), !text.isEmpty else { finished(false); return }
        let id = generation
        timeout = schedule(45) { [weak self] in
            guard let self, generation == id else { return }
            stop()
            finished(false)
        }
        play(Self.parts(text)[...], first: true, started: started, finished: finished)
    }

    /// Speak English insertions in teacher explanations with an English voice.
    static func parts(_ text: String) -> [String] {
        var parts = [String](), chunk = ""
        var chinese: Bool?
        for c in text {
            if c.isLetter {
                let next = c.unicodeScalars.contains { (0x3400...0x9fff).contains(Int($0.value)) }
                if let chinese, chinese != next { parts.append(chunk); chunk = "" }
                chinese = next
            }
            chunk.append(c)
        }
        if !chunk.isEmpty { parts.append(chunk) }
        return parts
    }

    private func play(_ parts: ArraySlice<String>, first: Bool, started: @escaping @MainActor () -> Void,
                      finished: @escaping @MainActor (Bool) -> Void) {
        guard let line = parts.first else { finished(stop()); return }
        segment = UUID()
        let id = segment
        var began = false
        let language = line.unicodeScalars.contains { (0x3400...0x9fff).contains(Int($0.value)) } ? "zh-CN" : "en-US"
        do {
            try io.speak(line, locale: language, started: { [weak self] in
                guard self?.segment == id, !began else { return }
                began = true
                if first { started() }
            }, finished: { [weak self] success in
                guard let self, segment == id else { return }
                guard began && success && quiet else { stop(); finished(false); return }
                play(parts.dropFirst(), first: false, started: started, finished: finished)
            })
        } catch {
            guard segment == id else { return }
            stop()
            finished(false)
        }
    }
}
