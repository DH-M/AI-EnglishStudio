import Foundation
import XCTest
@testable import CourseAssistantKit

final class CourseContractV1Tests: XCTestCase {
    private let page = UUID(), session = UUID(), attempt = UUID()
    private var token: HostContextToken {
        HostContextToken(pageID: page, sessionID: session, attemptID: attempt, revision: 12, presentation: 4)
    }

    private func reference(_ phase: CoursePhaseV1, mode: CourseModeV1 = .guidedSpeech,
                           policy: CourseHelpPolicyV1 = .visibleOnly, text: String? = "SYNTHETIC_TARGET",
                           version: Int = 1) -> CourseReferenceV1 {
        CourseReferenceV1(token: token, courseID: "private-course-id", courseVersion: "fixture-2",
                          sceneID: "private-scene-id", mode: mode, phase: phase,
                          objectID: "private-target-id", knowledgeID: "private-knowledge-id",
                          displayTitle: "private title with answer", visibleText: text,
                          helpPolicy: policy, schemaVersion: version)
    }

    private func plan(_ query: CourseQuestionV1, _ ref: CourseReferenceV1?, include: Bool = true) -> CourseSendPlanV1 {
        CourseOutboundPolicyV1.plan(question: query, reference: ref, token: token,
                                     currentToken: token, includeReference: include)
    }

    func testDisabledHostRejectsOperationsAndNeverRevealsASource() async {
        let value = token
        await MainActor.run {
            let host = DisabledAssistantHostV1()
            let fake = AssistantPauseReceiptV1(id: UUID(), token: value)
            XCTAssertEqual(host.availability, .disabled)
            XCTAssertEqual(host.prepareAssistant(source: .floating, token: value), .unavailable(.disabled))
            XCTAssertEqual(host.requestCourseHelp(.showHint, receipt: fake, eventID: UUID()), .denied)
            XCTAssertEqual(host.dismissAssistant(fake), .ignored)
            XCTAssertEqual(host.dismissAssistant(fake), .ignored)
            XCTAssertEqual(host.openKnowledgeSource(.init(courseID: "synthetic", courseVersion: "2",
                                                          sceneID: "room")), .unavailable)
        }
    }

    /// A guessed receipt and a reused event cannot turn an unavailable host into a
    /// display/learning receipt. Exercise the existential interface, not a duplicate fixture.
    func testUnownedPauseDeniesBothHelpPhasesEvenWhenEventIsReplayed() async {
        let current = token
        await MainActor.run {
            let host: any AssistantCourseHostV1 = DisabledAssistantHostV1()
            let guessed = AssistantPauseReceiptV1(id: UUID(), token: current)
            let replayed = UUID()
            XCTAssertFalse(host.ownsAssistantPause(guessed))
            for kind in [CourseHelpKindV1.showHint, .helpMeSay] {
                XCTAssertEqual(host.authorizeCourseHelp(kind, receipt: guessed, eventID: replayed), .denied)
                XCTAssertEqual(host.requestCourseHelp(kind, receipt: guessed, eventID: replayed), .denied)
            }
            XCTAssertEqual(host.dismissAssistant(guessed), .ignored)
            XCTAssertFalse(host.ownsAssistantPause(guessed))
            XCTAssertEqual(host.authorizeCourseHelp(.showHint, receipt: guessed, eventID: replayed), .denied)
        }
    }

    func testIndependentAskNeedsNoCourseOrTitle() {
        let result = CourseOutboundPolicyV1.plan(question: .freeText("  Can we practise?  "),
                                                 reference: nil, token: nil, currentToken: nil,
                                                 includeReference: true)
        guard case .send(let turn) = result else { return XCTFail("Independent entry should work") }
        XCTAssertEqual(turn.question, "Can we practise?")
        XCTAssertNil(turn.visibleText)
        XCTAssertTrue(turn.mayIncludeHistory)
    }

    func testS06PublicExampleIncludesOnlyExplicitVisibleFragment() {
        let ref = reference(.demonstrationShown, text: "On the desk.")
        XCTAssertEqual(ref.panelVisibleText, "On the desk.")
        guard case .send(let turn) = plan(.freeText("Why on?"), ref) else {
            return XCTFail("Public example should be discussable")
        }
        XCTAssertEqual(turn.question, "Why on?")
        XCTAssertEqual(turn.visibleText, "On the desk.")
        XCTAssertTrue(turn.mayIncludeHistory)
        let reducedFields = [turn.question, turn.visibleText ?? ""]
        for localField in [ref.courseID, ref.courseVersion, ref.sceneID, ref.displayTitle,
                           ref.objectID!, ref.knowledgeID!, token.pageID.uuidString] {
            XCTAssertFalse(reducedFields.contains { $0.contains(localField) })
        }
        guard case .send(let withoutReference) = plan(.freeText("Why on?"), ref, include: false) else {
            return XCTFail("Removing the fragment is not an error")
        }
        XCTAssertNil(withoutReference.visibleText)
    }

