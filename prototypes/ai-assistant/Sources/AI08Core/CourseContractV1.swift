import Foundation

// MARK: Local host boundary. These values deliberately do NOT conform to Encodable.
// The course owns this context; the assistant never fetches it from the learning store.
public enum AssistantAvailability: Equatable, Sendable {
    case disabled, unconfigured, ready, offline, recordingBusy
}

public struct HostContextToken: Equatable, Hashable, Sendable {
    public let pageID: UUID
    public let sessionID: UUID
    public let attemptID: UUID?
    public let revision: Int
    public let presentation: Int

    public init(pageID: UUID, sessionID: UUID, attemptID: UUID?, revision: Int, presentation: Int) {
        self.pageID = pageID
        self.sessionID = sessionID
        self.attemptID = attemptID
        self.revision = revision
        self.presentation = presentation
    }
}

public enum CourseModeV1: Equatable, Sendable { case listening, exploration, guidedSpeech, knowledge }
public enum CoursePhaseV1: Equatable, Sendable {
    case unanswered, independentExpression, answerShown, demonstrationShown, exploration, knowledgeCard
}
public enum CourseHelpPolicyV1: Equatable, Sendable { case generalOnly, visibleOnly }

public struct CourseReferenceV1: Equatable, Sendable {
    public let token: HostContextToken
    public let courseID, courseVersion, sceneID: String
    public let mode: CourseModeV1
    public let phase: CoursePhaseV1
    public let objectID, knowledgeID: String?
    /// Presentation only. Titles and identifiers are never included in outbound messages.
    public let displayTitle: String
    /// The exact text the host already displayed, not an answer looked up for this request.
    public let visibleText: String?
    public let helpPolicy: CourseHelpPolicyV1
    public let schemaVersion: Int

    public init(token: HostContextToken, courseID: String, courseVersion: String, sceneID: String,
                mode: CourseModeV1, phase: CoursePhaseV1, objectID: String? = nil,
                knowledgeID: String? = nil, displayTitle: String, visibleText: String?,
                helpPolicy: CourseHelpPolicyV1, schemaVersion: Int = 1) {
        self.token = token
        self.courseID = courseID
        self.courseVersion = courseVersion
        self.sceneID = sceneID
        self.mode = mode
        self.phase = phase
        self.objectID = objectID
        self.knowledgeID = knowledgeID
        self.displayTitle = displayTitle
        self.visibleText = visibleText
        self.helpPolicy = helpPolicy
        self.schemaVersion = schemaVersion
    }

    /// Safe local panel presentation. Do not show raw host titles/text on protected attempts.
    public var panelTitle: String {
        guard schemaVersion == 1, allowsOpenQuestion,
              let allowed = CourseOutboundPolicyV1.checked(displayTitle, upTo: 256) else {
            return "当前练习"
        }
        return allowed
    }
    public var panelVisibleText: String? {
        guard schemaVersion == 1, allowsOpenQuestion, let visibleText else { return nil }
        return CourseOutboundPolicyV1.checked(visibleText, upTo: CourseOutboundPolicyV1.maxFragmentBytes)
    }

    fileprivate var allowsOpenQuestion: Bool {
        guard helpPolicy == .visibleOnly else { return false }
        switch (mode, phase) {
        case (.listening, .answerShown), (.listening, .demonstrationShown),
             (.guidedSpeech, .answerShown), (.guidedSpeech, .demonstrationShown),
             (.exploration, .exploration), (.knowledge, .knowledgeCard): return true
        default: return false
        }
    }
}

public struct KnowledgeSourceV1: Equatable, Hashable, Sendable {
    public let courseID, courseVersion, sceneID: String
    public let knowledgeID: String?
    public init(courseID: String, courseVersion: String, sceneID: String, knowledgeID: String? = nil) {
        self.courseID = courseID
        self.courseVersion = courseVersion
        self.sceneID = sceneID
        self.knowledgeID = knowledgeID
    }
}
public enum KnowledgeDestinationV1: Equatable, Sendable {
    case available(KnowledgeSourceV1), unavailable
}

public enum AssistantEntrySourceV1: Equatable, Sendable { case floating, toolbar, selection }
public struct AssistantPauseReceiptV1: Equatable, Hashable, Sendable {
    public let id: UUID
    public let token: HostContextToken
    public init(id: UUID, token: HostContextToken) { self.id = id; self.token = token }
}
public enum AssistantPrepareResultV1: Equatable, Sendable {
    case prepared(AssistantPauseReceiptV1), unavailable(AssistantAvailability), stale
}
public enum CourseHelpKindV1: Equatable, Sendable { case showHint, helpMeSay }
/// Phase 1: permission only. No hint text is included; authorization is never a learning fact.
public enum CourseHelpAuthorizationV1: Equatable, Sendable { case authorized, cancelled, denied, stale }
/// Phase 2: confirmation of an actually presented, previously authorized host event.
public enum CourseHelpResultV1: Equatable, Sendable { case shown, cancelled, denied, stale }
public enum AssistantDismissResultV1: Equatable, Sendable { case awaitUser, ignored }

