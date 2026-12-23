import SwiftUI

/// Historical feature identities remain stable. Only working learner features are shown in the tabs.
enum StudioFeature: String, CaseIterable, Identifiable, Hashable {
    case today, learning, speechCapture, aiTutor, library, progress, settings
    var id: Self { self }
    var title: String {
        switch self {
        case .today: "今天"
        case .learning: "课程"
        case .speechCapture: "语音练习"
        case .aiTutor: "AI 导师"
        case .library: "我的语料"
        case .progress: "学习档案"
        case .settings: "开发验证"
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
        case .settings: "wrench.and.screwdriver"
        }
    }
}

enum StudioRoute: Hashable {
    case feature(StudioFeature), interactionProbe, audioProbe, resources, dataValidation
    case roomGuided, roomFree, recordingDiagnostics, listeningLab, listeningDiagnostics, roomListening, roomExploreSix
}

@MainActor
struct StudioShell: View {
    let container: AppContainer

    var body: some View {
        TabView {
            landing(.today)
                .tabItem { Label("今天", systemImage: "house") }
            landing(.explore)
                .tabItem { Label("探索", systemImage: "safari") }
        }
        .tint(P41LandingColors.forest)
    }

    private func landing(_ page: P41LandingPage) -> some View {
        NavigationStack {
            TodayFeature(page: page)
                .navigationDestination(for: StudioRoute.self) { route in destination(route) }
        }
    }

    @ViewBuilder
    func destination(_ route: StudioRoute) -> some View {
        switch route {
        case .roomExploreSix:
            P42FreeExploration(workspace:container.workspace).toolbar(.hidden,for:.tabBar)
        case .roomListening:
            P42ListeningView(workspace:container.workspace).toolbar(.hidden, for:.tabBar)
        case .listeningDiagnostics:
            P42DiagnosticsView()
        case .listeningLab:
            P42LabView().toolbar(.hidden, for: .tabBar)
        case .roomGuided:
            RoomExperienceView(mode: .guided).toolbar(.hidden, for: .tabBar)
        case .roomFree:
            RoomExperienceView(mode: .free).toolbar(.hidden, for: .tabBar)
        case .feature(.today): TodayFeature(page: .today)
        case .feature(.learning): LearningFeature(workspace: container.workspace)
        case .feature(.speechCapture): SpeechCaptureFeature()
        case .feature(.aiTutor): AITutorFeature(registry: container.ai)
        case .feature(.library): LibraryFeature()
        case .feature(.progress): ProgressFeature()
        case .feature(.settings): SettingsFeature(context: container.context, check: container.deviceCheck)
        case .interactionProbe: SpikeHome().navigationTitle("本地交互验证")
        case .audioProbe: container.audio.makeView()
        case .recordingDiagnostics: container.audio.makeView().environment(\.p41RecordingDiagnostics, true)
        case .resources: BundledFixtureProbeView()
        case .dataValidation: StudioValidationView(service: container.workspace)
        }
    }
}
