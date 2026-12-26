import Foundation
#if canImport(Security)
import Security
#endif

/// No enumeration or display API. Each account has an independent random reference.
@MainActor public protocol AI08CredentialVault {
    func insert(_ key: String, at ref: UUID) throws
    func read(_ ref: UUID) throws -> String
    func remove(_ ref: UUID) throws
}

#if canImport(Security)
@MainActor public struct AI08DeviceVault: AI08CredentialVault {
    private let service = "com.dhm.aienglishstudio.course-ai.credentials.v1"
    public init() {}
    private func query(_ id: UUID) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
         kSecAttrAccount as String: id.uuidString, kSecAttrSynchronizable as String: false]
    }
    public func insert(_ key: String, at ref: UUID) throws {
        var q = query(ref)
        q[kSecValueData as String] = Data(key.utf8)
        q[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        guard SecItemAdd(q as CFDictionary, nil) == errSecSuccess else { throw AI08ProviderError.unavailableCredential }
    }
    public func read(_ ref: UUID) throws -> String {
        var q = query(ref)
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &item) == errSecSuccess,
              let bytes = item as? Data, let key = String(data: bytes, encoding: .utf8), !key.isEmpty
        else { throw AI08ProviderError.unavailableCredential }
        return key
    }
    public func remove(_ ref: UUID) throws {
        let status = SecItemDelete(query(ref) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw AI08ProviderError.unavailableCredential }
    }
}
#endif
