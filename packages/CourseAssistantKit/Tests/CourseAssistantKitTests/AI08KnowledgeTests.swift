import Foundation
import XCTest
@testable import CourseAssistantKit

final class AI08KnowledgeTests: XCTestCase {
    private func rows(_ cards: [[String: Any]]) throws -> Data {
        try JSONSerialization.data(withJSONObject: ["cards": cards])
    }
    private let one = ["title": "Bank", "explanation": "A river edge.", "word": "bank"]
    private let now = Date(timeIntervalSince1970: 42)

    @MainActor func testZeroOneThreeFourAndMalformedAreAtomic() async throws {
        let backing = AI08MemoryKnowledgeBacking(), repo = AI08KnowledgeRepository(backing: backing)
        let emptyID = UUID()
        XCTAssertEqual(try repo.acceptExtraction(sessionID: emptyID, response: rows([]), context: .none, createdAt: now), .noNewCards)
        XCTAssertEqual(try repo.acceptExtraction(sessionID: emptyID, response: rows([one]), context: .none, createdAt: now), .alreadyHandled)
        XCTAssertEqual(try repo.acceptExtraction(sessionID: UUID(), response: rows([one]), context: .none, createdAt: now), .saved(1))
        let pair = ["title": "At a desk", "explanation": "A position."], third = ["title": "On a desk", "explanation": "On top."]
        XCTAssertEqual(try repo.acceptExtraction(sessionID: UUID(), response: rows([one,pair,third]), context: .none, createdAt: now), .saved(3))
        let before = try backing.read()
        for invalid in [
            try rows([one,pair,third,pair]), try rows([one,["title":"incomplete"]]),
            try rows([one,["title":"bad","explanation":"text","courseID":"override"]]),
            try rows([["title":"bad","explanation":"<img src=x>"]]), try rows([["title":"bad","explanation":3]]),
            try rows([["title":String(repeating:"x", count:101),"explanation":"x"]]),
            try rows([["title":"bad","explanation":"https://example.invalid"]]),
            Data("not JSON".utf8), Data(repeating:65, count:32_769)
        ] {
            XCTAssertThrowsError(try repo.acceptExtraction(sessionID: UUID(), response: invalid, context: .none, createdAt: now))
        }
        XCTAssertEqual(try backing.read().cards, before.cards)
        XCTAssertEqual(try backing.read().handled, before.handled)
    }

    @MainActor func testGroundedMeaningNotSpellingAndOnlyHostAssignsSource() async throws {
        let repo = AI08KnowledgeRepository(backing: AI08MemoryKnowledgeBacking())
        let river = try AI08CardContent(title:"Bank", explanation:"A river edge.", word:"bank")
        let source = KnowledgeSourceV1(courseID:"synth", courseVersion:"v1", sceneID:"river", knowledgeID:"river-sense")
        let trusted = AI08KnowledgeContext(source:source, visibleExcerpt:"River bank.", trustedMatches:[river:"river-sense"])
        XCTAssertEqual(try repo.acceptExtraction(sessionID:UUID(), response:rows([one,one]), context:trusted, createdAt:now), .saved(1))
        XCTAssertEqual(try repo.acceptExtraction(sessionID:UUID(), response:rows([one]), context:trusted, createdAt:now), .noNewCards)
        let other = ["title":"Bank", "explanation":"A place for money.", "word":"bank"]
        XCTAssertEqual(try repo.acceptExtraction(sessionID:UUID(), response:rows([other]), context:trusted, createdAt:now), .saved(1))
        let cards = try repo.list(query:"bank", sceneID:"river")
        XCTAssertEqual(cards.count,2)
        XCTAssertEqual(cards.first(where: { $0.content == river })?.source?.knowledgeID, "river-sense")
        let unmatched = try XCTUnwrap(cards.first { $0.content.explanation.contains("money") })
        XCTAssertNil(unmatched.source?.knowledgeID, "The selected source is not a blanket match for every card.")
        XCTAssertEqual(unmatched.courseExcerpt, "River bank.")
        XCTAssertEqual(try repo.acceptExtraction(sessionID:UUID(), response:rows([one]), context:.none, createdAt:now), .saved(1))
    }

