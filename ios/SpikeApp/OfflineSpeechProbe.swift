import Combine
import Foundation
import Speech

/// Explicitly invoked, on-device-only recognition of an already saved probe recording.
/// It never changes the input, stores a transcript, or starts microphone capture.
@MainActor
final class OfflineSpeechProbe: ObservableObject {
    enum State: Equatable {
        case idle
        case requestingPermission
        case recognizing
        case recognized(String)
        case unavailable
        case permissionDenied
        case failed
        case timedOut
        case cancelled
    }

    @Published private(set) var state: State = .idle

    var isBusy: Bool {
        state == .requestingPermission || state == .recognizing
    }

    private struct Attempt {
        let id = UUID()
        let fileURL: URL
    }

    private enum ResultEvent: Sendable {
        case completed(String)
        case failed
    }

    private var attempt: Attempt?
    private var requestingSystemPermission = false
    private var recognizer: SFSpeechRecognizer?
    private var recognitionTask: SFSpeechRecognitionTask?
    private var deadlineTask: Task<Void, Never>?

    /// Call only in response to the user's "recognize" action; pass a published .m4a URL.
    func start(fileURL: URL) {
        guard !isBusy else { return }
        guard Self.isCommittedRecording(fileURL) else {
            state = .failed
            return
        }
        // The usage description is required even when no audio is sent to a server.
        guard let purpose = Bundle.main.object(forInfoDictionaryKey: "NSSpeechRecognitionUsageDescription") as? String,
              !purpose.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              let recognizer = SFSpeechRecognizer(locale: Locale(identifier: "en-US")),
              recognizer.supportsOnDeviceRecognition else {
            state = .unavailable
            return
        }
        let attempt = Attempt(fileURL: fileURL)
        self.attempt = attempt
        self.recognizer = recognizer

        switch SFSpeechRecognizer.authorizationStatus() {
        case .authorized:
            begin(attempt, using: recognizer)
        case .notDetermined:
            state = .requestingPermission
            // A previous app request may have been cancelled while the iOS prompt remains.
            guard !requestingSystemPermission else { return }
            requestingSystemPermission = true
            SFSpeechRecognizer.requestAuthorization { @Sendable [weak self] authorization in
                let allowed = authorization == .authorized
                Task { @MainActor [weak self] in self?.authorizationReturned(allowed: allowed) }
            }
        case .denied, .restricted:
            finish(.permissionDenied)
        @unknown default:
            finish(.unavailable)
        }
    }

    /// Stops recognition (or ignores the eventual answer to a visible system prompt).
    func cancel() {
        guard attempt != nil else { return }
        finish(.cancelled)
    }

    /// Call when the recording selection changes or the probe page is exited.
    func reset() {
        finish(.idle)
    }

    private func authorizationReturned(allowed: Bool) {
        requestingSystemPermission = false
        guard state == .requestingPermission, let attempt, let recognizer else { return }
        guard allowed else {
            finish(.permissionDenied)
            return
        }
        begin(attempt, using: recognizer)
    }

    private func begin(_ attempt: Attempt, using recognizer: SFSpeechRecognizer) {
        guard Self.isCommittedRecording(attempt.fileURL) else {
            finish(.failed)
            return
        }
        // If this locale/device cannot honor the local-only flag, do not create a task.
        guard recognizer.isAvailable, recognizer.supportsOnDeviceRecognition else {
            finish(.unavailable)
            return
        }

        let request = SFSpeechURLRecognitionRequest(url: attempt.fileURL)
        request.requiresOnDeviceRecognition = true
        request.shouldReportPartialResults = false
        let id = attempt.id
        state = .recognizing

        recognitionTask = recognizer.recognitionTask(with: request) { @Sendable [weak self] result, error in
            // Extract only values that can safely cross into the main actor.
            let event: ResultEvent
            if error != nil {
                event = .failed
            } else if let result, result.isFinal {
                event = .completed(result.bestTranscription.formattedString)
            } else {
                return
            }
            Task { @MainActor [weak self] in self?.receive(event, id: id) }
        }
        // This bounds processing, not the time the user can take to answer a system prompt.
        deadlineTask = Task { @MainActor [weak self] in
            do {
                try await Task.sleep(for: .seconds(20))
            } catch {
                return
            }
            guard let self, self.attempt?.id == id else { return }
            self.finish(.timedOut)
        }
    }

    private func receive(_ event: ResultEvent, id: UUID) {
        guard attempt?.id == id, state == .recognizing else { return }
        switch event {
        case .completed(let text):
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            finish(trimmed.isEmpty ? .failed : .recognized(trimmed))
        case .failed:
            finish(.failed)
        }
    }

    private func finish(_ finalState: State) {
        // Invalidate late success/error callbacks before cancelling the underlying work.
        attempt = nil
        deadlineTask?.cancel()
        deadlineTask = nil
        recognitionTask?.cancel()
        recognitionTask = nil
        recognizer = nil
        state = finalState
    }

    private static func isCommittedRecording(_ url: URL) -> Bool {
        guard url.isFileURL, url.pathExtension.lowercased() == "m4a",
              let info = try? url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
        else { return false }
        return info.isRegularFile == true && info.isSymbolicLink != true
            && (info.fileSize ?? 0) > 0
    }
}
