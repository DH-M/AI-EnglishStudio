#if DEBUG && canImport(SwiftUI) && canImport(Security) && os(iOS)
import SwiftUI
import Foundation

/// Debug-only UI fixture reached by the independent host test launch argument. No Keychain/File/NWPath access.
@MainActor public struct AI08SessionLocalUITestHost: View {
    @MainActor private final class Disk: AI08ConfigPersistence {
        var data: Data?
        func load() throws -> Data? { data }
        func save(_ data: Data) throws { self.data = data }
    }
    @MainActor private final class Vault: AI08CredentialVault {
        var values: [UUID:String] = [:]
        func insert(_ key:String,at ref:UUID) throws { values[ref] = key }
        func read(_ ref:UUID) throws -> String { throw AI08ProviderError.unavailableCredential }
        func remove(_ ref:UUID) throws { values.removeValue(forKey:ref) }
    }
    @MainActor private struct RefuseTransport: AI08ProviderTransport {
        func perform(_ request:URLRequest,head:@escaping @MainActor (HTTPURLResponse)throws->Void,
                     chunk:@escaping @MainActor (Data)throws->Bool) async throws { throw AI08ProviderError.offline }
    }
    @State private var store: AI08ConfigStore?
    @State private var adapter: AI08DeepSeekProvider?
    @State private var failed = false
    public init() {}
    public var body: some View {
        NavigationStack {
            VStack {
                Text("合成界面测试 · 无设备凭据、无网络").font(.caption)
                if let store, let adapter { AI08ConfigurationView(store:store,provider:adapter) }
                else if failed { Text("合成夹具未就绪") } else { ProgressView() }
            }
        }.task {
            guard store == nil, !failed else { return }
            do {
                let fixture = try AI08ConfigStore(persistence:Disk(), vault:Vault())
                try fixture.setEnabled(true)
                let id = try fixture.save(alias:"默认样本",modelID:"fixture-model-one",newKey:"synthetic-value-one")
                guard let primary = fixture.configs.first(where: { $0.id == id }) else { throw AI08ProviderError.configuration }
                // This metadata exists only in RAM in an explicitly marked simulator fixture.
                try fixture.record(primary.binding,verified:true,at:Date(timeIntervalSince1970:100))
                try fixture.setDefault(id)
                _ = try fixture.save(alias:"独立样本",modelID:"fixture-model-two",newKey:"synthetic-value-two")
                adapter = AI08DeepSeekProvider(store:fixture, transport:RefuseTransport()); store = fixture
            } catch { failed = true }
        }
    }
}
#endif