/// The host checks recording state, token and pause ownership atomically on the main actor.
/// Only the host may show/record its existing explicit help. There is no AI grading operation.
@MainActor public protocol AssistantCourseHostV1 {
    var availability: AssistantAvailability { get }
    func prepareAssistant(source: AssistantEntrySourceV1, token: HostContextToken) -> AssistantPrepareResultV1
    /// A token comparison alone is insufficient: the host can revoke this exact lease
    /// without changing pages (e.g. background, interruption or an independent dismissal).
    /// The session checks this at every send/stream delivery and before rendering host help.
    func ownsAssistantPause(_ receipt: AssistantPauseReceiptV1) -> Bool
    /// Called only after an explicit learner help request. On success the host remembers
    /// the exact (receipt, kind, eventID) grant, with no display/record/write yet. The caller
    /// may now present that grant while it remains valid; every non-success is fail-closed.
    func authorizeCourseHelp(_ kind: CourseHelpKindV1, receipt: AssistantPauseReceiptV1,
                             eventID: UUID) -> CourseHelpAuthorizationV1
    /// Called AFTER actual presentation only. Host matches the same live lease, kind and
    /// authorized event, deduplicates by attempt/event, and discards grants when revoked.
    func requestCourseHelp(_ kind: CourseHelpKindV1, receipt: AssistantPauseReceiptV1,
                           eventID: UUID) -> CourseHelpResultV1
    func dismissAssistant(_ receipt: AssistantPauseReceiptV1) -> AssistantDismissResultV1
    func openKnowledgeSource(_ source: KnowledgeSourceV1) -> KnowledgeDestinationV1
}

/// Not a simulated successful service. Can be injected without any audio, I/O or network dependency.
@MainActor public struct DisabledAssistantHostV1: AssistantCourseHostV1 {
    public init() {}
    public var availability: AssistantAvailability { .disabled }
    public func prepareAssistant(source: AssistantEntrySourceV1, token: HostContextToken) -> AssistantPrepareResultV1 {
        .unavailable(.disabled)
    }
    public func ownsAssistantPause(_ receipt: AssistantPauseReceiptV1) -> Bool { false }
    public func authorizeCourseHelp(_ kind: CourseHelpKindV1, receipt: AssistantPauseReceiptV1,
                                    eventID: UUID) -> CourseHelpAuthorizationV1 { .denied }
    public func requestCourseHelp(_ kind: CourseHelpKindV1, receipt: AssistantPauseReceiptV1,
                                  eventID: UUID) -> CourseHelpResultV1 { .denied }
    public func dismissAssistant(_ receipt: AssistantPauseReceiptV1) -> AssistantDismissResultV1 { .ignored }
    public func openKnowledgeSource(_ source: KnowledgeSourceV1) -> KnowledgeDestinationV1 { .unavailable }
}

// MARK: Explicitly planned outbound turn. Build provider messages ONLY from this reduced form.
public enum CourseQuestionV1: Equatable, Sendable {
    /// A specific UI shortcut; never classify arbitrary free text as this intent.
    case studyStrategy
    case freeText(String)
}

public struct CourseOutboundTurnV1: Equatable, Sendable {
    public let question: String
    public let visibleText: String?
    /// An upper bound: session layer must still verify provider, configuration, request and session ownership.
    public let mayIncludeHistory: Bool
    fileprivate init(question: String, visibleText: String?, mayIncludeHistory: Bool) {
        self.question = question
        self.visibleText = visibleText
        self.mayIncludeHistory = mayIncludeHistory
    }
}

public enum CourseSendPlanV1: Equatable, Sendable {
    case send(CourseOutboundTurnV1), hostHelp, stale, invalid
}

public enum CourseOutboundPolicyV1 {
    public static let strategyQuestion = "请介绍练习英语听说的一种通用方法，不解答具体题目。"
    public static let maxQuestionBytes = 4_096
    public static let maxFragmentBytes = 2_048

    /// Use nil token *and* nil currentToken only on the independent chat entry, never
    /// to detach a restricted host. Removing a reference changes inclusion, not host policy.
    public static func plan(question: CourseQuestionV1, reference: CourseReferenceV1?,
                            token: HostContextToken?, currentToken: HostContextToken?,
                            includeReference: Bool) -> CourseSendPlanV1 {
        guard token == currentToken else { return .stale }
        if let reference {
            guard token == reference.token else { return .stale }
            guard reference.schemaVersion == 1 else { return .invalid }
        }
        if case .studyStrategy = question {
            return .send(.init(question: strategyQuestion, visibleText: nil, mayIncludeHistory: false))
        }

        // No free-form send, even with an empty/retracted reference or an optimistic policy
        // flag, while a question/independent expression is active. Unknown contexts fail closed.
        if token != nil, reference?.allowsOpenQuestion != true { return .hostHelp }
        guard case .freeText(let rawQuestion) = question,
              let questionText = checked(rawQuestion, upTo: maxQuestionBytes) else { return .invalid }
        var fragment: String?
        if includeReference, let text = reference?.visibleText {
            guard let allowedText = checked(text, upTo: maxFragmentBytes) else { return .invalid }
            fragment = allowedText
        }
        return .send(.init(question: questionText, visibleText: fragment, mayIncludeHistory: true))
    }

    fileprivate static func checked(_ text: String, upTo maxBytes: Int) -> String? {
        guard text.utf8.count <= maxBytes else { return nil }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let unsafe = trimmed.unicodeScalars.contains { scalar in
            let v = scalar.value
            return (v < 32 && v != 9 && v != 10 && v != 13) || (127...159).contains(v)
        }
        return unsafe ? nil : trimmed
    }
}
