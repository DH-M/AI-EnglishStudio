import Foundation
#if canImport(Combine)
import Combine
public protocol AI08ConfigObservable: ObservableObject {}
#else
public protocol AI08ConfigObservable: AnyObject {}
#endif

public struct AI08Config: Identifiable, Codable, Equatable, Sendable {
    public enum Verification: String, Codable, Sendable { case unverified, verified, invalid }
    public let id: UUID
    public internal(set) var alias: String
    public internal(set) var modelID: String
    public internal(set) var credentialRef: UUID
    public internal(set) var revision: Int
    public internal(set) var enabled: Bool
    public internal(set) var verification: Verification
    public internal(set) var lastVerified: Date?
    public var binding: AI08ProviderBinding {
        .init(configID: id, providerID: "deepseek", modelID: modelID, credentialRef: credentialRef, revision: revision)
    }
}

@MainActor public protocol AI08ConfigPersistence {
    func load() throws -> Data?
    func save(_ data: Data) throws
}
/// A dedicated metadata file, not a learning database. Missing is different from unreadable.
@MainActor public struct AI08ConfigFile: AI08ConfigPersistence {
    private let url: URL
    public init(supportDirectory: URL) { url = supportDirectory.appendingPathComponent("course-ai-settings-v1.json") }
    public func load() throws -> Data? {
        do { return try Data(contentsOf: url) }
        catch let e as NSError where e.domain == NSCocoaErrorDomain && e.code == NSFileReadNoSuchFileError { return nil }
        catch { throw AI08ProviderError.localStorage }
    }
    public func save(_ data: Data) throws {
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            #if os(iOS)
            try data.write(to: url, options: [.atomic, .completeFileProtection])
            #else
            try data.write(to: url, options: .atomic)
            #endif
        } catch { throw AI08ProviderError.localStorage }
    }
}

@MainActor public final class AI08ConfigStore: AI08ConfigObservable {
    #if canImport(Combine)
    public let objectWillChange = ObservableObjectPublisher()
    #endif
    private struct Disk: Codable {
        var schema = 1
        var enabled = false
        var defaultID: UUID?
        var configs: [AI08Config] = []
        // Random references only. Crash-safe cleanup of never-activated or retired credentials.
        var retired: [UUID] = []
    }
    private var disk: Disk
    private let vault: any AI08CredentialVault
    private let persistence: any AI08ConfigPersistence
    private var observers: [UUID: (UUID?) -> Void] = [:]
    // In-memory authority for verification receipts; never persisted or sent to the provider.
    enum RequestPurpose { case learning, diagnostic }
    private struct RequestOwner {
        let id: UUID
        let purpose: RequestPurpose
        let binding: AI08ProviderBinding
    }
    private var requestOwner: [UUID: RequestOwner] = [:]
    public var enabled: Bool { disk.enabled }
    public var configs: [AI08Config] { disk.configs }
    public var defaultID: UUID? { disk.defaultID }
    public var cleanupPending: Bool { !disk.retired.isEmpty }

