#if canImport(SwiftUI) && canImport(Security)
import SwiftUI

/// An isolated test-harness root, deliberately not an @main app or production navigation edit.
/// Launching it constructs neither a request nor a credential read.
@MainActor public struct AI08ConfigPrototypeRoot: View {
    public init() {}
    public var body: some View {
        NavigationStack {
            List {
                Section("独立配置验证") {
                    NavigationLink("AI 助手") { AI08LocalConfigDestination() }
                }
                Text("仅验证助手配置。不会读取课程、录音或知识库。")
            }
            .navigationTitle("设置")
        }
    }
}

@MainActor private struct AI08LocalConfigDestination: View {
    @State private var store: AI08ConfigStore?
    @State private var provider: AI08DeepSeekProvider?
    @State private var failed = false
    private func openMetadata() {
        do {
            let support = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                                      appropriateFor: nil, create: true)
            let local = try AI08ConfigStore(persistence: AI08ConfigFile(supportDirectory: support), vault: AI08DeviceVault())
            store = local; provider = AI08DeepSeekProvider(store: local); failed = false
        } catch { failed = true }
    }
    var body: some View {
        Group {
            if let store, let provider { AI08ConfigurationView(store: store, provider: provider) }
            else if failed {
                VStack { Text("配置暂时无法读取，已有内容未清除。"); Button("重新读取本机配置") { openMetadata() } }
            } else { ProgressView("读取本机配置").task { openMetadata() } }
        }
    }
}
#endif
