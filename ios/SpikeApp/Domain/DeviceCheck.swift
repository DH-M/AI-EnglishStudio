/// P1 diagnostics, not a learner repository or a new database schema.
enum DeviceCheckAction: Sendable { case read, prepare }
enum DeviceCheckResult: Equatable, Sendable { case absent, created, present }

protocol DeviceCheckRepository: Sendable {
    func containsMarker() async throws -> Bool
    /// true only when this call actually wrote a new synthetic marker.
    func createIfMissing() async throws -> Bool
}

struct DeviceCheck: Sendable {
    let repository: any DeviceCheckRepository

    func perform(_ action: DeviceCheckAction) async throws -> DeviceCheckResult {
        switch action {
        case .read: return try await repository.containsMarker() ? .present : .absent
        case .prepare: return try await repository.createIfMissing() ? .created : .present
        }
    }
}
