import SwiftUI

/// A synchronous, per-launch signal only. No database, network, microphone or account access.
enum LaunchProbe: Equatable {
    case waiting
    case confirmed

    mutating func confirm() {
        self = .confirmed
    }
}

struct SpikeHome: View {
    @State private var probe: LaunchProbe = .waiting

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text("AI English Studio")
                    .font(.largeTitle.bold())
                    .accessibilityAddTraits(.isHeader)
                Text("P0 · 原生构建验证")
                    .font(.headline)
                Text("这是技术验证页，还不是课程。点击下方按钮，检查此设备上的本地界面响应。")
                    .foregroundStyle(.secondary)
                Button("验证本地交互") { probe.confirm() }
                    .buttonStyle(.borderedProminent)
                    .accessibilityIdentifier("spike.confirm")
                Text(probe == .confirmed ? "本地交互已响应" : "等待验证")
                    .accessibilityIdentifier("spike.status")
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(24)
        }
    }
}
