import Foundation

/// A local, dismissible practice suggestion, not a score or diagnosis. The task is
/// interpreted by the current course; no withdrawn task is silently substituted.
public struct ListeningReviewItem: Equatable, Sendable {
    public let taskID: String
    /// Stable values in priority order: marked, afterDemo, correctedError, assisted, repeatedReplay.
    public let reason: String
    public init(taskID: String, reason: String) {
        self.taskID = taskID
        self.reason = reason
    }
}

/// Read-only history access for challenge and revisit screens. Changes use the existing
/// ListeningRepository transaction so a checkpoint and its facts cannot diverge.
public protocol ListeningPracticeHistoryRepository: Sendable {
    func listeningReviewQueue(profileID: String, validTaskIDs: Set<String>) throws -> [ListeningReviewItem]
    func listeningPracticedTaskIDs(profileID: String, validTaskIDs: Set<String>) throws -> Set<String>
}
