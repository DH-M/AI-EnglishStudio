import Foundation
import LocalDataSpike
import SwiftUI

@main
struct EnglishStudioSpikeApp: App {
    var body: some Scene {
        WindowGroup { SpikeHome() }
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
