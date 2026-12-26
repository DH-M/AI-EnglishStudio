import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Setting up the adapter is entirely local. The isolated host calls these operations only on explicit taps.
@MainActor public final class AI08DeepSeekProvider: AI08TextProvider {
    public static let testQuestion = "Please give one short greeting in English."
    private let store: AI08ConfigStore
    private let transport: any AI08ProviderTransport
    private let clock: () -> Date
    init(store: AI08ConfigStore, transport: any AI08ProviderTransport, clock: @escaping () -> Date = Date.init) {
        self.store = store; self.transport = transport; self.clock = clock
    }
    #if canImport(Darwin)
    public convenience init(store: AI08ConfigStore) {
        self.init(store: store, transport: AI08EphemeralTransport())
    }
    #endif

    private enum Route {
        case models, chat
        var url: URL {
            switch self {
            case .models: return URL(string: "https://api.deepseek.com/models")!
            case .chat: return URL(string: "https://api.deepseek.com/chat/completions")!
            }
        }
        var mime: String { self == .models ? "application/json" : "text/event-stream" }
    }
    private func request(_ route: Route, _ b: AI08ProviderBinding) throws -> URLRequest {
        guard b.providerID == "deepseek", AI08ConfigStore.modelOK(b.modelID) else { throw AI08ProviderError.configuration }
        let credential = try store.credential(for: b)
        var req = URLRequest(url: route.url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 18)
        req.httpMethod = route == .models ? "GET" : "POST"
        req.setValue("Bearer \(credential)", forHTTPHeaderField: "Authorization")
        req.setValue(route.mime, forHTTPHeaderField: "Accept")
        return req
    }
    private func check(_ response: HTTPURLResponse, route: Route) throws {
        guard response.url == route.url else { throw AI08ProviderError.service }
        guard response.statusCode == 200 else { throw AI08ProviderError.status(response.statusCode) }
        guard response.mimeType?.lowercased() == route.mime else { throw AI08ProviderError.malformed }
        guard response.expectedContentLength <= Int64(route == .models ? 65536 : 262144) else { throw AI08ProviderError.limit }
    }
    private func guarded<T: Sendable>(_ b: AI08ProviderBinding, purpose: AI08ConfigStore.RequestPurpose, modelRequest: Bool = true, markVerified: Bool = false, _ operation: @escaping @MainActor (UUID) async throws -> T) async throws -> T {
        try Task.checkCancellation()
        let requestID = try store.beginRequest(b, purpose: purpose)
        let worker = Task { @MainActor [self] in
            try Task.checkCancellation()
            guard store.ownsRequest(requestID, binding: b) else { throw AI08ProviderError.stale }
            return try await operation(requestID)
        }
        let observer = store.observeInvalidations { changed in
            if changed == nil || changed == b.configID { worker.cancel() }
        }
        defer { store.unobserve(observer); store.finishRequest(requestID, binding: b) }
        do {
            let result = try await withTaskCancellationHandler(operation: { try await worker.value }, onCancel: { worker.cancel() })
            try Task.checkCancellation()
            guard store.ownsRequest(requestID, binding: b) else { throw AI08ProviderError.stale }
            guard !worker.isCancelled else { throw AI08ProviderError.cancelled }
            if markVerified { try store.record(b, verified: true, at: clock()) }
            return result
        } catch {
            if Task.isCancelled { throw AI08ProviderError.cancelled }
            guard store.ownsRequest(requestID, binding: b) else { throw AI08ProviderError.stale }
            guard !worker.isCancelled else { throw AI08ProviderError.cancelled }
            let safe = AI08ProviderError.sanitize(error)
            if safe == .authentication || (modelRequest && safe == .access) { try store.record(b, verified: false, at: clock()) }
            throw safe
        }
    }
    public func listModels(binding: AI08ProviderBinding) async throws -> [String] {
        try await guarded(binding, purpose: .diagnostic, modelRequest: false) { [self] requestID in
            let req = try request(.models, binding); var data = Data()
            try await transport.perform(req, head: { [self] in try check($0, route: .models) }, chunk: { [self] bytes in
                try Task.checkCancellation()
                guard store.ownsRequest(requestID, binding: binding) else { throw AI08ProviderError.stale }
                guard bytes.count <= 65536 - data.count else { throw AI08ProviderError.limit }
                data.append(bytes); return true
            })
            struct Model: Decodable { let id: String }
            struct Catalog: Decodable { let object: String; let data: [Model] }
            guard let list = try? JSONDecoder().decode(Catalog.self, from: data), list.object == "list", list.data.count <= 256,
                  list.data.allSatisfy({ AI08ConfigStore.modelOK($0.id) }) else { throw AI08ProviderError.malformed }
            return Array(Set(list.data.map(\.id))).sorted()
        }
    }
    public func stream(binding: AI08ProviderBinding, messages: [AI08ProviderMessage],
                       onText: @escaping @MainActor (String) -> Void) async throws {
        try await stream(binding: binding, messages: messages, whileAuthorized: { true }, onText: onText)
    }
    public func stream(binding: AI08ProviderBinding, messages: [AI08ProviderMessage],
                       whileAuthorized: @escaping @MainActor () -> Bool, onText: @escaping @MainActor (String) -> Void) async throws {
        guard store.enabled else { throw AI08ProviderError.disabled }
        guard store.current(binding) else { throw AI08ProviderError.stale }
        guard store.isVerifiedLearningBinding(binding) else { throw AI08ProviderError.configuration }
        try await send(binding, messages, maxTokens: 512, whileAuthorized: whileAuthorized, onText)
    }
    /// This is the only operation which promotes a saved configuration to verified. No course parameter exists.
    public func testMinimalQuestion(binding: AI08ProviderBinding, onText: @escaping @MainActor (String) -> Void) async throws {
        try await send(binding, [.init(role: .user, content: Self.testQuestion)], maxTokens: 64, markVerified: true, onText)
    }
    private func send(_ b: AI08ProviderBinding, _ messages: [AI08ProviderMessage], maxTokens: Int, markVerified: Bool = false, whileAuthorized: @escaping @MainActor () -> Bool = { true },
                      _ onText: @escaping @MainActor (String) -> Void) async throws {
        guard (1...16).contains(messages.count), messages.last?.role == .user,
              messages.allSatisfy({ !$0.content.isEmpty && $0.content.utf8.count <= 4096 }),
              messages.reduce(0, { $0 + $1.content.utf8.count }) <= 12288 else { throw AI08ProviderError.limit }
        try await guarded(b, purpose: markVerified ? .diagnostic : .learning, markVerified: markVerified) { [self] requestID in
            guard whileAuthorized() else { throw AI08ProviderError.cancelled }
            var req = try request(.chat, b)
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            // Construct outbound JSON by allowlist; never serialize a local reference or configuration.
            let body: [String: Any] = ["model": b.modelID, "stream": true, "max_tokens": maxTokens,
                                       "thinking": ["type": "disabled"],
                                       "messages": messages.map { ["role": $0.role.rawValue, "content": $0.content] }]
            req.httpBody = try JSONSerialization.data(withJSONObject: body)
            var sse = AI08DeepSeekSSE()
            do {
                guard whileAuthorized() else { throw AI08ProviderError.cancelled }
                try await transport.perform(req, head: { [self] in try check($0, route: .chat) }, chunk: { [self] bytes in
                    try Task.checkCancellation()
                    guard store.ownsRequest(requestID, binding: b) else { throw AI08ProviderError.stale }
                    try sse.feed(bytes) { delta in
                        try Task.checkCancellation()
                        guard store.ownsRequest(requestID, binding: b) else { throw AI08ProviderError.stale }
                        onText(delta)
                    }
                    return !sse.done
                })
            } catch {
                let safe = AI08ProviderError.sanitize(error)
                if sse.receivedText && (safe == .offline || safe == .timeout) { throw AI08ProviderError.interrupted }
                throw safe
            }
            try sse.requireComplete()
        }
    }
}
