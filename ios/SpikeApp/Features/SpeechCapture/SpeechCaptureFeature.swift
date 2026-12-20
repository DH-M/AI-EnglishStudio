import SwiftUI

struct SpeechCaptureFeature: View {
    var body: some View {
        List {
            Section {
                NavigationLink("录音与英文转写", value: StudioRoute.audioProbe)
                    .accessibilityIdentifier("route.audioProbe")
                Text("读一句英文，停止录音后可以回放或尝试转成文字。这不是翻译；设备不支持离线识别时仍可录音。")
                    .foregroundStyle(.secondary)
            } header: {
                Text("本机技术验证")
            }
        }
        .navigationTitle(StudioFeature.speechCapture.title)
    }
}
