import CourseAssistantKit
import Foundation

extension P43Conversation {
    static func makeDevice() -> any RoomVoiceOperating {
        #if DEBUG && targetEnvironment(simulator)
        let args = ProcessInfo.processInfo.arguments
        if let i = args.firstIndex(of: "--p3-course-test"), args.indices.contains(i+1),
           let uuid = UUID(uuidString: args[i+1]), args[i+1] == uuid.uuidString.lowercased(),
           args[i+1] == ProcessInfo.processInfo.environment["P41_UI_SUITE"],
           let payload = ProcessInfo.processInfo.environment["P43_TEST_FINALS"],
           let events = try? JSONDecoder().decode([String].self, from: Data(payload.utf8)) {
            return ControlledRoomInput(events)
        }
        #endif
        return RoomVoiceDevice()
    }
}

#if DEBUG && targetEnvironment(simulator)
/// UI acceptance in a UUID-isolated simulator workspace only. The test supplies
/// device events, never a response, lesson state, or expectations to the host.
@MainActor private final class ControlledRoomInput: RoomVoiceOperating {
    var onInterruption: (() -> Void)?
    var quiet: Bool { callback == nil }
    private var callback: (@MainActor (RoomVoiceEvent) -> Void)?
    private var events: [String]
    init(_ events: [String]) { self.events = events }
    func start(locale: String, silence: Int?, allowed: @escaping @MainActor () -> Bool,
               event: @escaping @MainActor (RoomVoiceEvent) -> Void) {
        guard allowed() else { return }
        if events.first == "#permission" {
            events.removeFirst()
            event(.authorizing)
            event(.authorized)
            return
        }
        callback = event
        event(.listening)
        if let text = events.first, text.hasPrefix("#partial:") {
            events.removeFirst()
            event(.partial(String(text.dropFirst(9))))
        }
    }
    func finish() {
        let send = callback
        callback = nil
        guard !events.isEmpty else {send?(.failed("无输入"));return}
        let text = events.removeFirst()
        send?(.final(String(text.drop(while: { $0 == "~" })), confident: !text.hasPrefix("~")))
    }
    func speak(_ text: String, started: @escaping @MainActor () -> Void, finished: @escaping @MainActor (Bool) -> Void) {
        started()
        finished(true)
    }
    func stop() -> Bool { callback = nil; return true }
}
#endif
