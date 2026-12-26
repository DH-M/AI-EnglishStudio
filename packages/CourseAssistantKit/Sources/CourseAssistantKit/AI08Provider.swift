import Foundation

/// A local capability, never encoded into a provider body. Credentials are read at send time.
public struct AI08ProviderBinding: Equatable, Sendable {
    public let configID: UUID
    public let providerID: String
    public let modelID: String
    public let credentialRef: UUID
    public let revision: Int
    public init(configID: UUID, providerID: String, modelID: String, credentialRef: UUID, revision: Int) {
        self.configID = configID; self.providerID = providerID; self.modelID = modelID
        self.credentialRef = credentialRef; self.revision = revision
    }
}

public struct AI08ProviderMessage: Equatable, Sendable {
    public enum Role: String, Sendable { case system, user, assistant }
    public let role: Role
    public let content: String
    public init(role: Role, content: String) { self.role = role; self.content = content }
}

@MainActor public protocol AI08TextProvider {
    /// Only the user's approved, already-filtered chat context is accepted.
    /// Returns only on readable text, finish_reason=stop AND a terminal SSE [DONE].
    func stream(binding: AI08ProviderBinding, messages: [AI08ProviderMessage],
                onText: @escaping @MainActor (String) -> Void) async throws
    /// Final authorization at dispatch; adapters that defer network I/O check it again before the wire.
    func stream(binding: AI08ProviderBinding, messages: [AI08ProviderMessage],
                whileAuthorized: @escaping @MainActor () -> Bool, onText: @escaping @MainActor (String) -> Void) async throws
}
public extension AI08TextProvider {
    func stream(binding: AI08ProviderBinding, messages: [AI08ProviderMessage],
                whileAuthorized: @escaping @MainActor () -> Bool, onText: @escaping @MainActor (String) -> Void) async throws {
        guard whileAuthorized() else { throw AI08ProviderError.cancelled }
        try await stream(binding: binding, messages: messages, onText: onText)
    }
}

public enum AI08ProviderError: Error, Equatable, LocalizedError {
    case disabled, configuration, stale, unavailableCredential, localStorage, busy
    case authentication, access, balance, rateLimit, timeout, offline, service, malformed, interrupted, limit, cancelled
    public var errorDescription: String? {
        switch self {
        case .busy: return "此配置正在进行另一用途的请求。本次未发送，请等当前请求结束后再手动操作。"
        case .disabled: return "AI 已关闭或此配置已停用。"
        case .configuration: return "请选择有效配置，检查别名和模型 ID。"
        case .stale: return "配置已更改。本次请求已结束，请重新选择。"
        case .unavailableCredential: return "无法读取或更改凭据。请解锁设备；原配置不会自动切换。"
        case .localStorage: return "配置存储不可用。请检查设备，勿清除已有数据。"
        case .authentication: return "服务拒绝凭据，请在本机设置中检查或替换密钥。"
        case .access: return "没有访问权限，或模型不可用。请检查服务权限和模型 ID。"
        case .balance: return "DeepSeek 返回余额不足（402）。请到服务商核实。"
        case .rateLimit: return "请求过于频繁，请稍后手动尝试。"
        case .timeout: return "连接超时，未自动重试。"
        case .offline: return "网络不可用。离线学习不受影响。"
        case .service: return "服务暂不可用。可稍后手动重试。"
        case .malformed: return "响应格式不符合预期，未标记为通过。"
        case .interrupted: return "未收到完整回复。已有片段不是验证成功的依据。"
        case .limit: return "请求或回复超过本地限制，请缩短内容。"
        case .cancelled: return "已停止。不会自动续传。"
        }
    }
    static func status(_ code: Int) -> Self {
        switch code { case 401: return .authentication; case 402: return .balance
        case 403, 404: return .access; case 408, 504: return .timeout
        case 413: return .limit; case 429: return .rateLimit
        case 400, 422: return .malformed; default: return .service }
    }
    static func sanitize(_ error: Error) -> Self {
        if error is CancellationError || Task.isCancelled { return .cancelled }
        if let known = error as? Self { return known }
        if let url = error as? URLError {
            switch url.code { case .cancelled: return .cancelled; case .timedOut: return .timeout
            case .notConnectedToInternet, .networkConnectionLost, .cannotConnectToHost, .dnsLookupFailed: return .offline
            default: return .service }
        }
        return .service
    }
}
