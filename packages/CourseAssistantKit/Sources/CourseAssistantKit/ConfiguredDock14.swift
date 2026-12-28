#if DEBUG && targetEnvironment(simulator)
import Foundation

@MainActor private final class FixtureVault14: AI08CredentialVault {
    private var entries = [UUID:String]()
    func insert(_ key:String,at ref:UUID) throws { entries[ref]=key }
    func read(_ ref:UUID) throws -> String {
        guard let value=entries[ref] else { throw AI08ProviderError.localStorage }
        return value
    }
    func remove(_ ref:UUID) throws { entries[ref]=nil }
}

@MainActor private final class FixtureTransport14: AI08ProviderTransport {
    var count = 0
    func perform(_ request:URLRequest, head:@escaping @MainActor (HTTPURLResponse)throws->Void,
                 chunk:@escaping @MainActor (Data)throws->Bool) async throws {
        guard let data=request.httpBody, let json=try JSONSerialization.jsonObject(with:data) as? [String:Any],
              let messages=json["messages"] as? [[String:String]], let question=messages.last?["content"],
              let url=request.url, let response=HTTPURLResponse(url:url,statusCode:200,httpVersion:nil,
                headerFields:["Content-Type":"text/event-stream"]) else { throw AI08ProviderError.localStorage }
        count += 1
        let answer:String
        if question == CourseOutboundPolicyV1.strategyQuestion {
            guard messages.count == 1 else { throw AI08ProviderError.localStorage }
            answer="先听一遍，再跟读。"
        } else if question == "hello" && count == 1 {
            answer=String(repeating:"**Practice** slowly. Listen and repeat. ",count:40)+"第一轮完成"
        } else if question == "again" && count == 2 {
            answer="第二轮完成"
        } else { answer="Synthetic verification" }
        try head(response)
        let packet=["choices":[["index":0,"delta":["content":answer]]]] as [String:Any]
        let body=String(decoding:try JSONSerialization.data(withJSONObject:packet),as:UTF8.self)
        _ = try chunk(Data(("data: "+body+"\n\n").utf8))
        _ = try chunk(Data("data: {\"choices\":[{\"index\":0,\"delta\":{},\"finish_reason\":\"stop\"}]}\n\ndata: [DONE]\n\n".utf8))
    }
}

@MainActor private final class FixtureVoice14: CourseVoiceIO12 {
    func authorize(locale:String,stillAllowed:@escaping @MainActor ()->Bool) async throws {
        guard stillAllowed() else {throw VoiceProblem12.cancelled}
    }
    func listen(locale:String,receive:@escaping @MainActor (VoiceInput12)->Void) throws {}
    func finishInput() {}
    func speak(_ text:String,locale:String,started:@escaping @MainActor ()->Void,finished:@escaping @MainActor (Bool)->Void) throws {
        started(); finished(true)
    }
    var offlinePracticeQuiescent: Bool { true }
    func stop() {}
}

extension AI08CourseRuntime {
    public static func configuredDock14(directory:URL,repository:AI08KnowledgeRepository) async throws -> (AI08CourseRuntime,CourseVoice12) {
        let store=try AI08ConfigStore(persistence:AI08ConfigFile(supportDirectory:directory),vault:FixtureVault14())
        let wire=FixtureTransport14(), provider=AI08DeepSeekProvider(store:store,transport:wire)
        try store.setEnabled(true)
        let id=try store.save(alias:"Synthetic",modelID:"local-test-model",newKey:"synthetic-dock-fixture")
        guard let binding=store.configs.first?.binding else {throw AI08ProviderError.localStorage}
        try await provider.testMinimalQuestion(binding:binding){_ in}
        try store.setDefault(id)
        wire.count=0
        let rt=AI08CourseRuntime(store:store,provider:provider,repository:repository)
        return (rt,CourseVoice12(engine:rt.engine,selection:{rt.selection()},available:{rt.availability},io:FixtureVoice14()))
    }
}
#endif
