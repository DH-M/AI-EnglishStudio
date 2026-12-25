import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

@MainActor protocol AI08ProviderTransport {
    func perform(_ request: URLRequest, head: @escaping @MainActor (HTTPURLResponse) throws -> Void,
                 chunk: @escaping @MainActor (Data) throws -> Bool) async throws
}

#if canImport(Darwin)
private final class AI08DenyRedirects: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) { completionHandler(nil) }
}

@MainActor struct AI08EphemeralTransport: AI08ProviderTransport {
    func perform(_ request: URLRequest, head: @escaping @MainActor (HTTPURLResponse) throws -> Void,
                 chunk: @escaping @MainActor (Data) throws -> Bool) async throws {
        let policy = URLSessionConfiguration.ephemeral
        policy.urlCache = nil; policy.urlCredentialStorage = nil; policy.httpCookieStorage = nil
        policy.httpShouldSetCookies = false; policy.requestCachePolicy = .reloadIgnoringLocalCacheData
        policy.timeoutIntervalForRequest = 18; policy.timeoutIntervalForResource = 45
        policy.waitsForConnectivity = false
        let delegate = AI08DenyRedirects()
        let session = URLSession(configuration: policy, delegate: delegate, delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        try await withTaskCancellationHandler(operation: {
            try Task.checkCancellation()
            let (bytes, response) = try await session.bytes(for: request)
            guard let response = response as? HTTPURLResponse, response.url == request.url else { throw AI08ProviderError.service }
            try head(response)
            var buffer = Data()
            for try await b in bytes {
                try Task.checkCancellation()
                buffer.append(b)
                if b == 10 || b == 13 || buffer.count >= 1024 {
                    if try !chunk(buffer) { return }
                    buffer.removeAll(keepingCapacity: true)
                }
            }
            if !buffer.isEmpty { _ = try chunk(buffer) }
        }, onCancel: { session.invalidateAndCancel() })
    }
}
#endif