    @MainActor func testDedupRequiresSameCourseVersionSceneAndKnowledgeIdentity() async throws {
        let repo = AI08KnowledgeRepository(backing: AI08MemoryKnowledgeBacking())
        let body = try AI08CardContent(title:"Bank", explanation:"A river edge.", word:"bank")
        let exact = KnowledgeSourceV1(courseID:"a", courseVersion:"1", sceneID:"x", knowledgeID:"word-bank")
        let scopes: [KnowledgeSourceV1] = [
            exact,
            .init(courseID:"b",courseVersion:"1",sceneID:"x",knowledgeID:"word-bank"),
            .init(courseID:"a",courseVersion:"2",sceneID:"x",knowledgeID:"word-bank"),
            .init(courseID:"a",courseVersion:"1",sceneID:"y",knowledgeID:"word-bank"),
            .init(courseID:"a",courseVersion:"1",sceneID:"x",knowledgeID:"another-bank")
        ]
        for scope in scopes {
            let id = try XCTUnwrap(scope.knowledgeID)
            let context = AI08KnowledgeContext(source:scope,trustedMatches:[body:id])
            XCTAssertEqual(try repo.acceptExtraction(sessionID:UUID(),response:rows([one]),context:context,createdAt:now), .saved(1))
            XCTAssertEqual(try repo.acceptExtraction(sessionID:UUID(),response:rows([one]),context:context,createdAt:now), .noNewCards)
        }
        XCTAssertEqual(Set(try repo.list().compactMap(\.source)), Set(scopes))
    }

    @MainActor func testReloadAfterExtractionWhileLibraryIsOpenReadsCurrentFilteredRows() async throws {
        let backing = AI08MemoryKnowledgeBacking(), browser = AI08KnowledgeRepository(backing:backing)
        let writer = AI08KnowledgeRepository(backing:backing)
        let q = "river", scene = "old-room"
        XCTAssertTrue(try browser.list(query:q,sceneID:scene).isEmpty)
        let ctx = AI08KnowledgeContext(source:.init(courseID:"a",courseVersion:"1",sceneID:scene))
        _ = try writer.acceptExtraction(sessionID:UUID(),response:rows([one]),context:ctx,createdAt:now)
        let refreshed = try browser.list(query:q,sceneID:scene)
        XCTAssertEqual(refreshed.map(\.content.title), ["Bank"])
        XCTAssertEqual(refreshed.first?.revision,0)
        XCTAssertEqual(try browser.list().count,1)
    }

    @MainActor func testEditedCardIsNeverOverwrittenAndDeleteCannotBeUndoneByLateResult() async throws {
        let repo = AI08KnowledgeRepository(backing: AI08MemoryKnowledgeBacking()), id = UUID()
        _ = try repo.acceptExtraction(sessionID:id,response:rows([one]),context:.none,createdAt:now)
        let card = try XCTUnwrap(repo.list().first)
        let edited = try AI08CardContent(title:"My bank note",explanation:"My own phrasing.",word:"bank")
        try repo.edit(id:card.id,expectedRevision:0,content:edited,date:now)
        XCTAssertThrowsError(try repo.edit(id:card.id,expectedRevision:0,content:card.content,date:now))
        XCTAssertEqual(try repo.acceptExtraction(sessionID:id,response:rows([one]),context:.none,createdAt:now), .alreadyHandled)
        XCTAssertEqual(try repo.list(query:"own").first?.content,edited)
        XCTAssertThrowsError(try repo.delete(id:card.id,expectedRevision:0))
        try repo.delete(id:card.id,expectedRevision:1)
        XCTAssertEqual(try repo.acceptExtraction(sessionID:id,response:rows([one]),context:.none,createdAt:now), .alreadyHandled)
        XCTAssertTrue(try repo.list().isEmpty)
    }

