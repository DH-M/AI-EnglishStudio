import Foundation

extension AI08CourseRuntime {
    private static func roomText(_ text: String, upTo limit: Int) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, text.utf8.count <= limit,
              !trimmed.unicodeScalars.contains(where: {
                  let code = $0.value
                  return (code < 32 && ![9, 10, 13].contains(code)) || (127...159).contains(code)
              }) else { return nil }
        return trimmed
    }

    /// Only during the isolated practice lease. The caller supplies its own
    /// role-specific grant and exact current-turn predicate. No dock history,
    /// quotations, extraction, recordings, or raw identifiers are appended.
    public func roomPlan(binding: AI08ProviderBinding, instruction: String, utterance: String,
                         allowed: @escaping @MainActor () -> Bool) async throws -> String {
        guard confirmedReachability == true else { throw AI08ProviderError.offline }
        guard let lease = engine.roomLease else { throw AI08ProviderError.cancelled }
        let epoch = networkEpoch
        let current: @MainActor () -> Bool = { [weak self] in
            guard let self, !Task.isCancelled, engine.roomLease == lease,
                  networkEpoch == epoch, confirmedReachability == true,
                  availability == .ready, selection() == binding else { return false }
            return allowed()
        }
        guard current() else { throw AI08ProviderError.cancelled }
        guard let prompt = Self.roomText(instruction, upTo: 4096),
              let question = Self.roomText(utterance, upTo: CourseOutboundPolicyV1.maxQuestionBytes)
        else { throw AI08ProviderError.limit }

        var reply = "", invalid = false
        try await provider.stream(binding: binding, messages: [
            .init(role: .system, content: prompt), .init(role: .user, content: question)
        ], whileAuthorized: current) { text in
            guard !invalid, current(), reply.utf8.count + text.utf8.count <= 4096 else {
                invalid = true
                return
            }
            reply += text
        }
        guard current() else { throw AI08ProviderError.cancelled }
        guard !invalid, let result = Self.roomText(reply, upTo: 4096) else {
            throw AI08ProviderError.malformed
        }
        // The app validates the completed role-specific plan before rendering.
        return result
    }
}
