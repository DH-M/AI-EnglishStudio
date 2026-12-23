import Foundation
import StudioDomain

extension P42FormalState.Hearing {
    /// The asset ID names the authored reference; source is the actual output path.
    /// Recovery may happen under a newer pack than the original playback request.
    func observation(_ kind:String, reason:String = "") -> ListeningFact {
        var meta:[String:Any]=["token":token.uuidString,"clip":clipID,"entry":entry,"trigger":trigger,
            "requestedRate":requestedRate,"source":source ?? "unknown","actualRate":actualRate ?? 0,"reason":reason]
        if let originCourseVersion { meta["originCourseVersion"]=originCourseVersion }
        let bytes=(try? JSONSerialization.data(withJSONObject:meta,options:[.sortedKeys])) ?? Data()
        return ListeningFact(attemptID:originAttempt ?? attempt,taskID:taskID,kind:kind,
                             detail:String(decoding:bytes,as:UTF8.self))
    }
}

extension P42FormalState {
    /// Only use in an explicit CAS save against this session, or defer its fact until
    /// the next deliberate action. A read-only menu never consumes the stored token.
    mutating func consumeInterruptedPlayback(reason:String) -> ListeningFact? {
        guard let h=attempt.active else { return nil }
        attempt.active=nil
        return h.observation("audioInterrupted",reason:reason)
    }
}