    @MainActor func testWindow11ExactSceneIndependentScopeSearchAndNewestFirst() async throws {
        let repo = AI08KnowledgeRepository(backing: AI08MemoryKnowledgeBacking())
        let a = KnowledgeSourceV1(courseID:"syntheticA",courseVersion:"1",sceneID:"room")
        let b = KnowledgeSourceV1(courseID:"syntheticB",courseVersion:"1",sceneID:"room")
        let c = KnowledgeSourceV1(courseID:"syntheticA",courseVersion:"2",sceneID:"room")
        for (offset,src) in ([a,b,c,nil] as [KnowledgeSourceV1?]).enumerated() {
            _ = try repo.acceptExtraction(sessionID:UUID(),response:rows([one]),
                context:.init(source:src,visibleExcerpt:src == nil ? nil : "The river bank."),
                createdAt:now.addingTimeInterval(Double(offset)))
        }
        XCTAssertEqual(repo.storageScope,.sessionMemory)
        let all = try repo.list(query:"  BANK  ",scope:.all)
        XCTAssertEqual(all.map(\.source),[nil,c,b,a])
        XCTAssertEqual(try repo.list(query:"river bank",scope:.init(source:a)).map(\.source),[a])
        XCTAssertEqual(try repo.list(query:"",scope:.independent).map(\.source),[nil])
        XCTAssertTrue(try repo.list(query:"unrelated",scope:.all).isEmpty)
        XCTAssertEqual(try repo.list().count,4)
    }

    @MainActor func testOldDetailCannotOfferDeletedOrChangedTextToQuestionPreview() async throws {
        let repo = AI08KnowledgeRepository(backing:AI08MemoryKnowledgeBacking())
        _ = try repo.acceptExtraction(sessionID:UUID(),response:rows([one]),context:.none,createdAt:now)
        let original = try XCTUnwrap(repo.list().first)
        try repo.edit(id:original.id,expectedRevision:0,
                      content:AI08CardContent(title:"Current",explanation:"Updated."),date:now)
        XCTAssertThrowsError(try repo.cardForPreview(id:original.id,expectedRevision:0)) {
            XCTAssertEqual($0 as? AI08KnowledgeError,.staleEdit)
        }
        XCTAssertEqual(try repo.cardForPreview(id:original.id,expectedRevision:1).content.title,"Current")
        try repo.delete(id:original.id,expectedRevision:1)
        XCTAssertThrowsError(try repo.cardForPreview(id:original.id,expectedRevision:1)) {
            XCTAssertEqual($0 as? AI08KnowledgeError,.missingCard)
        }
    }

    @MainActor private final class KnowledgeModelFixture: AI08TextProvider {
        var bindings: [AI08ProviderBinding] = []
        let extraction: String
        init(_ extraction:String) { self.extraction = extraction }
        func stream(binding:AI08ProviderBinding,messages:[AI08ProviderMessage],
                    onText:@escaping @MainActor (String)->Void) async throws {
            bindings.append(binding) // Never store request/response bodies in a log or SQLite trace.
            onText(messages.first?.role == .system ? extraction : "Synthetic explanation.")
        }
    }

