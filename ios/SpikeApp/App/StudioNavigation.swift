import SwiftUI

enum StudioFeature: String, CaseIterable, Identifiable, Hashable {
    case today, learning, speechCapture, aiTutor, library, progress, settings
    var id: Self { self }
    var title: String {
        switch self {
        case .today: "今日"
        case .learning: "课程"
        case .speechCapture: "开口练习"
        case .aiTutor: "AI 教练"
        case .library: "我的语料"
        case .progress: "学习进度"
        case .settings: "设置"
        }
    }
    var symbol: String {
        switch self {
        case .today: "sun.max"
        case .learning: "book"
        case .speechCapture: "waveform"
        case .aiTutor: "bubble.left.and.bubble.right"
        case .library: "books.vertical"
        case .progress: "chart.bar"
        case .settings: "gearshape"
        }
    }
}

enum StudioRoute: Hashable {
    case feature(StudioFeature), interactionProbe, audioProbe, resources, dataValidation
}

@MainActor
struct StudioShell: View {
    let container: AppContainer
    var body: some View {
        NavigationStack {
            TodayFeature()
                .navigationDestination(for: StudioRoute.self) { route in
                    destination(route)
                }
        }
    }

    @ViewBuilder
    func destination(_ route: StudioRoute) -> some View {
        switch route {
        case .feature(.today): TodayFeature()
        case .feature(.learning): LearningFeature(workspace: container.workspace)
        case .feature(.speechCapture): SpeechCaptureFeature()
        case .feature(.aiTutor): AITutorFeature(registry: container.ai)
        case .feature(.library): LibraryFeature()
        case .feature(.progress): ProgressFeature()
        case .feature(.settings): SettingsFeature(context: container.context, check: container.deviceCheck)
        case .interactionProbe: SpikeHome().navigationTitle("本地交互验证")
        case .audioProbe: container.audio.makeView()
        case .resources: BundledFixtureProbeView()
        case .dataValidation: StudioValidationView(service: container.workspace)
        }
    }
}
