import Foundation
import SwiftUI

/// Building the container must not construct a recorder, request permission,
/// start recognition, or change the audio session.
@MainActor
struct AudioDiagnosticsEntry {
    let makeView: @MainActor () -> AnyView

    static let live = Self { AnyView(AudioProbeView()) }
    static func indexed(by workspace: StudioWorkspace, audioSupport: URL? = nil) -> Self {
        Self {
            AnyView(AudioProbeView(
                indexRecording: { id in try await workspace.indexRecording(id) },
                originalCopy: { id in try await workspace.originalCopy(for: id) },
                support: audioSupport
            ))
        }
    }
}
