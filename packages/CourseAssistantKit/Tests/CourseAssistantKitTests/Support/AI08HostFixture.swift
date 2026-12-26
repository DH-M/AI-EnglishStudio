@testable import CourseAssistantKit
import Foundation

/// Synthetic host only. No course repositories, device audio, permission dialog or recorder.
@MainActor public final class AI08HostFixture: AssistantCourseHostV1 {
    public enum Exercise: String, CaseIterable { case listen, explore, s06, s07, s08, knowledge }
    public enum Capture: Equatable { case idle, preparing, recording, finishing }
    public private(set) var exercise: Exercise
    public private(set) var token: HostContextToken
    public private(set) var receipt: AssistantPauseReceiptV1?
    public private(set) var capture: Capture = .idle
    public private(set) var playing = false
    public private(set) var advanceGeneration = 0
    public private(set) var pendingAdvance = false
    public private(set) var awaitingUser = false
    public private(set) var lastManualResume: HostContextToken?
    public private(set) var isBackground = false
    public private(set) var interrupted = false
    public private(set) var helpByAttempt: [UUID: Set<UUID>] = [:]
    private var eventScope: UUID { token.attemptID ?? token.pageID }
    public var helpEvents: Set<UUID> { helpByAttempt[eventScope] ?? [] }
    private var permits: [UUID: (AssistantPauseReceiptV1, CourseHelpKindV1)] = [:]
    /// No learner evidence is written during authorization.
    public var decideHelp: (CourseHelpKindV1) -> CourseHelpAuthorizationV1 = { _ in .authorized }
    public var presentationInvalidated: () -> Void = {}
    public var enabled = false
    public var hasConfiguration = false
    public var online = true
    public private(set) var madePublic: Bool
    public private(set) var routeCount = 0
    /// Return true only upon actual display in this fixture, false for cancel/dismiss.
    public var presentExistingHelp: (CourseHelpKindV1) -> Bool = { _ in false }
    private let lesson: UUID
    public init(_ exercise: Exercise = .explore, madePublic: Bool = false) {
        let seed = UUID(); self.lesson = seed
        self.exercise = exercise; self.madePublic = madePublic
        self.token = HostContextToken(pageID: UUID(), sessionID: seed, attemptID: UUID(),
                                      revision: 0, presentation: 0)
    }
    public var availability: AssistantAvailability {
        if capture != .idle { return .recordingBusy }
        if !enabled { return .disabled }
        if !hasConfiguration { return .unconfigured }
        if !online { return .offline }
        return .ready
    }
    public var reference: CourseReferenceV1 {
        let mode: CourseModeV1, phase: CoursePhaseV1, displayed: String?
        switch exercise {
        case .listen: mode = .listening; phase = madePublic ? .answerShown : .unanswered
            displayed = madePublic ? "On the desk." : nil
        case .explore: mode = .exploration; phase = .exploration; displayed = "On the desk."
        case .s06: mode = .guidedSpeech; phase = .demonstrationShown; displayed = "A cup."
        case .s07, .s08: mode = .guidedSpeech; phase = madePublic ? .demonstrationShown : .independentExpression
            displayed = madePublic ? (exercise == .s08 ? "Where’s my book?" : "On the desk.") : nil
        case .knowledge: mode = .knowledge; phase = .knowledgeCard; displayed = "On the desk."
        }
        return .init(token: token, courseID: "fixture-room", courseVersion: "1", sceneID: exercise.rawValue,
                     mode: mode, phase: phase, objectID: nil, knowledgeID: nil,
                     displayTitle: displayed == nil ? "My Room · 当前练习" : "My Room · 已展示的句子",
                     visibleText: displayed, helpPolicy: displayed == nil ? .generalOnly : .visibleOnly)
    }
    private func stopAndInvalidateAdvance() {
        playing = false; pendingAdvance = false; advanceGeneration += 1; lastManualResume = nil
    }
    @discardableResult public func startExample() -> Int? {
        guard capture == .idle, receipt == nil, !isBackground, !interrupted else { return nil }
        playing = true; awaitingUser = false; advanceGeneration += 1
        pendingAdvance = exercise == .listen
        return advanceGeneration
    }
    /// Resume exactly this synthetic question once, only after a real user action.
    /// No playback, capture, advance or answer/help evidence is scheduled by resuming.
    @discardableResult public func resumeQuestion(_ proposed: HostContextToken) -> Bool {
        guard token == proposed, awaitingUser, receipt == nil, capture == .idle,
              !isBackground, !interrupted else { return false }
        awaitingUser = false; lastManualResume = proposed
        return true
    }
    public func completePlayback(generation: Int) {
        guard generation == advanceGeneration, playing, capture == .idle, receipt == nil,
              !isBackground, !interrupted else { return }
        playing = false
        if pendingAdvance { pendingAdvance = false; move(to: exercise, publicText: madePublic) }
        else { awaitingUser = true }
    }
    /// Recording wins a race. Never end capture on the assistant's behalf or queue a later open.
    private func revokePresentation() {
        stopAndInvalidateAdvance(); receipt = nil; permits.removeAll(); awaitingUser = true
        token = .init(pageID: token.pageID, sessionID: token.sessionID, attemptID: token.attemptID,
                      revision: token.revision, presentation: token.presentation + 1)
        presentationInvalidated()
    }
    /// A separate library surface never keeps a hidden playback/auto-advance callback alive.
    public func beginLibraryVisit() {
        guard capture == .idle else { return } // never end recording on the learner's behalf
        stopAndInvalidateAdvance(); awaitingUser = true
    }
    public func setCapture(_ value: Capture) {
        capture = value
        if value != .idle { revokePresentation() }
    }
    public func setBackground(_ value: Bool) {
        isBackground = value
        if value { revokePresentation() }
    }
    public func setInterruption(_ value: Bool) {
        interrupted = value
        if value { revokePresentation() }
    }
    public func move(to next: Exercise, publicText: Bool = false) {
        stopAndInvalidateAdvance(); receipt = nil; permits.removeAll(); exercise = next; madePublic = publicText
        token = .init(pageID: UUID(), sessionID: lesson, attemptID: UUID(), revision: token.revision + 1,
                      presentation: token.presentation + 1)
        awaitingUser = true; presentationInvalidated()
    }
    public func prepareAssistant(source: AssistantEntrySourceV1, token proposed: HostContextToken) -> AssistantPrepareResultV1 {
        guard availability == .ready else { return .unavailable(availability) }
        guard token == proposed, !isBackground, !interrupted else { return .stale }
        if let existing = receipt { return .prepared(existing) }
        stopAndInvalidateAdvance(); awaitingUser = true
        let lease = AssistantPauseReceiptV1(id: UUID(), token: token)
        receipt = lease; return .prepared(lease)
    }
    public func ownsAssistantPause(_ supplied: AssistantPauseReceiptV1) -> Bool {
        receipt == supplied && token == supplied.token && capture == .idle && !interrupted && !isBackground
    }
    /// A previously granted help surface cannot outlive individual cancellation on an otherwise
    /// unchanged question. The v1 contract exposes lease ownership, so revoke this presentation lease.
    public func cancelAuthorizedHelp(eventID: UUID) {
        if permits[eventID] != nil { revokePresentation() }
    }
    public func authorizeCourseHelp(_ kind: CourseHelpKindV1, receipt supplied: AssistantPauseReceiptV1,
                                    eventID: UUID) -> CourseHelpAuthorizationV1 {
        let alreadyGranted = permits[eventID] != nil
        guard ownsAssistantPause(supplied), availability == .ready else { return .stale }
        guard exercise != .explore, exercise != .knowledge else { return .denied }
        let decision = decideHelp(kind)
        guard ownsAssistantPause(supplied), availability == .ready else { return .stale }
        if decision == .authorized { permits[eventID] = (supplied,kind) }
        else if alreadyGranted { cancelAuthorizedHelp(eventID: eventID) }
        return decision
    }
    public func requestCourseHelp(_ kind: CourseHelpKindV1, receipt supplied: AssistantPauseReceiptV1,
                                  eventID: UUID) -> CourseHelpResultV1 {
        guard ownsAssistantPause(supplied), availability == .ready else { return .stale }
        guard let permit = permits[eventID], permit.0 == supplied, permit.1 == kind else { return .denied }
        guard !helpEvents.contains(eventID) else { return .shown }
        guard presentExistingHelp(kind) else { permits[eventID] = nil; return .cancelled }
        guard ownsAssistantPause(supplied), availability == .ready else { return .stale }
        helpByAttempt[eventScope, default: []].insert(eventID); return .shown
    }
    public func dismissAssistant(_ supplied: AssistantPauseReceiptV1) -> AssistantDismissResultV1 {
        guard receipt == supplied, supplied.token == token else { return .ignored }
        receipt = nil; permits.removeAll(); awaitingUser = true; return .awaitUser
    }
    public func canOpenSource(_ source: KnowledgeSourceV1) -> Bool {
        !isBackground && !interrupted && capture == .idle && source.courseID == "fixture-room" &&
            source.courseVersion == "1" && source.knowledgeID == nil && Exercise(rawValue: source.sceneID) != nil
    }
    public func openKnowledgeSource(_ source: KnowledgeSourceV1) -> KnowledgeDestinationV1 {
        guard canOpenSource(source) else { return .unavailable }
        routeCount += 1
        return .available(source) // Destination only, never auto-play or mutate learner progress.
    }
}
