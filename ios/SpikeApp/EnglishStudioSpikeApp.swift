import Foundation
import LocalDataSpike
import SwiftUI

@main
@MainActor
struct EnglishStudioSpikeApp: App {
    private let container: AppContainer = {
        #if DEBUG && targetEnvironment(simulator)
        let args = Array(ProcessInfo.processInfo.arguments.dropFirst())
        if let i = args.firstIndex(of:"--p3-course-test"), args.indices.contains(i+1),
           let id = UUID(uuidString: args[i+1]), args[i+1] == id.uuidString.lowercased() {
            let root = FileManager.default.temporaryDirectory.appendingPathComponent("P3-" + id.uuidString)
            let app = AppContainer.live(workspace: StudioWorkspace(support: { root }))
            if args.contains("--configured-dock14") {
                app.assistant.configuredFixture14 = true
            }
            return app
        }
        #endif
        return .live()
    }()
    private var homeView: some View { StudioShell(container: container) }

    var body: some Scene {
        WindowGroup {
            #if DEBUG && targetEnvironment(simulator)
            if let probe = PersistenceProbe(arguments: Array(ProcessInfo.processInfo.arguments.dropFirst())) {
                Text("P0 simulator persistence probe")
                    .task { await PersistenceProbeRunner.shared.run(probe) }
            } else if let scenario = P2CopyUITestScenario(arguments: Array(ProcessInfo.processInfo.arguments.dropFirst())) {
                P2CopyUITestHost(scenario: scenario)
            } else {
                homeView
            }
            #else
            homeView
            #endif
        }
    }
}

// Kept outside the view. These two independent operations are used by the
// app-hosted smoke test, not to write sample data at startup or in the user's store.
enum SpikeStorage {
    static func insert(_ label: String, at url: URL) throws -> Int64 {
        let repository = try ProbeRepository(fileURL: url)
        return try repository.create(label: label)
    }

    static func read(_ id: Int64, at url: URL) throws -> String? {
        let repository = try ProbeRepository(fileURL: url)
        return try repository.row(id)?.label
    }
}
