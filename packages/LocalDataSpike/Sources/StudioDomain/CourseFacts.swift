import Foundation

/// Authored teaching intent, not a synonym for the display/media kind.
public enum CourseActivityMode: String, Codable, CaseIterable, Sendable {
    case discover, understand, imitate, recognize, recall, apply, transfer, review
}

/// Observations only. A selected answer, a finished playback and an oral attempt are not assessments.
public enum CourseAction: String, Codable, Sendable {
    case playedModel, selectedCorrect, selectedIncorrect, usedHint, revealedAnswer, skipped
    case followedAlong, independentlyExpressed, recorded, beganRecall, answeredAfterReveal
    case respondedWithSupport, transferred
}

public struct CourseFact: Sendable, Equatable {
    public let eventID, attemptID: UUID
    public let packID, lessonID, itemID: String
    public let version: Int
    public let action: CourseAction
    public let choiceIndex: Int?
    public let occurredAt: Date
    public init(eventID: UUID = UUID(), attemptID: UUID, packID: String, version: Int,
                lessonID: String, itemID: String, action: CourseAction, choiceIndex: Int? = nil, occurredAt: Date = Date()) {
        self.eventID = eventID; self.attemptID = attemptID; self.packID = packID; self.version = version
        self.choiceIndex = choiceIndex
        self.lessonID = lessonID; self.itemID = itemID; self.action = action; self.occurredAt = occurredAt
    }
}
public protocol CourseEvidenceRepository: Sendable {
    func recordCourseFact(_ fact: CourseFact) throws
}
