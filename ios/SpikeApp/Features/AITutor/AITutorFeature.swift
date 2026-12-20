import SwiftUI

struct AITutorFeature: View {
    let registry: any AIProviderRegistry
    var body: some View {
        UnavailableFeature(feature: .aiTutor, explanation: registry.configuredCount == 0
            ? "尚未接入 AI 服务，不会发送录音或文字。"
            : "教练功能尚未开放。")
    }
}