    func testS07S08BeforeAnswerNeverSendFreeTextOrPriorAnswerEvenWithOptimisticFlag() {
        let states: [CourseReferenceV1] = [
            reference(.unanswered, mode: .listening), reference(.unanswered),
            reference(.independentExpression), reference(.answerShown, policy: .generalOnly),
            reference(.knowledgeCard, mode: .listening) // inconsistent imported context
        ]
        for ref in states {
            XCTAssertEqual(ref.panelTitle, "当前练习")
            XCTAssertNil(ref.panelVisibleText)
            for include in [true, false] {
                // Arbitrary typed text can be ambiguous, even if it resembles a safe shortcut.
                XCTAssertEqual(plan(.freeText(CourseOutboundPolicyV1.strategyQuestion), ref, include: include), .hostHelp)
                XCTAssertEqual(plan(.freeText("Give me the translation"), ref, include: include), .hostHelp)
                guard case .send(let safe) = plan(.studyStrategy, ref, include: include) else {
                    return XCTFail("The explicit generic shortcut should still work")
                }
                XCTAssertEqual(safe.question, CourseOutboundPolicyV1.strategyQuestion)
                XCTAssertNil(safe.visibleText)
                XCTAssertFalse(safe.mayIncludeHistory)
            }
        }
    }

    func testMissingReferenceDoesNotTurnActiveCourseIntoFreeChat() {
        XCTAssertEqual(plan(.freeText("What's the answer?"), nil, include: false), .hostHelp)
        guard case .send(let safe) = plan(.studyStrategy, nil, include: false) else {
            return XCTFail("Generic shortcut should remain available")
        }
        XCTAssertFalse(safe.mayIncludeHistory)
        XCTAssertNil(safe.visibleText)
    }

    func testStalePageSessionAttemptRevisionOrPresentationNeverSends() {
        let ref = reference(.demonstrationShown)
        let newer = [
            HostContextToken(pageID: UUID(), sessionID: session, attemptID: attempt, revision: 12, presentation: 4),
            HostContextToken(pageID: page, sessionID: UUID(), attemptID: attempt, revision: 12, presentation: 4),
            HostContextToken(pageID: page, sessionID: session, attemptID: UUID(), revision: 12, presentation: 4),
            HostContextToken(pageID: page, sessionID: session, attemptID: attempt, revision: 13, presentation: 4),
            HostContextToken(pageID: page, sessionID: session, attemptID: attempt, revision: 12, presentation: 5)
        ]
        for current in newer {
            XCTAssertEqual(CourseOutboundPolicyV1.plan(question: .freeText("why?"), reference: ref,
                                                       token: token, currentToken: current, includeReference: true), .stale)
            // Even a matching current-token pair cannot launder an older reference.
            XCTAssertEqual(CourseOutboundPolicyV1.plan(question: .studyStrategy, reference: ref,
                                                       token: current, currentToken: current, includeReference: false), .stale)
        }
        XCTAssertEqual(CourseOutboundPolicyV1.plan(question: .freeText("why?"), reference: ref,
                                                   token: nil, currentToken: nil, includeReference: false), .stale)
        XCTAssertEqual(CourseOutboundPolicyV1.plan(question: .freeText("why?"), reference: nil,
                                                   token: token, currentToken: nil, includeReference: false), .stale)
    }

    func testUnsupportedVersionAndInvalidTextRejectWithoutSending() {
        XCTAssertEqual(plan(.studyStrategy, reference(.answerShown, version: 2)), .invalid)
        for text in ["  ", "\u{01}oops", String(repeating: "界", count: 1_366)] {
            XCTAssertEqual(plan(.freeText(text), reference(.answerShown)), .invalid)
        }
        XCTAssertEqual(plan(.freeText("why?"), reference(.answerShown, text: String(repeating: "界", count: 683))), .invalid)
        XCTAssertEqual(plan(.freeText("why?"), reference(.answerShown, text: "\u{7f}")), .invalid)
    }

    func testExplorationKnowledgeAndAnswerShownOnlyForwardSelectedText() {
        let states = [reference(.exploration, mode: .exploration, text: "desk"),
                      reference(.knowledgeCard, mode: .knowledge, text: "edited visible example"),
                      reference(.answerShown, mode: .listening, text: "On the desk.")]
        for ref in states {
            guard case .send(let turn) = plan(.freeText("Another example?"), ref) else {
                return XCTFail("Only an already public selection should be included")
            }
            XCTAssertEqual(turn.visibleText, ref.visibleText)
        }
        XCTAssertEqual(plan(.freeText("another?"), reference(.knowledgeCard, mode: .guidedSpeech)), .hostHelp)
    }
}
