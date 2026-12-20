/// Capability metadata only. P1 has no credentials, transport, or inference API.
protocol AIProviderRegistry {
    var configuredCount: Int { get }
}

struct EmptyAIProviderRegistry: AIProviderRegistry {
    let configuredCount = 0
}
