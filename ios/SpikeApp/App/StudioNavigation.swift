import SwiftUI
import AVFoundation
import Combine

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
    case previousRoomSource(String),knowledgeSource(String)
    case archivedRecap(String, UUID)
    case roomModes, listeningMenu, listeningRecords, listeningQueue, listeningPreferences, roomPractice(P42PracticeEntry)
    case speaking(P43Entry)
    case roomGuided, roomFree, recordingDiagnostics, listeningLab, listeningDiagnostics, roomListening, roomExploreSix
}

@MainActor
struct StudioShell: View {
    let container: AppContainer
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        TabView {
            landing(.today)
                .tabItem { Label("今天", systemImage: "house") }
            landing(.explore)
                .tabItem { Label("探索", systemImage: "safari") }
        }
        .tint(P41LandingColors.forest)
        .environment(\.studioCourseAssistant, container.assistant)
        // Do not touch AVAudioSession on the cold landing page. Keep the same TabView
        // identity as the voice service appears (or while its panel is collapsed).
        .background {
            StudioVoiceRouteWatch12(dock:container.assistant.dock)
                .allowsHitTesting(false).accessibilityHidden(true)
        }
        .onChange(of:scenePhase) { _,phase in container.assistant.sceneChanged(phase) }
    }

    private func landing(_ page: P41LandingPage) -> some View {
        P42TabNavigator(container:container,page:page)
    }
}

/// Only the assistant needs this global subscription, and only after a person has
/// opened it with a ready provider. Course players keep their own route observers.
@MainActor private struct StudioVoiceRouteWatch12:View {
    @ObservedObject var dock:StudioDock12
    var body:some View {
        if dock.voice != nil {
            Color.clear.frame(width:0,height:0)
                .onP42OutputChange { dock.interrupt() }
                .onReceive(NotificationCenter.default.publisher(for:AVAudioSession.interruptionNotification)
                    .receive(on:DispatchQueue.main)) { n in
                    if (n.userInfo?[AVAudioSessionInterruptionTypeKey] as? NSNumber)?.uintValue
                        == AVAudioSession.InterruptionType.began.rawValue { dock.interrupt() }
                }
        }
    }
}

enum P42PracticeEntry:Hashable { case resume,words,core,extensions,random,review([String]) }

private struct P42HomeKey:EnvironmentKey { static let defaultValue:()->Void = {} }
private struct P42PushKey:EnvironmentKey { static let defaultValue:(StudioRoute)->Void = {_ in} }
extension EnvironmentValues {
    var p42GoHome:()->Void { get { self[P42HomeKey.self] } set { self[P42HomeKey.self]=newValue } }
    var p42Navigate:(StudioRoute)->Void { get { self[P42PushKey.self] } set { self[P42PushKey.self]=newValue } }
}

extension StudioRoute {
    static func pathToRoomHome(_ path:[Self]) -> [Self] {
        if let i=path.firstIndex(of:.roomModes) { return Array(path.prefix(through:i)) }
        return [.roomModes]
    }
}

@MainActor private struct P42TabNavigator:View {
    let container:AppContainer,page:P41LandingPage
    @State private var path:[StudioRoute]=[]
    var body:some View {
        NavigationStack(path:$path) {
            TodayFeature(page:page,speakingWorkspace:container.workspace)
                .courseAssistantLanding(page == .today ? "今天" : "探索")
                .navigationDestination(for:StudioRoute.self){StudioShell(container:container).destination($0)}
        }
        .environment(\.p42GoHome,{path=StudioRoute.pathToRoomHome(path)})
        .environment(\.p42Navigate,{ r in if let seen=path.firstIndex(of:r) { path=Array(path.prefix(through:seen)) } else {path.append(r)} })
    }

}

@MainActor extension StudioShell {
    @ViewBuilder
    func destination(_ route: StudioRoute) -> some View {
        switch route {
        case .previousRoomSource(let id): StudioPreviousRoomSource(id:id)
        case .knowledgeSource(let id): StudioKnowledgeSource(id:id)
        case .archivedRecap(let group,let session):
            P42ArchivedRecap(workspace:container.workspace,group:group,session:session).toolbar(.hidden,for:.tabBar)
        case .speaking(let entry):
            P43AdmissionGate(entry:entry,workspace:container.workspace,dock:container.assistant.dock)
                .toolbar(.hidden,for:.tabBar)
        case .roomModes:
            P42ModeHub(workspace:container.workspace).courseAssistantLanding("My Room").toolbar(.hidden,for:.tabBar)
        case .listeningMenu:
            P42ListeningMenu(workspace:container.workspace).courseAssistantLanding("My Room").toolbar(.hidden,for:.tabBar)
        case .listeningRecords, .listeningQueue:
            P42ListeningHistory(workspace:container.workspace,queueOnly:route == .listeningQueue).protectedCourseAssistant("学习记录").toolbar(.hidden,for:.tabBar)
        case .listeningPreferences:
            P42ListeningPreferences().toolbar(.hidden,for:.tabBar)
        case .roomPractice(let entry):
            P42ListeningView(workspace:container.workspace,entry:entry).toolbar(.hidden,for:.tabBar)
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
        case .feature(.today): TodayFeature(page: .today,speakingWorkspace:container.workspace)
        case .feature(.learning): LearningFeature(workspace: container.workspace).protectedCourseAssistant("离线课程")
        case .feature(.speechCapture): SpeechCaptureFeature().protectedCourseAssistant("本地录音与英文练习")
        case .feature(.aiTutor): StudioCourseSettings(center: container.assistant).courseAssistantSurface(point:{nil},admit:{false})
        case .feature(.library): StudioCourseLibrary(center: container.assistant)
        case .feature(.progress): ProgressFeature().protectedCourseAssistant("学习档案")
        case .feature(.settings): SettingsFeature(context: container.context, check: container.deviceCheck).courseAssistantSurface(point:{nil},admit:{false})
        case .interactionProbe: SpikeHome().navigationTitle("本地交互验证")
        case .audioProbe: container.audio.makeView().courseAssistantSurface(point:{nil},admit:{false})
        case .recordingDiagnostics: container.audio.makeView().environment(\.p41RecordingDiagnostics, true)
        case .resources: BundledFixtureProbeView()
        case .dataValidation: StudioValidationView(service: container.workspace)
        }
    }
}
