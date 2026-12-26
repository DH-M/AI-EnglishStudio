import Foundation

enum RuntimeContext: Equatable {
    case localDevice, simulator, test
    var title: String {
        switch self {
        case .localDevice: "本机"
        case .simulator: "模拟器"
        case .test: "测试"
        }
    }
}

/// Composition root. Explicit injection avoids global feature state and implicit
/// network clients. The existing P0 probes remain isolated technical tools.
@MainActor
struct AppContainer {
    let context: RuntimeContext
    let deviceCheck: DeviceCheck
    let ai: any AIProviderRegistry
    let workspace: StudioWorkspace
    let assistant: StudioCourseAssistant
    let audio: AudioDiagnosticsEntry

    init(context: RuntimeContext, repository: any DeviceCheckRepository,
         ai: any AIProviderRegistry, audio: AudioDiagnosticsEntry, workspace: StudioWorkspace = StudioWorkspace()) {
        self.assistant = StudioCourseAssistant(workspace: workspace)
        self.workspace = workspace
        self.context = context
        self.deviceCheck = DeviceCheck(repository: repository)
        self.ai = ai
        self.audio = audio
    }

    static func live(workspace: StudioWorkspace = StudioWorkspace(), audioSupport: URL? = nil) -> Self {
        #if targetEnvironment(simulator)
        let context = RuntimeContext.simulator
        #else
        let context = RuntimeContext.localDevice
        #endif
        return Self(context: context, repository: LocalDeviceCheckRepository(),
                    ai: EmptyAIProviderRegistry(), audio: .indexed(by: workspace, audioSupport: audioSupport), workspace: workspace)
    }
}
