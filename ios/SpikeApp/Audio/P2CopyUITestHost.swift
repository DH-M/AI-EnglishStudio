#if DEBUG && targetEnvironment(simulator)
import Foundation
import SwiftUI
import StudioData

/// A temporary, simulator-only workspace for XCUITest. Normal launch and all
/// Release/device builds cannot take this branch or access test fixtures.
struct P2CopyUITestScenario {
    enum Mode: String { case prepare, inspect, removeCopy }
    let id: String
    let mode: Mode

    init?(arguments: [String]) {
        guard arguments.count == 3, arguments[0] == "--p2-copy-ui",
              let uuid = UUID(uuidString: arguments[1]), uuid.uuidString.lowercased() == arguments[1],
              let mode = Mode(rawValue: arguments[2]) else { return nil }
        id = arguments[1]; self.mode = mode
    }

    func prepare() throws -> URL {
        let supporters = FileManager.default
        let base = try supporters.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                      appropriateFor: nil, create: true)
        let root = base.appendingPathComponent("P2CopyUITestOnly").appendingPathComponent(id)
        let folder = root.appendingPathComponent("AudioProbe/clips")
        let original = folder.appendingPathComponent(id + ".m4a")
        guard let sample = Bundle.main.url(forResource: "tone", withExtension: "m4a",
                                           subdirectory: "Courses/p1-probe") else { throw CocoaError(.fileReadNoSuchFile) }
        let expected = try Data(contentsOf: sample)
        switch mode {
        case .prepare:
            try supporters.createDirectory(at: folder, withIntermediateDirectories: true)
            try expected.write(to: original, options: .withoutOverwriting)
            var published = original
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            try published.setResourceValues(values)
            guard try original.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup == true
            else { throw CocoaError(.fileWriteUnknown) }
        case .inspect:
            guard try Data(contentsOf: original) == expected else { throw CocoaError(.fileReadCorruptFile) }
        case .removeCopy:
            // Fault injection is scoped to the tracked replica under this unique
            // synthetic run's root. Original and metadata remain byte-for-byte.
            let production = root.appendingPathComponent("EnglishStudio")
            let db = try StudioDatabase(readOnlyFileURL: production.appendingPathComponent("studio.sqlite"))
            let mediaRoot = production.appendingPathComponent("P2Media")
            let media = StudioAudioRepository(database: db, mediaRoot: mediaRoot)
            guard case let .verified(asset, bytes) = try media.originalCopy(captureID: "p0-audio:" + id),
                  bytes == expected, try Data(contentsOf: original) == expected
            else { throw CocoaError(.fileReadCorruptFile) }
            try supporters.removeItem(at: mediaRoot.appendingPathComponent(asset.relativePath))
            guard try Data(contentsOf: original) == expected else { throw CocoaError(.fileReadCorruptFile) }
        }
        return root
    }
}

struct P2CopyUITestHost: View {
    let scenario: P2CopyUITestScenario
    @State private var container: AppContainer?
    @State private var failed = false

    var body: some View {
        if let container {
            StudioShell(container: container)
        } else {
            Text(failed ? "Synthetic P2 setup failed" : "Preparing synthetic P2 workspace")
                .task {
                    do {
                        let root = try scenario.prepare()
                        container = .live(workspace: StudioWorkspace(support: { root }), audioSupport: root)
                    } catch { failed = true }
                }
        }
    }
}
#endif