    public init(persistence: any AI08ConfigPersistence, vault: any AI08CredentialVault) throws {
        self.persistence = persistence; self.vault = vault
        do {
            let d = try persistence.load().map { try JSONDecoder().decode(Disk.self, from: $0) } ?? Disk()
            let ids = Set(d.configs.map(\.id)), refs = Set(d.configs.map(\.credentialRef))
            guard d.schema == 1, ids.count == d.configs.count, refs.count == d.configs.count,
                  d.retired.count == Set(d.retired).count, refs.isDisjoint(with: d.retired),
                  d.defaultID.map({ ids.contains($0) }) ?? true,
                  d.configs.allSatisfy({ $0.revision > 0 && Self.modelOK($0.modelID) && Self.aliasOK($0.alias) })
            else { throw AI08ProviderError.localStorage }
            disk = d
        } catch { throw AI08ProviderError.localStorage }
    }
    static func modelOK(_ value: String) -> Bool {
        (1...96).contains(value.utf8.count) && !value.lowercased().hasPrefix("sk-") &&
        value.utf8.allSatisfy { (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0) || [45,46,95].contains($0) }
    }
    static func aliasOK(_ value: String) -> Bool {
        !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && value.count <= 32 &&
        !value.lowercased().contains("sk-") && !value.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains)
    }
    private func commit(_ next: Disk) throws {
        do { try persistence.save(JSONEncoder().encode(next)) } catch { throw AI08ProviderError.localStorage }
        // Publish only committed, visible metadata changes (never keystrokes, credential bytes or streaming deltas).
        #if canImport(Combine)
        if disk.enabled != next.enabled || disk.configs != next.configs || disk.defaultID != next.defaultID ||
            disk.retired.isEmpty != next.retired.isEmpty { objectWillChange.send() }
        #endif
        disk = next
    }
    public func observeInvalidations(_ body: @escaping (UUID?) -> Void) -> UUID {
        let token = UUID(); observers[token] = body; return token
    }
    public func unobserve(_ token: UUID) { observers.removeValue(forKey: token) }
    private func invalidate(_ id: UUID?) { Array(observers.values).forEach { $0(id) } }

    public func setEnabled(_ value: Bool) throws {
        guard disk.enabled != value else { return }
        var next = disk; next.enabled = value; try commit(next)
        if !value { invalidate(nil) }
    }
    /// Aliases are user labels, never generated from the key.
    @discardableResult public func save(id: UUID? = nil, alias: String, modelID: String, newKey: String?) throws -> UUID {
        let label = alias.trimmingCharacters(in: .whitespacesAndNewlines)
        let existing = id.flatMap { id in disk.configs.first(where: { $0.id == id }) }
        guard (id == nil || existing != nil), Self.aliasOK(label), Self.modelOK(modelID),
              !disk.configs.contains(where: { $0.id != id && $0.alias.caseInsensitiveCompare(label) == .orderedSame }),
              existing != nil || newKey != nil else { throw AI08ProviderError.configuration }
        // A display-label edit is not an API configuration change. Preserve historical verification,
        // the selected default, and any session bound to this exact key/model/version.
        if let existing, newKey == nil, modelID == existing.modelID {
            if label != existing.alias {
                guard let i = disk.configs.firstIndex(where: { $0.id == existing.id }) else { throw AI08ProviderError.stale }
                var next = disk; next.configs[i].alias = label; try commit(next)
            }
            return existing.id
        }
        guard (existing?.revision ?? 0) < Int.max else { throw AI08ProviderError.localStorage }
        var ref = existing?.credentialRef ?? UUID()
        if let newKey {
            guard (1...512).contains(newKey.utf8.count), newKey.utf8.allSatisfy({ (33...126).contains($0) }),
                  !label.contains(newKey), !modelID.contains(newKey) else { throw AI08ProviderError.configuration }
            ref = UUID()
            var journal = disk; journal.retired.append(ref); try commit(journal)
            do { try vault.insert(newKey, at: ref) } catch { throw AI08ProviderError.unavailableCredential }
        }
        let configID = existing?.id ?? UUID()
        var next = disk
        let config = AI08Config(id: configID, alias: label, modelID: modelID, credentialRef: ref,
                                revision: (existing?.revision ?? 0) + 1, enabled: existing?.enabled ?? true,
                                verification: .unverified, lastVerified: nil)
        next.configs.removeAll(where: { $0.id == configID }); next.configs.append(config)
        next.retired.removeAll(where: { $0 == ref })
        if let old = existing?.credentialRef, old != ref { next.retired.append(old) }
        if next.defaultID == configID { next.defaultID = nil }
        try commit(next); invalidate(configID)
        cleanupAfterCommit()
        return configID
    }
    public func setActive(_ id: UUID, _ active: Bool) throws {
        guard let n = disk.configs.firstIndex(where: { $0.id == id }) else { throw AI08ProviderError.configuration }
        guard disk.configs[n].enabled != active else { return }
        guard disk.configs[n].revision < Int.max else { throw AI08ProviderError.localStorage }
        var next = disk; next.configs[n].enabled = active; next.configs[n].revision += 1
        if next.defaultID == id { next.defaultID = nil }
        try commit(next); invalidate(id)
    }
    public func delete(_ id: UUID) throws {
        guard let c = disk.configs.first(where: { $0.id == id }) else { return }
        var next = disk; next.configs.removeAll(where: { $0.id == id }); next.retired.append(c.credentialRef)
        if next.defaultID == id { next.defaultID = nil }
        try commit(next); invalidate(id); cleanupAfterCommit()
    }
    private func cleanupAfterCommit() {
        // At this point the new metadata is durable. A cleanup failure is NOT a failed edit:
        // every unconfirmed deletion remains in the durable journal, visible as cleanupPending.
        do { try finishCleanup() } catch { return }
    }
    public func finishCleanup() throws {
        for ref in disk.retired {
            do { try vault.remove(ref) } catch { throw AI08ProviderError.unavailableCredential }
            var next = disk; next.retired.removeAll(where: { $0 == ref }); try commit(next)
        }
    }
    public func setDefault(_ id: UUID) throws {
        guard let c = disk.configs.first(where: { $0.id == id }), c.enabled, c.verification == .verified
        else { throw AI08ProviderError.configuration }
        var next = disk; next.defaultID = id; try commit(next)
    }
    public func snapshotForDefault() throws -> AI08ProviderBinding {
        guard disk.enabled else { throw AI08ProviderError.disabled }
        guard let id = disk.defaultID, let c = disk.configs.first(where: { $0.id == id }), c.enabled, c.verification == .verified
        else { throw AI08ProviderError.configuration }
        return c.binding
    }
    /// For an already pinned learning session. A different global default is NOT a reason to send
    /// old history to the new configuration; the original binding must remain active and verified.
    public func isVerifiedLearningBinding(_ b: AI08ProviderBinding) -> Bool {
        disk.enabled && disk.configs.contains { $0.enabled && $0.binding == b && $0.verification == .verified }
    }
    func current(_ b: AI08ProviderBinding) -> Bool {
        disk.enabled && disk.configs.contains(where: { $0.enabled && $0.binding == b })
    }
    func beginRequest(_ b: AI08ProviderBinding, purpose: RequestPurpose) throws -> UUID {
        guard current(b) else { throw AI08ProviderError.stale }
        // A diagnostic must never replace a live learning request (or vice versa).
        // Reject before credentials or transport are touched. No queuing or deferred retry.
        if let inFlight = requestOwner[b.configID], inFlight.binding == b, inFlight.purpose != purpose {
            throw AI08ProviderError.busy
        }
        let id = UUID(); requestOwner[b.configID] = RequestOwner(id: id, purpose: purpose, binding: b); return id
    }
    func ownsRequest(_ id: UUID, binding: AI08ProviderBinding) -> Bool {
        requestOwner[binding.configID]?.id == id && current(binding)
    }
    func finishRequest(_ id: UUID, binding: AI08ProviderBinding) {
        if requestOwner[binding.configID]?.id == id { requestOwner.removeValue(forKey: binding.configID) }
    }
    func credential(for b: AI08ProviderBinding) throws -> String {
        guard current(b) else { throw AI08ProviderError.stale }
        return try vault.read(b.credentialRef)
    }
    func record(_ b: AI08ProviderBinding, verified: Bool, at date: Date) throws {
        guard current(b), let n = disk.configs.firstIndex(where: { $0.id == b.configID }) else { throw AI08ProviderError.stale }
        var next = disk; next.configs[n].verification = verified ? .verified : .invalid
        if verified { next.configs[n].lastVerified = date }
        if !verified, next.defaultID == b.configID { next.defaultID = nil }
        try commit(next)
        if !verified { invalidate(b.configID) }
    }
}
