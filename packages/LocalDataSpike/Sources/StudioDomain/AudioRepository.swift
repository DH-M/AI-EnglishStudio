import Foundation

/// P2 owns copies in its private media root, never the P0 recorder's originals.
public enum StudioAudioKind: String, Sendable, Codable {
    case original, playback, practice
}

public enum StudioAudioFormat: String, Sendable, Codable {
    case m4a, wav
}

public struct AudioAsset: Sendable, Equatable {
    public let id: String
    public let captureID: String
    public let relativePath: String
    public let kind: StudioAudioKind
    public let format: StudioAudioFormat
    public let byteCount: Int64
    public let durationMillis: Int64
    public let sha256: String
    public let createdAt: Int64

    public init(id: String, captureID: String, relativePath: String, kind: StudioAudioKind,
                format: StudioAudioFormat, byteCount: Int64, durationMillis: Int64,
                sha256: String, createdAt: Int64) {
        self.id = id; self.captureID = captureID; self.relativePath = relativePath
        self.kind = kind; self.format = format; self.byteCount = byteCount
        self.durationMillis = durationMillis; self.sha256 = sha256; self.createdAt = createdAt
    }
}

/// Generic, non-identifying errors. Never expose text, file names, full paths or SQL.
public enum AudioStoreError: Error, Equatable, Sendable {
    case invalidInput, conflict, notFound, missingFile, damagedFile, unsafePath, outOfSpace, unavailable
}

public struct AudioRecoveryReport: Sendable, Equatable {
    public var published = 0
    public var removed = 0
    public var blocked = 0
    public init() {}
}

/// Read-only result for the selected capture's managed original copy, not
/// the P0 recorder file. Only verified carries bytes that can be played.
/// Missing/damaged retain the distinction from no associated copy.
public enum StudioOriginalCopy: Sendable, Equatable {
    case unassociated
    case pending
    case missing
    case damaged
    case verified(AudioAsset, Data)
}

/// Asset metadata in SQLite; originals never encoded as BLOBs or absolute paths.
/// Calls are synchronous: invoke off the main actor. No folder scanning or automatic import.
public protocol AudioRepository: Sendable {
    func attach(bytes: Data, to captureID: String, kind: StudioAudioKind, format: StudioAudioFormat,
                durationMillis: Int64, now: Int64) throws -> AudioAsset
    func assets(for captureID: String) throws -> [AudioAsset]
    func verifiedBytes(id: String) throws -> Data
    func originalCopy(captureID: String) throws -> StudioOriginalCopy
    func remove(id: String) throws
    func reconcile() throws -> AudioRecoveryReport
}
