@testable import CourseAssistantKit
import Foundation

/// Local-only read capability. Source contents are resolved again when rendering, not cached in the ticket.
public struct AI08SourcePreviewTicket: Identifiable, Equatable {
    public let id: UUID
    public let origin: HostContextToken
    public let destination: KnowledgeSourceV1
    fileprivate init(origin: HostContextToken, destination: KnowledgeSourceV1) {
        self.id = UUID(); self.origin = origin; self.destination = destination
    }
}

/// Adapter for the synthetic library detail's three user actions (probe, open source, ask).
/// The original course is never replaced, advanced, or replayed by those actions.
@MainActor public final class AI08HostLibraryBridge {
    private let room: AI08HostFixture
    private let libraryHost = AI08HostFixture(.knowledge)
    private let repository: AI08KnowledgeRepository
    public init(room: AI08HostFixture, repository: AI08KnowledgeRepository) {
        self.room = room; self.repository = repository
    }

    public func canOpen(_ source: KnowledgeSourceV1) -> Bool {
        guard room.canOpenSource(source) else { return false }
        // Source browsing is local and works with AI off, but cannot reveal another scene's
        // example beside an unanswered/independent attempt. No real service or hint event.
        guard case .send = CourseOutboundPolicyV1.plan(question: .freeText("…"), reference: room.reference,
            token: room.token, currentToken: room.token, includeReference: false) else { return false }
        return true
    }
    /// Visible lesson text for a separately resolved synthetic source; never look up a live hidden answer.
    public func sourcePresentation(_ ticket: AI08SourcePreviewTicket) -> (String,String)? {
        guard ticket.origin == room.token, canOpen(ticket.destination),
              let exercise = AI08HostFixture.Exercise(rawValue: ticket.destination.sceneID) else { return nil }
        switch exercise {
        case .explore: return ("自由探索 · 书桌例句","On the desk.")
        case .s06: return ("S06 · 跟读示范","A cup.")
        case .s07: return ("S07 · 说位置","Where is it?")
        case .s08: return ("S08 · 换你来问","Your turn!")
        case .listen: return ("听力互动","听提示，选择房间物品。")
        case .knowledge: return ("模拟知识库","查看已保存的知识。")
        }
    }
    /// Explicit navigation only. Caller presents this resolved destination in a separate read-only surface.
    public func resolve(_ source: KnowledgeSourceV1) -> AI08SourcePreviewTicket? {
        guard canOpen(source) else { return nil }
        let origin = room.token
        if case let .available(exact) = room.openKnowledgeSource(source), room.token == origin {
            return AI08SourcePreviewTicket(origin: origin, destination: exact)
        }
        return nil
    }

    /// Invoked after the learner saw and selected the actual current card. Recheck revision before preview;
    /// no substitution from an older course excerpt, no new model request for the selected card.
    public func preview(_ selected: AI08KnowledgeCard, in engine: AI08SessionEngine) -> Bool {
        guard room.availability == .ready, !room.isBackground, !room.interrupted,
              let current = try? repository.list().first(where: { $0.id == selected.id }),
              current == selected else { return false }
        let originalToken = room.token
        guard case .send = CourseOutboundPolicyV1.plan(question: .freeText("…"), reference: room.reference,
            token: originalToken, currentToken: originalToken, includeReference: false) else { return false }
        libraryHost.enabled = true; libraryHost.hasConfiguration = true; libraryHost.online = true
        libraryHost.move(to: .knowledge)
        let token = libraryHost.token
        let ref = CourseReferenceV1(token: token, courseID: "fixture-personal-library", courseVersion: "1",
            sceneID: "selected-card", mode: .knowledge, phase: .knowledgeCard, knowledgeID: current.id.uuidString,
            displayTitle: current.content.title, visibleText: current.content.explanation, helpPolicy: .visibleOnly)
        guard ref.panelVisibleText != nil else { return false }
        return engine.openCourse(libraryHost, from: .selection, token: token, reference: ref, currentToken: { [room, libraryHost] in
            guard room.token == originalToken, !room.isBackground, !room.interrupted,
                  room.availability == .ready else { return nil }
            return libraryHost.token
        })
    }
}