    /// Session engine and repository are real in this test; only provider and room are synthetic.
    @MainActor func testEndToEndSameModelExtractionWritesOnlyValidatedCardsAndTrueStatus() async throws {
        for (payload,expected,count) in [
            (#"{"cards":[{"title":"On","explanation":"Supported by a surface."}]}"#,AI08SessionNotice.saved(1),1),
            (#"{"cards":[]}"#,.noNewCards,0),
            (#"{"cards":[{"title":"Bad","explanation":"text","courseVersion":"forged"}]}"#,.notSaved,0)
        ] {
            let backing = AI08MemoryKnowledgeBacking(), repo = AI08KnowledgeRepository(backing:backing)
            let transport = KnowledgeModelFixture(payload), host = AI08HostFixture(.explore)
            host.enabled = true; host.hasConfiguration = true
            let selected = AI08ProviderBinding(configID:UUID(),providerID:"synthetic",modelID:"local-fixture",
                                               credentialRef:UUID(),revision:1)
            let engine = AI08SessionEngine(provider:transport,availability:{host.availability},
                                           valid:{$0 == selected},sink:repo)
            XCTAssertTrue(engine.openCourse(host,from:.floating,token:host.token,reference:host.reference,
                                            currentToken:{host.token}))
            engine.setSendingConsent(true); engine.setExtractionConsent(true)
            engine.send(.freeText("Explain the visible synthetic sentence."),using:selected)
            for _ in 0..<500 where engine.isReceiving { await Task.yield() }
            XCTAssertEqual(engine.visibleExchanges.count,1)
            XCTAssertTrue(try repo.list().isEmpty)
            engine.end(); engine.end()
            for _ in 0..<500 where engine.isEnding { await Task.yield() }
            let cards = try repo.list()
            XCTAssertEqual(engine.notice,expected)
            XCTAssertEqual(cards.count,count)
            XCTAssertTrue(engine.visibleExchanges.isEmpty)
            XCTAssertEqual(transport.bindings,[selected,selected])
            if let card = cards.first {
                XCTAssertEqual(card.source?.courseVersion,host.reference.courseVersion)
                XCTAssertEqual(card.courseExcerpt,host.reference.visibleText)
                XCTAssertNil(card.source?.knowledgeID)
            }
            engine.end()
            XCTAssertEqual(try repo.list().count,count)
            XCTAssertEqual(transport.bindings.count,2)
        }
    }

    @MainActor private final class Audio: AI08OfflineAudioPort {
        var recordingPhase: AI08KnowledgeRecordingPhase = .idle
        var asset = false, installed = false
        var plays: [(String, AI08VoiceRole)] = [], speaks = 0
        func playAuthorizedExact(text:String,part:AI08ClipPart,requiredVoice:AI08VoiceRole) -> Bool {
            plays.append((text,requiredVoice)); return asset
        }
        func speakWithInstalledVoiceOnly(text:String) -> Bool { speaks += 1; return installed }
    }
    @MainActor func testPlaybackRespectsTrustedVoiceBindingOfflineAndRecording() async throws {
        let c = try AI08CardContent(title:"Desk",explanation:"A piece of furniture.",word:"desk",phrase:"On the desk.",example:"I see a desk.")
        let a = Audio(); a.asset = true
        XCTAssertEqual(AI08KnowledgePlayback.play(.word, of:c, using:a),.playedAsset)
        XCTAssertEqual(AI08KnowledgePlayback.play(.phrase, of:c, using:a),.playedAsset)
        XCTAssertEqual(AI08KnowledgePlayback.play(.example, of:c, using:a),.playedAsset)
        XCTAssertEqual(a.plays.map(\.1),[.kristin,.sam,.sam])
        XCTAssertEqual(a.speaks,0)
        a.asset = false; a.installed = true
        XCTAssertEqual(AI08KnowledgePlayback.play(.phrase, of:c, using:a),.spokeOffline)
        a.installed = false
        XCTAssertEqual(AI08KnowledgePlayback.play(.example, of:c, using:a),.textOnly)
        let calls = a.plays.count, speaks = a.speaks
        for phase in [AI08KnowledgeRecordingPhase.preparing, .recording, .finishing] {
            a.recordingPhase = phase
            XCTAssertEqual(AI08KnowledgePlayback.play(.word, of:c, using:a),.recordingBusy)
            XCTAssertEqual(calls,a.plays.count); XCTAssertEqual(speaks,a.speaks)
        }
    }
}
