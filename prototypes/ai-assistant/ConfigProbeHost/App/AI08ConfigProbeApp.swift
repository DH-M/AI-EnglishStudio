import SwiftUI
import AI08Core

/// Isolated diagnostic harness only; no course/recording/knowledge container is created.
@main struct AI08ConfigProbeApp: App {
    var body: some Scene {
        WindowGroup { AI08ConfigPrototypeRoot() }
    }
}
